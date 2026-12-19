import SwiftUI

enum Palette {
    static let action = Color(red: 0.06, green: 0.38, blue: 0.87)

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.165) : .white
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.112) : Color(red: 0.953, green: 0.961, blue: 0.973)
    }
}

extension Risk {
    func tint(_ scheme: ColorScheme) -> Color {
        switch self {
        case .green:
            scheme == .dark ? Color(red: 0.28, green: 0.79, blue: 0.69) : Color(red: 0.08, green: 0.61, blue: 0.52)
        case .yellow:
            scheme == .dark ? Color(red: 0.97, green: 0.73, blue: 0.38) : Color(red: 0.89, green: 0.59, blue: 0.19)
        case .red: .secondary
        }
    }

    var title: String {
        switch self {
        case .green: "再生成OK"
        case .yellow: "要確認"
        case .red: "触らない"
        }
    }

    var symbol: String {
        switch self {
        case .green: "arrow.clockwise"
        case .yellow: "exclamationmark.circle"
        case .red: "lock.fill"
        }
    }
}

// メニューバーと見出しで共有する重なったストレージの図案。
struct StorageMark: View {
    var size: CGFloat
    private func layer(_ top: Color, _ bottom: Color) -> some View {
        let tile = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return tile.fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(tile.strokeBorder(.white.opacity(0.55), lineWidth: 1.2))
            .frame(width: 40, height: 40)
            .rotationEffect(.degrees(45))
            .scaleEffect(x: 1, y: 0.58)
            .shadow(color: Color(red: 0.03, green: 0.21, blue: 0.58).opacity(0.22), radius: 3, y: 3)
    }

    var body: some View {
        ZStack {
            layer(Color(red: 0.23, green: 0.53, blue: 0.99), .indigo).offset(y: 11)
            layer(.cyan, Palette.action).offset(y: 1)
            layer(Color(red: 0.85, green: 0.98, blue: 1), Color(red: 0.26, green: 0.66, blue: 1))
                .offset(y: -9)
        }
        .frame(width: 56, height: 56)
        .scaleEffect(size / 56)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ToolGlyph: View {
    let row: Row
    var size: CGFloat = 32
    @Environment(\.colorScheme) private var scheme

    private var glyph: String {
        switch row.id {
        case "practice": "graduationcap.fill"
        case "xcode": "hammer.fill"
        case "uv": "bolt.fill"
        case "playwright": "macwindow"
        case "codex": "point.3.connected.trianglepath.dotted"
        case "cursor": "cursorarrow"
        case "vscode": "chevron.left.forwardslash.chevron.right"
        case "ollama", "lmstudio", "huggingface": "cpu"
        case "ssh", "gnupg": "key.fill"
        case "claude": "lock.shield.fill"
        case "env": "doc.text.fill"
        default: "shippingbox.fill"
        }
    }

    var body: some View {
        let ink = row.risk == .red ? Color.secondary : (scheme == .dark ? Color.white.opacity(0.86) : Color(red: 0.27, green: 0.34, blue: 0.44))
        Image(systemName: glyph)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(row.practice ? Color.blue : ink)
            .frame(width: size, height: size)
            .background((row.practice ? Color.blue : ink).opacity(0.095), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

// ガラスはウインドウサーバーで合成される。オフスクリーン描画では不透明なボタンを使う。
private enum LiveGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var liveGlass: Bool {
        get { self[LiveGlassKey.self] }
        set { self[LiveGlassKey.self] = newValue }
    }
}

struct ActionStyle: ButtonStyle {
    @Environment(\.liveGlass) private var liveGlass
    var primary = false
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder private func surface<Label: View>(_ label: Label) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), liveGlass && primary && enabled && !solid {
            label.glassEffect(.regular.tint(Palette.action), in: Capsule())
        } else {
            standard(label)
        }
        #else
        standard(label)
        #endif
    }

    private func standard<Label: View>(_ label: Label) -> some View {
        label
            .background(primary && enabled ? Palette.action : Palette.surface(scheme), in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.11), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressing = configuration.isPressed && NSEvent.pressedMouseButtons != 0
        let label = configuration.label
            .font(.system(size: compact ? 12 : 13, weight: primary ? .semibold : .medium))
            .monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 27 : 35)
            .foregroundStyle(primary && enabled ? Color.white : Color.primary)
        surface(label)
            .contentShape(Capsule())
            .overlay(Capsule().fill(.black.opacity(pressing ? 0.14 : 0)).allowsHitTesting(false))
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(pressing && !reduced ? (primary ? 0.915 : 0.82) : 1)
            .offset(y: pressing && !reduced ? 1 : 0)
            .animation(reduced ? nil : (pressing ? .easeOut(duration: 0.055) : .spring(duration: 0.42, bounce: 0.52)), value: pressing)
    }
}
