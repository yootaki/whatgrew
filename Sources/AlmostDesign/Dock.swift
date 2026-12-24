import Combine
import SwiftUI

public enum DockStyle: String, CaseIterable {
    case theme, white, classic

    public static func saved(_ value: String?) -> Self {
        value.flatMap(Self.init(rawValue:)) ?? .theme
    }

    public func asset(_ light: Daylight) -> String {
        self == .theme ? light.rawValue : rawValue
    }

    func title(_ ja: Bool) -> String {
        switch self {
        case .theme: ja ? "テーマに合わせる" : "Match theme"
        case .white: ja ? "白" : "White"
        case .classic: ja ? "黒" : "Black"
        }
    }
}

@MainActor public final class DockArtwork {
    private let sprite: CGImage?
    private var images: [String: NSImage] = [:]
    private var applied: String?

    public init(sprite: CGImage?) { self.sprite = sprite }

    public func apply(_ style: DockStyle, light: Daylight) {
        guard applied != style.asset(light), sprite != nil else { return }
        NSApp.applicationIconImage = image(style, light: light)
        applied = style.asset(light)
    }

    public func image(_ style: DockStyle, light: Daylight) -> NSImage {
        let key = style.asset(light)
        if let cached = images[key] { return cached }
        guard let sprite else { return NSApp.applicationIconImage }
        let base: NSColor = style == .classic ? NSColor(white: 0.15, alpha: 1)
            : style == .white ? .white : NSColor(light.colors.base)
        let glow = NSColor(light.colors.glow)
        let image = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { _ in
            let rect = NSRect(x: 46, y: 46, width: 420, height: 420)
            let tile = NSBezierPath(roundedRect: rect, xRadius: 95, yRadius: 95)
            tile.addClip()
            base.setFill()
            tile.fill()
            if style == .theme {
                NSGradient(starting: glow.withAlphaComponent(0.32), ending: glow.withAlphaComponent(0))?
                    .draw(in: rect, relativeCenterPosition: NSPoint(x: 0.7, y: 0.9))
            }
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(sprite, in: CGRect(x: 74, y: 74, width: 364, height: 364))
            return true
        }
        images[key] = image
        return image
    }
}

extension DockArtwork {
    public func refresh(defaults: UserDefaults = .standard, date: Date = Date()) {
        let light = Daylight.resolve(defaults.string(forKey: "daylightTheme") ?? "auto",
                                     hour: Calendar.current.component(.hour, from: date))
        apply(DockStyle.saved(defaults.string(forKey: "dockStyle")), light: light)
    }

    /// Retain the subscription for the lifetime of the app.
    public func observe(onChange: @escaping @MainActor () -> Void = {}) -> AnyCancellable {
        refresh()
        let changes = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () }
        let wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).map { _ in () }
        let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect().map { _ in () }
        return changes.merge(with: wake, clock).receive(on: RunLoop.main).sink { [weak self] in
          self?.refresh()
          onChange()
        }
    }
}
