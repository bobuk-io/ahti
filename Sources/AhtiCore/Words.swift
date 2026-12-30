import BobukCore

public enum Words {
    /// "about 2.1 GB", or "almost nothing".
    public static func frees(_ bytes: UInt64) -> String { bytes < 1_000_000 ? L("almost nothing") : L("about \(Amount.size(bytes))") }

    public static func care(_ c: Care) -> String {
        switch c { case .regen: L("Comes back"); case .app: L("App"); case .own: L("Personal"); case .unknown: L("Unclear") }
    }

    /// "Cache, 7 months"
    public static func line(_ it: Item) -> String { it.by == .unknown ? it.what : "\(it.what), \(Amount.span(days: it.idle))" }

    /// "Not opened for 7 months" only when macOS really knows it.
    public static func since(_ it: Item) -> String {
        switch (it.by, it.idle) {
        case (.unknown, _): L("Last use unknown")
        case (.opened, 0): L("Opened today")
        case (.opened, let d): L("Not opened for \(Amount.span(days: d))")
        case (.changed, 0): it.order == nil ? L("Changed today") : L("Downloaded today")
        case (.changed, let d): it.order == nil ? L("Not changed for \(Amount.span(days: d))") : L("Downloaded \(Amount.span(days: d)) ago")
        case (.never, 0): L("Installed today")
        case (.never, let d): L("Never opened, here for \(Amount.span(days: d))")
        }
    }
}
