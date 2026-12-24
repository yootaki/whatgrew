import SwiftUI

public struct AlmostSettings<Extra: View>: View {
    @AppStorage("dockStyle") private var selection = "theme"
    @AppStorage("daylightTheme") private var theme = "auto"
    @AppStorage("appLanguage") private var language = "system"
    private let artwork: DockArtwork
    private let close: () -> Void
    private let extra: () -> Extra
    private let systemValue: String

    public init(artwork: DockArtwork, systemValue: String = "system", close: @escaping () -> Void,
                @ViewBuilder extra: @escaping () -> Extra) {
        self.artwork = artwork
        self.systemValue = systemValue
        self.close = close
        self.extra = extra
    }

    private var ja: Bool {
        language == "ja" || (language != "en" && Locale.preferredLanguages.first?.hasPrefix("ja") == true)
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let light = Daylight.resolve(theme, hour: Calendar.current.component(.hour, from: context.date))
            VStack(spacing: 12) {
                HStack {
                    Text(ja ? "設定" : "Settings").font(.headline)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22) }
                        .buttonStyle(.plain).accessibilityLabel(ja ? "閉じる" : "Close")
                        .keyboardShortcut(.cancelAction)
                }
                icons(light)
                picker(ja ? "テーマ" : "Theme", value: $theme,
                       keys: ["auto"] + Daylight.allCases.map(\.rawValue),
                       names: ja ? ["自動（時間帯）", "朝露", "木漏れ日", "黄昏", "夜凪"]
                                 : ["Automatic", "Morning Dew", "Sunlight", "Dusk", "Nightfall"])
                picker(ja ? "言語" : "Language", value: $language, keys: [systemValue, "ja", "en"],
                       names: [ja ? "自動（システム）" : "System", "日本語", "English"])
                extra()
            }
            .padding(16).frame(minWidth: 304).fixedSize()
            .background(light.colors.base.opacity(0.92), in: RoundedRectangle(cornerRadius: 16))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.16)))
            .environment(\.colorScheme, light.scheme)
            .tint(light.colors.ink)
        }
    }

    private func picker(_ label: String, value: Binding<String>, keys: [String], names: [String]) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 4)
            SettingsPicker(label: label, choices: names, index: keys.firstIndex(of: value.wrappedValue) ?? 0) {
                value.wrappedValue = keys[$0]
            }.frame(width: 140, height: 26)
        }
    }

    @MainActor private func icons(_ light: Daylight) -> some View {
        let current = DockStyle.saved(selection)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(ja ? "Dockアイコン" : "Dock Icon")
                Text(current.title(ja)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                ForEach(DockStyle.allCases, id: \.self) { style in
                    Button { selection = style.rawValue } label: {
                        Image(nsImage: artwork.image(style, light: light))
                            .resizable().frame(width: 40, height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(style == current ? light.colors.ink : .clear, lineWidth: 2))
                    }.buttonStyle(.plain).help(style.title(ja)).accessibilityLabel(style.title(ja))
                        .accessibilityAddTraits(style == current ? .isSelected : [])
                }
            }.frame(width: 140)
        }
    }
}

// Use the same native pop-up control as Pomemo for keyboard navigation.
private struct SettingsPicker: NSViewRepresentable {
    let label: String
    let choices: [String]
    let index: Int
    let select: (Int) -> Void

    final class Coordinator: NSObject {
        var select: ((Int) -> Void)?

        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            if index >= 0 { select?(index) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = select
        button.setAccessibilityLabel(label)
        button.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        if button.itemTitles != choices {
            button.removeAllItems()
            button.addItems(withTitles: choices)
        }
        button.selectItem(at: index)
    }
}
