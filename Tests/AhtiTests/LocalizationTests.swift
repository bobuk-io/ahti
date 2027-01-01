import BobukCore
import Foundation
import Testing
@testable import AhtiCore

/// Plural forms, values and the choice of the language are tested in BobukKit.
@Suite struct LocalizationTests {
    let ru = Speech("ru", bundle: L10n.bundle), uk = Speech("uk", bundle: L10n.bundle)

    /// Every L("…") of the code, the same keys and values in every language.
    @Test func everyPhraseHasBothTranslations() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let end = await ChildProcess.run(ChildProcessRequest(executable: "/usr/bin/python3", arguments: [root.path + "/Scripts/release/localize.py", "--check"], environment: ["PATH": "/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"],
                                                             workingDirectory: root.path, timeLimit: 30))
        #expect(end.end == .exited(0), "\(String(decoding: end.stdout, as: UTF8.self))")
        #expect(ru.table.count > 850 && Set(ru.table.keys) == Set(uk.table.keys))
    }

    @Test func theWordsAreThere() {
        #expect(L10n.speech.code == AppLanguage.code)
        #expect(ru.say("Close \("Steam") first.") == "Сначала закройте Steam." && L("Close \("Steam") first.") == "Close Steam first." || AppLanguage.code != "en")
        #expect(ru.say(2, "%@ file|%@ files") == "2 файла" && uk.say(5, "%@ file|%@ files") == "5 файлів")
        #expect(ru.say("Move “\("Steam")” to the Trash?") == "Убрать «Steam» в Корзину?" && uk.say("Uninstall “\("Steam")” with Homebrew?") == "Видалити «Steam» через Homebrew?")
        #expect(ru.say(2, "%@ container does not tell whose it is|%@ containers do not tell whose they are") == "2 контейнера не говорят, чьи они")
    }
}
