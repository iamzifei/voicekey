import Foundation

nonisolated enum ProjectLinks {
    static let repository = "https://github.com/Misakago/dji-vibe-mic"
    static func guide(_ language: String?) -> URL {
        let page =
            switch language {
            case "zh-Hans": "/blob/main/README.zh-Hans.md"
            case "ja": "/blob/main/README.ja.md"
            case "ko": "/blob/main/README.ko.md"
            default: ""
            }
        return URL(string: repository + page)!
    }
    private static let page = guide(Bundle.main.preferredLocalizations.first)
    static let migrate = URL(string: page.absoluteString + "#install")!
    static func notes(_ version: StableVersion) -> URL {
        URL(string: repository + "/releases/tag/v" + version.description)!
    }
    static let repair = URL(string: page.absoluteString + "#repair")!
}
