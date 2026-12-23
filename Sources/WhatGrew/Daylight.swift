import Charts
import SwiftUI

enum Daylight: String, CaseIterable {
    case morning, day, dusk, night

    static func resolve(_ setting: String, hour: Int) -> Self {
        if let fixed = Self(rawValue: setting) { return fixed }
        switch hour {
        case 5..<10: return .morning
        case 10..<16: return .day
        case 16..<19: return .dusk
        default: return .night
        }
    }

    var name: String {
        switch self {
        case .morning: tr("朝露", "Morning Dew")
        case .day: tr("木漏れ日", "Sunlight")
        case .dusk: tr("黄昏", "Dusk")
        case .night: tr("夜凪", "Nightfall")
        }
    }

    var scheme: ColorScheme { self == .morning || self == .day ? .light : .dark }

    var colors: (base: Color, glow: Color, ink: Color) {
        switch self {
        case .morning: (.init(red: 1, green: 0.96, blue: 0.90), Palette.sun, Palette.action)
        case .day: (.init(red: 1, green: 0.98, blue: 0.94), Palette.action, Palette.action)
        case .dusk: (.init(red: 0.19, green: 0.16, blue: 0.18), Palette.sun, Palette.sky)
        case .night: (.init(red: 0.08, green: 0.10, blue: 0.16), Palette.action, Palette.sky)
        }
    }
}

struct DaylightSurface: ViewModifier {
    let theme: Daylight
    var window = false
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.liveGlass) private var liveGlass

    @ViewBuilder private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), liveGlass {
            Color.clear.glassEffect(.clear, in: RoundedRectangle(cornerRadius: 11))
        }
        #endif
    }

    func body(content: Content) -> some View {
        let palette = theme.colors
        content
            .background {
                let rim = RoundedRectangle(cornerRadius: 11, style: .continuous)
                let light = theme.scheme == .light
                if solid {
                    palette.base.ignoresSafeArea(edges: window ? .top : [])
                } else {
                    ZStack {
                        glass
                        palette.base.opacity(window ? 0.94 : 0.86)
                        RadialGradient(colors: [palette.glow.opacity(0.09), .clear],
                                       center: .topTrailing, startRadius: 0, endRadius: 230)
                        RadialGradient(colors: [.white.opacity(light ? 0.42 : 0.06), .clear],
                                       center: .init(x: 0.7, y: 0), startRadius: 0, endRadius: 135)
                        rim.strokeBorder(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.09),
                                                                 .white.opacity(0.38)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                    .clipShape(rim)
                    .ignoresSafeArea(edges: window ? .top : [])
                }
            }
            .fontDesign(.rounded)
            .tint(palette.ink)
            .environment(\.colorScheme, theme.scheme)
    }
}

struct TrendPoint: Identifiable {
    let date: Date
    let bytes: Int64
    var id: Date { date }
}

struct GrowthChart: View {
    let points: [TrendPoint]
    let ink: Color
    var compact = false
    var body: some View {
        if let first = points.first, let last = points.last {
            VStack(spacing: 4) {
                Chart(points) { point in
                    let x = PlottableValue.value(tr("計測日時", "Scan date"), point.date)
                    let y = PlottableValue.value(tr("容量", "Size"), Double(point.bytes))
                    AreaMark(x: x, y: y)
                        .foregroundStyle(LinearGradient(colors: [ink.opacity(0.26), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: x, y: y).foregroundStyle(ink)
                        .shadow(color: ink.opacity(0.45), radius: 3)
                    PointMark(x: x, y: y).foregroundStyle(ink).symbolSize(point.id == last.id ? 36 : 16)
                        .shadow(color: ink.opacity(0.6), radius: 3)
                        .accessibilityValue(capacity(point.bytes))
                }
                .chartYAxis(.hidden).chartXAxis(.hidden).frame(height: compact ? 34 : 60)
                HStack {
                    Text(first.date, format: .dateTime.month(.defaultDigits).day())
                    Spacer()
                    Text(last.date, format: .dateTime.month(.defaultDigits).day())
                }.font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(tr("次の計測からグラフを表示", "Chart available after the next scan"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
