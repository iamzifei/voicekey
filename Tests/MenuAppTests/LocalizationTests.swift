import Foundation
import Testing
@testable import MenuApp

private let resources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources", isDirectory: true)

private let guides = [
    "en": "", "zh-Hans": "/blob/main/README.zh-Hans.md", "ja": "/blob/main/README.ja.md", "ko": "/blob/main/README.ko.md",
]

private func table(_ language: String, name: String = "Localizable") throws -> [String: String] {
    let path = resources.appendingPathComponent("\(language).lproj/\(name).strings")
    let data = try Data(contentsOf: path)
    let values = try PropertyListSerialization.propertyList(from: data, format: nil)
    return try #require(values as? [String: String])
}

@Test func localizedPermissionsMatchTheAppManifest() throws {
    let raw = try Data(contentsOf: resources.appendingPathComponent("Info.plist"))
    let plist = try PropertyListSerialization.propertyList(from: raw, format: nil)
    let info = try #require(plist as? [String: Any])
    let languages = try #require(info["CFBundleLocalizations"] as? [String])
    #expect(Set(languages) == Set(guides.keys))
    let usage = info.compactMapValues { $0 as? String }.filter { $0.key.hasSuffix("UsageDescription") }
    #expect(usage.count == 4)
    for language in languages {
        let prompts = try table(language, name: "InfoPlist")
        #expect(Set(prompts.keys) == Set(usage.keys))
        #expect(prompts.values.allSatisfy { !$0.isEmpty })
        if language == "en" { #expect(prompts == usage) }
    }
}

@Test @MainActor func localizedLabelsKeepTheirArgumentsAndStoredSettings() throws {
    let original = try table("zh-Hans")
    // The pane IDs already exist in preferences from earlier releases.
    let tabs = Hub.Section.allCases.map(\.rawValue)
    #expect(tabs == ["设备", "快捷键", "试按"])
    for language in guides.keys {
        let strings = try table(language)
        #expect(Set(strings.keys) == Set(original.keys))
        for (key, value) in strings {
            #expect(!value.isEmpty, "\(language): \(key)")
            #expect(
                key.components(separatedBy: "%@").count == value.components(separatedBy: "%@").count,
                "\(language): \(key)")
            #expect(!value.replacingOccurrences(of: "%@", with: "").contains("%"))
        }
        let titles = tabs.compactMap { strings[$0] }
        #expect(Set(titles).count == 3)
        if language != "zh-Hans" { #expect(Set(titles).isDisjoint(with: tabs)) }
        for key in ["检查更新", "更新", "重试", "待机", "试按配对键", "复制诊断信息", UpdateIssue.changed.rawValue] {
            #expect(strings[key] != nil, "\(language): \(key)")
        }
    }
}

@Test func updateAndRepairLinksFollowTheInterfaceLanguage() {
    for (language, page) in guides {
        #expect(ProjectLinks.guide(language).absoluteString == ProjectLinks.repository + page)
    }
    #expect(ProjectLinks.guide(nil) == ProjectLinks.guide("en"))
    #expect(ProjectLinks.guide("de") == ProjectLinks.guide("en"))
    #expect(ProjectLinks.migrate.fragment == "install")
    #expect(ProjectLinks.repair.fragment == "repair")
}
