import BobukCore
import Foundation

/// Text that has a translation. The English words are the key and every value in them becomes "%@":
/// "Close \(name) first." is looked up as "Close %@ first.".
public struct Phrase: ExpressibleByStringInterpolation, Sendable {
    let key: String
    let values: [String]

    public init(stringLiteral value: String) { key = value; values = [] }
    public init(stringInterpolation parts: StringInterpolation) { key = parts.key; values = parts.values }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + interpolationCount * 2) }
        public mutating func appendLiteral(_ s: String) { key += s }
        public mutating func appendInterpolation(_ value: some Any) { key += "%@"; values.append("\(value)") }
    }
}

/// One language of Ahti with its words. A plain dictionary: the rules ask for words at every folder
/// of the disk, where Foundation's own lookup would slow the scan down.
public struct Speech: Sendable {
    public let code: String
    public let locale: Locale
    let table: [String: String]

    public init(_ code: String) {
        self.code = code
        locale = Locale(identifier: code)
        // English is what the code says.
        let url = code == "en" ? nil : L10n.resources?.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code)
        let read = url.flatMap { NSDictionary(contentsOf: $0) as? [String: String] } ?? [:]
        // Copied into Swift's own strings: the bridged ones are several times slower to look up.
        table = Dictionary(uniqueKeysWithValues: read.map { (String(decoding: Array($0.key.utf8), as: UTF8.self), String(decoding: Array($0.value.utf8), as: UTF8.self)) })
    }

    public func say(_ p: Phrase) -> String { Self.fill(table[p.key] ?? p.key, p.values) }

    /// The forms stand beside each other: "%@ file|%@ files", "%@ файл|%@ файла|%@ файлов".
    public func say(_ n: Int, _ p: Phrase) -> String {
        let forms = (table[p.key] ?? p.key).split(separator: "|").map(String.init), d = n % 10, h = n % 100
        let at = forms.count < 3 ? (n == 1 ? 0 : 1) : d == 1 && h != 11 ? 0 : (2...4).contains(d) && !(12...14).contains(h) ? 1 : 2
        return Self.fill(forms[min(at, forms.count - 1)], [n.formatted(.number.locale(locale))])
    }

    /// "%@" takes the next value, "%2$@" the second one.
    static func fill(_ text: String, _ values: [String]) -> String {
        if values.isEmpty { return text }
        var out = "", rest = text[...], next = 0
        while let sign = rest.firstIndex(of: "%") {
            out += rest[..<sign]
            rest = rest[sign...]
            if rest.hasPrefix("%@") {
                if next < values.count { out += values[next] }
                next += 1
                rest = rest.dropFirst(2)
            } else if let n = rest.dropFirst().first?.wholeNumberValue, rest.dropFirst(2).hasPrefix("$@"), values.indices.contains(n - 1) {
                out += values[n - 1]
                rest = rest.dropFirst(4)
            } else {
                out += "%"
                rest = rest.dropFirst()
            }
        }
        return out + rest
    }
}

public enum L10n {
    public static let languages = ["en", "ru", "uk"]

    /// `Ahti_AhtiCore.bundle`, beside the app, `swift run` or the tests; never `Bundle.module`, which
    /// keeps the path of the builder's checkout inside the app.
    static let resources: Bundle? = {
        let name = "Ahti_AhtiCore.bundle"
        return AppBundle.resourceBundle(named: name) ?? Bundle(url: Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appendingPathComponent(name))
    }()
    private final class Marker {}

    /// The language of this run. AHTI_LANGUAGE=ru draws previews and pictures in one language; without
    /// it `swift run` and the tests speak English, and the app the first language of the person that it has.
    public static let speech = Speech(language(environment: ProcessInfo.processInfo.environment["AHTI_LANGUAGE"],
                                               preferred: AppBundle.isPackaged ? Locale.preferredLanguages : ["en"]))

    static func language(environment: String?, preferred: [String]) -> String {
        if let environment, languages.contains(environment) { return environment }
        return Bundle.preferredLocalizations(from: languages, forPreferences: preferred).first ?? "en"
    }
}

/// The words in the language of the person. `Scripts/localize.py` finds every `L("…")` in the code.
public func L(_ p: Phrase) -> String { L10n.speech.say(p) }
/// The same with a number: `L(3, "%@ file|%@ files")`.
public func L(_ n: Int, _ p: Phrase) -> String { L10n.speech.say(n, p) }
