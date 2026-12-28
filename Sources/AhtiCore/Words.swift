import Foundation

public enum Words {
    /// "850 МБ", "64,2 ГБ", "118 ГБ". Decimal, as Finder counts.
    public static func size(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b < 999_500 { return "\(Int((b / 1000).rounded(.up))) КБ" }
        if b < 995e6 { return b < 9.95e6 ? "\(tenth(b / 1e6)) МБ" : "\(Int((b / 1e6).rounded())) МБ" }
        return b < 99.95e9 ? "\(tenth(b / 1e9)) ГБ" : "\(Int((b / 1e9).rounded())) ГБ"
    }

    /// "около 2,1 ГБ", or "почти ничего".
    public static func frees(_ bytes: UInt64) -> String { bytes < 1_000_000 ? "почти ничего" : "около \(size(bytes))" }

    private static func tenth(_ v: Double) -> String {
        let t = Int((v * 10).rounded())
        return t % 10 == 0 ? "\(t / 10)" : "\(t / 10),\(t % 10)"
    }

    public static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let d = n % 10, h = n % 100
        let word = d == 1 && h != 11 ? one : (2...4).contains(d) && !(12...14).contains(h) ? few : many
        return "\(n.formatted(.number.locale(Locale(identifier: "ru")))) \(word)"
    }

    /// "3 дня", "7 месяцев", "2 года 2 месяца".
    public static func span(_ days: Int) -> String {
        if days < 30 { return plural(days, "день", "дня", "дней") }
        let m = (days * 10 + 152) / 304
        if m < 12 { return plural(m, "месяц", "месяца", "месяцев") }
        let years = plural(m / 12, "год", "года", "лет")
        return m % 12 == 0 ? years : "\(years) \(plural(m % 12, "месяц", "месяца", "месяцев"))"
    }

    public static func care(_ c: Care) -> String {
        switch c { case .regen: "Вернётся само"; case .app: "Программа"; case .own: "Личное"; case .unknown: "Непонятно" }
    }

    /// "Не открывали 7 месяцев" only when macOS really knows it.
    public static func since(_ it: Item) -> String {
        switch (it.by, it.idle) {
        case (.opened, 0): "Открывали сегодня"
        case (.opened, let d): "Не открывали \(span(d))"
        case (.changed, 0): it.order == nil ? "Менялось сегодня" : "Скачано сегодня"
        case (.changed, let d): it.order == nil ? "Не менялось \(span(d))" : "Скачано \(span(d)) назад"
        case (.never, 0): "Установлено сегодня"
        case (.never, let d): "Не запускали ни разу, стоит \(span(d))"
        }
    }
}
