#!/usr/bin/env swift
import Foundation

// Read-only release validation. It never launches Ahti.
func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fputs("Bundle check failed: \(message)\n", stderr); exit(1) }
}
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift Scripts/check_bundle.swift /path/to/Ahti.app\n", stderr)
    exit(1)
}
guard let app = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)), let resources = app.resourceURL else {
    fputs("Bundle check failed: not an app\n", stderr)
    exit(1)
}
require(app.bundleIdentifier == "io.bobuk.ahti", "unexpected bundle identifier")
require(app.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true, "Ahti is a Dock app, not a menu-bar one")
let icon = (try? Data(contentsOf: resources.appendingPathComponent("Icon.icns"))) ?? Data()
require(icon.count > 8 && icon.prefix(4) == Data("icns".utf8), "invalid ICNS icon")
for folder in ["Desktop", "Documents", "Downloads"] {
    require(!((app.object(forInfoDictionaryKey: "NS\(folder)FolderUsageDescription") as? String) ?? "").isEmpty, "no reason for \(folder)")
}
require(Set(app.localizations).isSuperset(of: ["en", "ru", "uk"]) && app.developmentLocalization == "en", "unexpected app localizations")
let words = Bundle(url: resources.appendingPathComponent("Ahti_AhtiCore.bundle"))
for (language, expected) in ["en": "Move to Trash", "ru": "Убрать в Корзину", "uk": "Прибрати у Смітник"] {
    let table = words?.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language).flatMap { NSDictionary(contentsOf: $0) as? [String: String] }
    require(table?["Move to Trash"] == expected, "no words for \(language)")
    let reasons = app.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language).flatMap { NSDictionary(contentsOf: $0) as? [String: String] }
    require(reasons?.count == 3, "no reasons for the folders in \(language)")
}
for file in ["LICENSE", "THIRD_PARTY_NOTICES.md"] {
    require(FileManager.default.fileExists(atPath: resources.appendingPathComponent(file).path), "\(file) missing")
}
print("BUNDLE_CHECK_PASSED")
