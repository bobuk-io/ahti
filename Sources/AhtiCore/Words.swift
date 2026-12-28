import Foundation

public enum Words {
    /// "850 MB", "64.2 GB", "118 GB". Decimal, as Finder counts.
    public static func size(_ bytes: UInt64, _ speech: Speech = L10n.speech) -> String {
        let b = Double(bytes)
        func tenth(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero).grouping(.never).locale(speech.locale)) }
        if b < 999_500 { return speech.say("\(Int((b / 1000).rounded(.up))) KB") }
        if b < 995e6 { return speech.say("\(b < 9.95e6 ? tenth(b / 1e6) : "\(Int((b / 1e6).rounded()))") MB") }
        return speech.say("\(b < 99.95e9 ? tenth(b / 1e9) : "\(Int((b / 1e9).rounded()))") GB")
    }

    /// "about 2.1 GB", or "almost nothing".
    public static func frees(_ bytes: UInt64) -> String { bytes < 1_000_000 ? L("almost nothing") : L("about \(size(bytes))") }

    /// "3 days", "7 months", "2 years 2 months".
    public static func span(_ days: Int, _ speech: Speech = L10n.speech) -> String {
        if days < 30 { return speech.say(days, "%@ day|%@ days") }
        let m = (days * 10 + 152) / 304
        if m < 12 { return speech.say(m, "%@ month|%@ months") }
        let years = speech.say(m / 12, "%@ year|%@ years")
        return m % 12 == 0 ? years : "\(years) \(speech.say(m % 12, "%@ month|%@ months"))"
    }

    public static func care(_ c: Care) -> String {
        switch c { case .regen: L("Comes back"); case .app: L("App"); case .own: L("Personal"); case .unknown: L("Unclear") }
    }

    /// "Not opened for 7 months" only when macOS really knows it.
    public static func since(_ it: Item) -> String {
        switch (it.by, it.idle) {
        case (.opened, 0): L("Opened today")
        case (.opened, let d): L("Not opened for \(span(d))")
        case (.changed, 0): it.order == nil ? L("Changed today") : L("Downloaded today")
        case (.changed, let d): it.order == nil ? L("Not changed for \(span(d))") : L("Downloaded \(span(d)) ago")
        case (.never, 0): L("Installed today")
        case (.never, let d): L("Never opened, here for \(span(d))")
        }
    }
}
