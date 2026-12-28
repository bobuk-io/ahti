import BobukCore
import Foundation
import Testing
@testable import AhtiCore

@Suite struct LocalizationTests {
    let ru = Speech("ru"), uk = Speech("uk"), en = Speech("en")

    /// Every L("…") of the code, the same keys and values in every language.
    @Test func everyPhraseHasBothTranslations() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let end = await ChildProcess.run(ChildProcessRequest(executable: "/usr/bin/python3", arguments: [root.path + "/Scripts/localize.py", "--check"], environment: ["PATH": "/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"],
                                                             workingDirectory: root.path, timeLimit: 30))
        #expect(end.end == .exited(0), "\(String(decoding: end.stdout, as: UTF8.self))")
        #expect(ru.table.count > 550 && Set(ru.table.keys) == Set(uk.table.keys))
    }

    @Test func theLanguageIsTheFirstOfThePersonsThatWeHave() {
        #expect(L10n.language(environment: nil, preferred: ["uk-UA", "en-US"]) == "uk")
        #expect(L10n.language(environment: nil, preferred: ["de-DE", "ru-RU"]) == "ru")
        #expect(L10n.language(environment: nil, preferred: ["de-DE"]) == "en" && L10n.language(environment: nil, preferred: []) == "en")
        #expect(L10n.language(environment: "ru", preferred: ["en-US"]) == "ru" && L10n.language(environment: "xx", preferred: ["uk"]) == "uk")
        #expect(L10n.speech.code == "en" || ProcessInfo.processInfo.environment["AHTI_LANGUAGE"] != nil)
    }

    @Test func numbersTakeTheirForm() {
        let files: Phrase = "%@ file|%@ files"
        #expect([1, 2, 21].map { en.say($0, files) } == ["1 file", "2 files", "21 files"])
        #expect([1, 2, 5, 11, 12, 21, 22, 112].map { ru.say($0, files) } == ["1 файл", "2 файла", "5 файлов", "11 файлов", "12 файлов", "21 файл", "22 файла", "112 файлов"])
        #expect([1, 3, 14].map { uk.say($0, files) } == ["1 файл", "3 файли", "14 файлів"])
        #expect(Words.size(64_200_000_000, ru) == "64,2 ГБ" && Words.size(1_000_000_000, uk) == "1 ГБ" && Words.size(1_500_000, en) == "1.5 MB")
        #expect(Words.span(800, ru) == "2 года 2 месяца" && Words.span(213, ru) == "7 месяцев" && Words.span(1, uk) == "1 день")
    }

    /// A name from the disk is a value: a sign of a placeholder in it stays as it is.
    @Test func valuesGoToTheirPlaces() {
        #expect(Speech.fill("%2$@ of %1$@", ["a", "b"]) == "b of a" && Speech.fill("100% %@", ["x"]) == "100% x")
        let name = "50%@ %1$@"
        #expect(ru.say("Close \(name) first.") == "Сначала закройте 50%@ %1$@." && en.say("Close \(name) first.") == "Close 50%@ %1$@ first.")
    }
}
