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
for file in ["LICENSE", "THIRD_PARTY_NOTICES.md"] {
    require(FileManager.default.fileExists(atPath: resources.appendingPathComponent(file).path), "\(file) missing")
}
print("BUNDLE_CHECK_PASSED")
