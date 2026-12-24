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
