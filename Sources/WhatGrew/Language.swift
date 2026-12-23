import SwiftUI

func prefersJapanese(_ languages: [String]) -> Bool {
    languages.first?.split(separator: "-").first == "ja"
}

enum AppLanguage: String {
    case system, japanese = "ja", english = "en"
    static let key = "appLanguage"

    func isJapanese(_ languages: [String]) -> Bool {
        switch self {
        case .system: prefersJapanese(languages)
        case .japanese: true
        case .english: false
        }
    }

    var locale: Locale {
        self == .system ? .current : Locale(identifier: rawValue)
    }
}

var usesJapanese: Bool {
    let choice = UserDefaults.standard.string(forKey: AppLanguage.key) ?? ""
    return (AppLanguage(rawValue: choice) ?? .system).isJapanese(Locale.preferredLanguages)
}

struct LanguagePicker: View {
    @Binding var selection: AppLanguage

    var body: some View {
        Picker(tr("言語", "Language"), selection: $selection) {
            Text(tr("自動", "System")).tag(AppLanguage.system)
            Text("日本語").tag(AppLanguage.japanese)
            Text("English").tag(AppLanguage.english)
        }
    }
}

func tr(_ japanese: String, _ english: String) -> String {
    usesJapanese ? japanese : english
}
