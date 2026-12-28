import Foundation

/// Jev (typesafe.ai) names the folders the rules do not know. It gets the name of a folder, the name
/// of the one that holds it and up to twelve names inside. Never a full path, a file's content, or
/// anything from Documents, Desktop, Downloads, Movies, Music and Pictures.
public struct Jev: Sendable {
    public enum Failure: Error { case noKey, noAnswer, badAnswer
        public var text: String {
            switch self {
            case .noKey: "Нет ключа Jev. Добавьте его в настройках."
            case .noAnswer: "Jev не ответил. Попробуйте позже."
            case .badAnswer: "Jev ответил непонятно."
            }
        }
    }

    struct Folder: Codable { var name: String, inside_of: String, contains: [String] }
    struct Question: Encodable { var type = "choice"; var instructions: String; var criteria: [String: String] }
    struct Ask: Encodable {
        struct State: Encodable { var folders: [Folder] }
        var model = "jev-latest"; var state: State; var questions: [String: Question]
    }
    struct Reply: Decodable {
        struct Answer: Decodable { var choice: String; var probabilities: [String: Double] }
        var answers: [String: Answer]
    }

    /// Below this probability the answer is not taken and the thing stays unknown.
    static let sure = 0.7
    static let batch = 40

    static let kinds = [
        "cache": "Temporary or cached copies. The program creates them again by itself, nothing is lost.",
        "download": "Downloaded components: SDKs, toolchains, language models, game files, updates, emulator images. They can be downloaded again.",
        "app_data": "Data the person made or set up in the program: settings, saves, projects, databases, history, local documents.",
        "mixed": "Both recreatable files and the person's own data in one folder.",
        "unclear": "The names do not say what this is.",
    ]

    let key: String
    let places: Places
    let url: URL
    let session: URLSession
    public init(key: String, places: Places, url: URL = URL(string: "https://api.typesafe.ai/v1/systemone")!, session: URLSession = .shared) {
        self.key = key; self.places = places; self.url = url; self.session = session
    }

    /// Only folders of programs; `rel` keeps personal folders out even if a rule changes.
    public static func wanted(_ it: Item, _ places: Places) -> Bool {
        guard it.care == .unknown, !it.jev, it.order == nil, let rel = places.rel(it.path) else { return false }
        return rel.hasPrefix(".") || rel.hasPrefix("Library/")
    }

    static func names(_ it: Item) -> [String] {
        Array(((try? FileManager.default.contentsOfDirectory(atPath: it.path)) ?? []).filter { $0 != ".DS_Store" }.sorted().prefix(12))
    }

    func body(_ items: [Item]) throws -> Data {
        var ask = Ask(state: .init(folders: []), questions: [:])
        for (i, it) in items.enumerated() {
            let parent = (it.path as NSString).deletingLastPathComponent
            ask.state.folders.append(Folder(name: (it.path as NSString).lastPathComponent,
                                            inside_of: parent == places.home ? "home" : (parent as NSString).lastPathComponent, contains: it.folder ? Self.names(it) : []))
            ask.questions["f\(i)"] = Question(instructions: "`folders[\(i)]` is a folder on a Mac. What would be lost if it were deleted?", criteria: Self.kinds)
        }
        return try JSONEncoder().encode(ask)
    }

    static func apply(_ data: Data, to items: [Item]) throws -> [Item] {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.badAnswer }
        return items.enumerated().map { i, old in
            guard let a = reply.answers["f\(i)"] else { return old }
            var it = old
            let p = a.probabilities[a.choice] ?? 0
            // Doubt counts as the person's own data: "mixed" and "app_data" are added up.
            let mine = (a.probabilities["app_data"] ?? 0) + (a.probabilities["mixed"] ?? 0)
            if a.choice == "cache", p >= sure { (it.care, it.what, it.after) = (.regen, "Похоже на кэш", "Так считает Jev. Скорее всего, создастся заново.") }
            else if a.choice == "download", p >= sure { (it.care, it.what, it.after) = (.regen, "Похоже на скачанное", "Так считает Jev. Скорее всего, скачается снова.") }
            else if mine >= sure { (it.care, it.what, it.after) = (.own, "Похоже на личные данные", "Так считает Jev. Внутри могут быть настройки, сохранения или проекты.") }
            else { return old }
            it.jev = true
            return it
        }
    }

    public func ask(_ items: [Item]) async throws -> [Item] {
        guard !key.isEmpty else { throw Failure.noKey }
        var out: [Item] = []
        for start in stride(from: 0, to: items.count, by: Self.batch) {
            let part = Array(items[start..<min(start + Self.batch, items.count)])
            var r = URLRequest(url: url, timeoutInterval: 30)
            r.httpMethod = "POST"
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try body(part)
            guard let (data, answer) = try? await session.data(for: r), (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.noAnswer }
            out += try Self.apply(data, to: part)
        }
        return out
    }
}
