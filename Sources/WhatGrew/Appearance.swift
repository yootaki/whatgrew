import SwiftUI

enum Palette {
    // Pomemo と共通の配色。
    static let action = Color(red: 0.02, green: 0.24, blue: 0.94)
    static let sky = Color(red: 0.62, green: 0.78, blue: 1)
    static let sun = Color(red: 1, green: 0.84, blue: 0)

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.165) : .white
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.112) : Color(red: 1, green: 0.98, blue: 0.94)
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
        case .green: tr("再生成OK", "Rebuildable")
        case .yellow: tr("要確認", "Review")
        case .red: tr("触らない", "Protected")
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
        let ink = row.risk == .red ? Color.secondary : (scheme == .dark ? Color.white.opacity(0.86) : Color(white: 0.2))
        let practice = scheme == .dark ? Palette.sky : Palette.action
        Image(systemName: glyph)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(row.practice ? practice : ink)
            .frame(width: size, height: size)
            .background((row.practice ? practice : ink).opacity(0.095), in: RoundedRectangle(cornerRadius: size * 0.28))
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
    var action = Palette.action
    var outline: Color?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder private func surface<Label: View>(_ label: Label) -> some View {
        if let outline, !primary, enabled, !solid {
            label.background(outline.opacity(0.09), in: Capsule())
                .overlay(Capsule().strokeBorder(outline.opacity(0.48), lineWidth: 1))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *), liveGlass && primary && enabled && !solid {
                label.glassEffect(.regular.tint(action), in: Capsule())
            } else {
                standard(label)
            }
            #else
            standard(label)
            #endif
        }
    }

    private func standard<Label: View>(_ label: Label) -> some View {
        label
            .background(primary && enabled ? action : Palette.surface(scheme), in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.11), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressing = configuration.isPressed && NSEvent.pressedMouseButtons != 0
        let label = configuration.label
            .font(.system(size: compact ? 12 : 13, weight: primary ? .semibold : .medium))
            .monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, compact ? 12 : 14)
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
