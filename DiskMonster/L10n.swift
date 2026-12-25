import Combine
import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L10n.tr("lang.system")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    var resolvedCode: String {
        switch self {
        case .zhHans: return "zh-Hans"
        case .en: return "en"
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
            return preferred.lowercased().hasPrefix("zh") ? "zh-Hans" : "en"
        }
    }
}

@MainActor
final class LocalizationStore: ObservableObject {
    static let shared = LocalizationStore()
    @AppStorage("appLanguage") var languageRaw: String = AppLanguage.system.rawValue {
        didSet { objectWillChange.send() }
    }
    var language: AppLanguage {
        get { AppLanguage(rawValue: languageRaw) ?? .system }
        set { languageRaw = newValue.rawValue }
    }
}

enum L10n {
    private static var bundle: Bundle {
        let raw = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue
        let lang = AppLanguage(rawValue: raw) ?? .system
        let code = lang.resolvedCode
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) {
            return bundle
        }
        return Bundle.main
    }

    static var isEnglish: Bool {
        let raw = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue
        return (AppLanguage(rawValue: raw) ?? .system).resolvedCode == "en"
    }

    static func tr(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = tr(key)
        return String(format: format, locale: Locale(identifier: isEnglish ? "en_US" : "zh_CN"), arguments: args)
    }

    static func bi(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }
}
