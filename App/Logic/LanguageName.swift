import CardScanner
import Foundation

/// What the languages that cards are printed in are called.
nonisolated enum LanguageName {
    /// Of a language as card ids begin with, such as "zh-tw". One that has no name here is shown by its code.
    static func name(_ language: String) -> String {
        switch language {
        case "en": String(localized: "English")
        case "ja": String(localized: "Japanese")
        case "zh-tw": String(localized: "Traditional Chinese")
        case "zh-cn": String(localized: "Simplified Chinese")
        default: language
        }
    }

    /// Nil when the script says too little about the language: Latin letters are used in many.
    static func name(_ script: CardScript) -> String? {
        switch script {
        case .latin: nil
        case .japanese: name("ja")
        case .traditional: name("zh-tw")
        case .simplified: name("zh-cn")
        case .chinese: String(localized: "Chinese")
        }
    }
}
