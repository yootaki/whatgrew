import SwiftUI
import AppKit
import XCTest
import AlmostDesign
@testable import WhatGrew

final class AlmostTests: XCTestCase {
    func testScheduleAndOverride() {
        let hours = [4, 5, 9, 10, 15, 16, 18, 19]
        XCTAssertEqual(hours.map { Daylight.resolve("auto", hour: $0) },
                       [.night, .morning, .morning, .day, .day, .dusk, .dusk, .night])
        XCTAssertEqual(Daylight.resolve("morning", hour: 23), .morning)
        XCTAssertEqual(Daylight.resolve("?", hour: 23), .night)
    }

    func testDockChoices() {
        XCTAssertEqual(DockStyle.saved(nil), .theme)
        XCTAssertEqual(DockStyle.saved("?"), .theme)
        for light in Daylight.allCases {
            XCTAssertEqual(DockStyle.theme.asset(light), light.rawValue)
            XCTAssertEqual(DockStyle.white.asset(light), "white")
            XCTAssertEqual(DockStyle.classic.asset(light), "classic")
        }
    }

    @MainActor func testSavedDockAppearanceWithoutWindow() throws {
        let app = NSApplication.shared
        let original = app.applicationIconImage
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.applicationIconImage = original
            defaults.removePersistentDomain(forName: suite)
        }
        let sprite = try XCTUnwrap(Sprites.box.first)
        // AppKit は Dock 用に画像の解像度を変換するため、期待画像も同じ経路で取得する。
        let reference = DockArtwork(sprite: sprite)
        func expected(_ style: DockStyle, _ light: Daylight) throws -> Data {
            app.applicationIconImage = reference.image(style, light: light)
            return try XCTUnwrap(app.applicationIconImage.tiffRepresentation)
        }
        let themed = try Daylight.allCases.map { try expected(.theme, $0) }
        let white = try expected(.white, .day)
        let black = try expected(.classic, .day)
        app.applicationIconImage = original
        let artwork = DockArtwork(sprite: sprite)
        var variants = Set<Data>()
        for (hour, light) in [(5, Daylight.morning), (10, .day), (16, .dusk), (19, .night)] {
            let date = try XCTUnwrap(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()))
            artwork.refresh(defaults: defaults, date: date)
            let actual = try XCTUnwrap(app.applicationIconImage.tiffRepresentation)
            XCTAssertEqual(actual, themed[try XCTUnwrap(Daylight.allCases.firstIndex(of: light))])
            variants.insert(actual)
        }
        for style in [DockStyle.white, .classic] {
            defaults.set(style.rawValue, forKey: "dockStyle")
            let relaunched = DockArtwork(sprite: sprite)
            for light in Daylight.allCases {
                defaults.set(light.rawValue, forKey: "daylightTheme")
                relaunched.refresh(defaults: defaults)
                let actual = try XCTUnwrap(app.applicationIconImage.tiffRepresentation)
                XCTAssertEqual(actual, style == .white ? white : black)
                variants.insert(actual)
            }
        }
        XCTAssertEqual(variants.count, 6)
    }
}

extension AlmostTests {
    func testExplicitLaunchOpensWindowAfterTutorial() {
        XCTAssertTrue(LaunchPolicy.showWindow(login: false, guided: true))
        XCTAssertFalse(LaunchPolicy.showWindow(login: true, guided: true))
        XCTAssertTrue(LaunchPolicy.showWindow(login: true, guided: false))
    }
}

extension AlmostTests {
    // xctest のレイアウト検査。配布アプリの SDK 記録は Packaging/verify.sh --built-with が検査する。
    @MainActor func testSettingsPickerBackgrounds() throws {
        XCTAssertEqual(FeedbackSettings.labels(for: .japanese).haptics, "触覚フィードバック")
        XCTAssertEqual(FeedbackSettings.labels(for: .japanese).sound, "効果音")
        XCTAssertEqual(FeedbackSettings.labels(for: .english).haptics, "Haptic feedback")
        XCTAssertEqual(FeedbackSettings.labels(for: .english).sound, "Sound effects")
        XCTAssertEqual(FeedbackSettings.labels(for: .system, preferred: ["ja-JP"]).haptics, "触覚フィードバック")
        XCTAssertEqual(FeedbackSettings.labels(for: .system, preferred: ["en-US"]).sound, "Sound effects")
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let languages = ProcessInfo.processInfo.environment["WHATGREW_TEST_LANG"].map { [$0] } ?? ["en", "ja"]
        let art = DockArtwork(sprite: try XCTUnwrap(Sprites.box.first))
        let model = Model()
        for lang in languages {
            prefs.set(lang, forKey: "appLanguage")
            for theme in ["day", "night"] {
            prefs.set(theme, forKey: "daylightTheme")
            let settings = AlmostSettings(artwork: art, close: {}) {
                FeedbackSettings(model: model)
            }.defaultAppStorage(prefs)
            let view = NSHostingView(rootView: settings)
            view.safeAreaRegions = []
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView = view
            view.layoutSubtreeIfNeeded()
            XCTAssertFalse(panel.isVisible)
            XCTAssertEqual(view.bounds.width, 304, accuracy: 1)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let output = ProcessInfo.processInfo.environment["WHATGREW_TEST_OUTPUT"] {
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("settings-\(theme).png"))
            }
            // 背景の高さは原図と同じ macOS 27 の標準コントロールで比較する。
            let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            guard major == 27 else {
                print("Skipping picker height check on macOS \(major)")
                continue
            }
            // ラベルと矢印の間で背景だけを測る。
            let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
            func red(_ y: Int) throws -> CGFloat {
                let color = bitmap.colorAt(x: Int(244 * scale), y: y)
                return try XCTUnwrap(color?.usingColorSpace(.sRGB)).redComponent
            }
            for center in [115, 153] {
                let start = Int(CGFloat(center - 15) * scale)
                let end = Int(CGFloat(center + 15) * scale)
                let base = try red(start)
                let contrast = try red((start + end) / 2) - base
                XCTAssertGreaterThan(abs(contrast), 0.025)
                guard abs(contrast) > 0.025 else { continue }
                let pixels = try (start..<end).filter { (try red($0) - base) / contrast > 0.5 }
                XCTAssertEqual(CGFloat(pixels.count) / scale, 24, accuracy: 1, "\(lang) \(theme) picker at \(center)")
            }
            }
        }
    }
}
