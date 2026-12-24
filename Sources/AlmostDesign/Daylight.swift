import SwiftUI

public enum AlmostPalette {
    // Pomemo と共通の配色。
    public static let action = Color(red: 0.02, green: 0.24, blue: 0.94)
    public static let sky = Color(red: 0.62, green: 0.78, blue: 1)
    public static let sun = Color(red: 1, green: 0.84, blue: 0)

}

public enum Daylight: String, CaseIterable {
    case morning, day, dusk, night

    public static func resolve(_ setting: String, hour: Int) -> Self {
        if let fixed = Self(rawValue: setting) { return fixed }
        switch hour {
        case 5..<10: return .morning
        case 10..<16: return .day
        case 16..<19: return .dusk
        default: return .night
        }
    }

    public var scheme: ColorScheme { self == .morning || self == .day ? .light : .dark }

    public var colors: (base: Color, glow: Color, ink: Color) {
        switch self {
        case .morning: (.init(red: 1, green: 0.96, blue: 0.90), AlmostPalette.sun, AlmostPalette.action)
        case .day: (.init(red: 1, green: 0.98, blue: 0.94), AlmostPalette.action, AlmostPalette.action)
        case .dusk: (.init(red: 0.19, green: 0.16, blue: 0.18), AlmostPalette.sun, AlmostPalette.sky)
        case .night: (.init(red: 0.08, green: 0.10, blue: 0.16), AlmostPalette.action, AlmostPalette.sky)
        }
    }
}
