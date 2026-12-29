import CoreGraphics
import Foundation

/// Finds a place for the name of every dot on the map: beside it, or further away with a thin line that
/// leads back. Pure geometry; the caller measures the text and draws.
///
/// A more important name takes the place of less important ones, and those look for another place or
/// stay hidden. A name that already has a place keeps it when its thing is selected or pointed at, so the
/// map does not jump under the hand.
public struct MapLabelLayout: Equatable, Sendable {
    /// Whose name matters more, the strongest first.
    enum Rank: Int, Comparable {
        case selected, hovered, listed, other
        static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }
    public struct Point: Equatable, Sendable {
        public var id: String, name: String, at: CGPoint, listed: Bool
        public init(id: String, name: String, at: CGPoint, listed: Bool) { self.id = id; self.name = name; self.at = at; self.listed = listed }
    }
    /// From the edge of the dot to the edge of its name.
    public struct Leader: Equatable, Sendable { public var from: CGPoint, to: CGPoint }
    public struct Label: Equatable, Sendable {
        public var id: String
        /// The name, or its two ends when it is long.
        public var text: String
        public var frame: CGRect
        public var leader: Leader?
    }

    /// Half the side of the square a dot takes; a selected one has a ring around it.
    public static let dot = 7.0, ring = 13.0
    /// A leader keeps this far from the vertical, so that nobody takes it for the mark of a clone.
    public static let slant = 18.0
    /// The widest name at the standard size of the text, and the second try for a crowded place.
    static let widths = [164.0, 92.0]
    static let gap = 14.0

    /// Names stay inside.
    public var bounds: CGRect
    /// Controls and the words of the axes.
    public var blocked: [CGRect]
    /// Lines that would strike a name through. A leader may cross them.
    public var bars: [CGRect]
    /// The size of the text, 1 is the standard one.
    public var scale: Double

    public init(bounds: CGRect, blocked: [CGRect] = [], bars: [CGRect] = [], scale: Double = 1) { self.bounds = bounds; self.blocked = blocked; self.bars = bars; self.scale = scale }

    /// The middle of a long name goes: its beginning and its end tell more.
    public static func shorten(_ name: String, to width: Double, measure: (String) -> CGSize) -> String {
        if measure(name).width <= width { return name }
        let all = Array(name)
        func cut(_ n: Int) -> String { "\(String(all.prefix((n + 1) / 2)))…\(String(all.suffix(n / 2)))" }
        var low = 1, high = max(1, all.count - 1)
        while low < high {
            let mid = (low + high + 1) / 2
            if measure(cut(mid)).width <= width { low = mid } else { high = mid - 1 }
        }
        return cut(low)
    }

    /// The names that have a place, the more important first: the selected thing, the one under the pointer,
    /// what is in the list, the rest. Points of one kind go in the order given.
    public func place(_ points: [Point], selected: String? = nil, hovered: String? = nil, measure: (String) -> CGSize) -> [Label] {
        let first = points.firstIndex { $0.id == selected }, second = points.firstIndex { $0.id == hovered }
        var work = Work(self, points, selected: first)
        // Everything without the selection and the pointer, then these two: the rest stays where it was.
        for i in points.indices where points[i].listed { work.insert(i, .listed, measure) }
        for i in points.indices where !points[i].listed { work.insert(i, .other, measure) }
        if let first { work.raise(first, .selected, measure) }
        if let second, second != first { work.raise(second, .hovered, measure) }
        return work.placed.values.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.label)
    }
}

private extension CGRect {
    init(around p: CGPoint, _ half: Double) { self.init(x: p.x - half, y: p.y - half, width: 2 * half, height: 2 * half) }

    /// Whether a line between two points enters it.
    func meets(_ l: MapLabelLayout.Leader) -> Bool {
        var low = 0.0, high = 1.0
        for (from, by, least, most) in [(l.from.x, l.to.x - l.from.x, minX, maxX), (l.from.y, l.to.y - l.from.y, minY, maxY)] {
            if abs(by) < 1e-9 { if from <= least || from >= most { return false }; continue }
            let a = (least - from) / by, b = (most - from) / by
            low = max(low, min(a, b)); high = min(high, max(a, b))
        }
        return low < high
    }
}

private extension MapLabelLayout.Leader {
    func crosses(_ o: Self) -> Bool {
        func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        return side(from, to, o.from) * side(from, to, o.to) < 0 && side(o.from, o.to, from) * side(o.from, o.to, to) < 0
    }
    var box: CGRect { CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y)) }
}

private struct Work {
    typealias Label = MapLabelLayout.Label
    typealias Leader = MapLabelLayout.Leader
    typealias Rank = MapLabelLayout.Rank
    struct Placed { var label: Label, rank: Rank, index: Int }
    /// `away`: how far from the dot, 0 beside it.
    struct Spot { var frame: CGRect, leader: Leader?, away = 0.0 }

    let layout: MapLabelLayout
    let points: [MapLabelLayout.Point]
    /// By the number of the point.
    var placed: [Int: Placed] = [:]
    /// Which dots and which names touch a square of the map: a crowded map has hundreds of both.
    private var dots: [[Int]], names: [[Int]]
    private var leaders: [Int: Leader] = [:]
    private let selected: Int?
    private let columns: Int, rows: Int
    private static let side = 48.0
    /// The directions of the leaders in degrees from the horizontal, the flattest first.
    private static let turns: [(dx: Double, dy: Double)] = {
        var out: [(dx: Double, dy: Double)] = []
        for degrees: Double in [0, 22, -22, 45, -45, 68, -68] {
            let a = degrees * Double.pi / 180
            out.append((cos(a), sin(a)))
            out.append((-cos(a), sin(a)))
        }
        return out
    }()

    init(_ layout: MapLabelLayout, _ points: [MapLabelLayout.Point], selected: Int?) {
        self.layout = layout
        self.points = points
        self.selected = selected
        columns = Int(max(0, layout.bounds.width) / Self.side) + 1
        rows = Int(max(0, layout.bounds.height) / Self.side) + 1
        dots = Array(repeating: [], count: columns * rows)
        names = dots
        for i in points.indices { for c in cells(CGRect(around: points[i].at, radius(i))) { dots[c].append(i) } }
    }

    private func radius(_ i: Int) -> Double { i == selected ? MapLabelLayout.ring : MapLabelLayout.dot }

    /// The squares under a rectangle; what lies outside counts for the nearest ones.
    private func cells(_ r: CGRect) -> [Int] {
        func at(_ v: Double, _ from: Double, _ n: Int) -> Int { Int(min(Double(n - 1), max(0, (v - from) / Self.side))) }
        let b = layout.bounds
        let x0 = at(r.minX, b.minX, columns), x1 = at(r.maxX, b.minX, columns), y0 = at(r.minY, b.minY, rows), y1 = at(r.maxY, b.minY, rows)
        var out: [Int] = []
        out.reserveCapacity((x1 - x0 + 1) * (y1 - y0 + 1))
        for y in y0...y1 { for x in x0...x1 { out.append(y * columns + x) } }
        return out
    }

    // MARK: Places

    /// Beside the dot, the best first.
    private func near(_ i: Int, _ s: CGSize) -> [Spot] {
        let p = points[i].at, w = Double(s.width), h = Double(s.height), g = MapLabelLayout.gap, d = g * 0.6
        let offsets: [CGPoint] = [
            CGPoint(x: g, y: -h / 2), CGPoint(x: -g - w, y: -h / 2),
            CGPoint(x: g, y: -d - h), CGPoint(x: g, y: d), CGPoint(x: -g - w, y: -d - h), CGPoint(x: -g - w, y: d),
            // Last: they stand in the way of the lines that go up and down.
            CGPoint(x: -w / 2, y: -g - h), CGPoint(x: -w / 2, y: g),
        ]
        return offsets.map { Spot(frame: CGRect(origin: CGPoint(x: p.x + $0.x, y: p.y + $0.y), size: s), leader: nil) }
    }

    /// Further away, ring after ring; the leader ends in the middle of the nearer side of the name.
    private func far(_ i: Int, _ s: CGSize, upTo reach: Double) -> [Spot] {
        let p = points[i].at, from = radius(i)
        var out: [Spot] = [], d = 26.0
        while d <= reach {
            for (dx, dy) in Self.turns {
                let end = CGPoint(x: p.x + dx * d, y: p.y + dy * d)
                let frame = CGRect(x: dx > 0 ? end.x + 2 : end.x - 2 - s.width, y: end.y - s.height / 2, width: s.width, height: s.height)
                out.append(Spot(frame: frame, leader: Leader(from: CGPoint(x: p.x + dx * from, y: p.y + dy * from), to: end), away: d))
            }
            d += max(12, s.height * 0.8)
        }
        return out
    }

    /// Every place of the map, the nearest first: the last try for a name that must be seen. The leader ends at
    /// the side of the name, or slanted at its upper or lower edge.
    private func anywhere(_ i: Int, _ s: CGSize) -> [Spot] {
        let p = points[i].at, b = layout.bounds, from = radius(i), lean = tan((MapLabelLayout.slant + 1) * Double.pi / 180)
        var out: [Spot] = []
        for y in stride(from: b.minY, through: b.maxY - s.height, by: max(4, s.height / 3)) {
            for x in stride(from: b.minX, through: b.maxX - s.width, by: 8) {
                let f = CGRect(x: x, y: y, width: s.width, height: s.height)
                var ends: [CGPoint] = []
                if f.minX > p.x { ends.append(CGPoint(x: f.minX - 2, y: f.midY)) }
                if f.maxX < p.x { ends.append(CGPoint(x: f.maxX + 2, y: f.midY)) }
                if f.minY > p.y || f.maxY < p.y {
                    let edge = f.minY > p.y ? f.minY - 1 : f.maxY + 1, aside = abs(edge - p.y) * lean
                    for x in [p.x + aside, p.x - aside] where x > f.minX + 4 && x < f.maxX - 4 { ends.append(CGPoint(x: x, y: edge)) }
                }
                for end in ends {
                    let dx = end.x - p.x, dy = end.y - p.y, d = hypot(dx, dy)
                    guard d > from + 4, abs(dx) >= abs(dy) * lean * 0.999 else { continue }
                    out.append(Spot(frame: f, leader: Leader(from: CGPoint(x: p.x + dx / d * from, y: p.y + dy / d * from), to: end), away: d))
                }
            }
        }
        return out.sorted { $0.away < $1.away }
    }

    /// What a spot costs: the names that must go for it and the dots its line runs under.
    private struct Price { var gone: Set<Int> = [], under = 0 }

    /// Nil when the spot cannot be taken at all.
    private func price(_ spot: Spot, _ i: Int, _ rank: Rank) -> Price? {
        let f = spot.frame, p = points[i].at
        guard layout.bounds.contains(f), !layout.blocked.contains(where: { $0.intersects(f) }), !layout.bars.contains(where: { $0.intersects(f) }) else { return nil }
        var out = Price()
        func moves(_ n: Int) -> Bool {
            guard let there = placed[n], n != i else { return true }
            guard there.rank > rank else { return false }
            out.gone.insert(n)
            return true
        }
        let roomy = f.insetBy(dx: -2, dy: 0), squares = cells(roomy)
        for c in squares { for n in dots[c] where CGRect(around: points[n].at, radius(n)).intersects(f) { return nil } }
        for c in squares { for n in names[c] where placed[n]?.label.frame.intersects(roomy) == true { if !moves(n) { return nil } } }
        let edge = f.insetBy(dx: -1, dy: -1)
        for (n, l) in leaders where edge.meets(l) { if !moves(n) { return nil } }
        guard let l = spot.leader else { return out }
        // A control that lies on the dot itself covers the beginning of the line.
        if layout.blocked.contains(where: { !$0.contains(p) && $0.meets(l) }) { return nil }
        var under: Set<Int> = []
        for c in cells(l.box) {
            // A dot that lies on this one cannot be avoided.
            for n in dots[c] where n != i && hypot(points[n].at.x - p.x, points[n].at.y - p.y) > MapLabelLayout.dot && CGRect(around: points[n].at, radius(n) - 1).meets(l) {
                // Only the selected name and the one under the pointer may go below others: they must be seen.
                if rank >= .listed { return nil }
                under.insert(n)
            }
            for n in names[c] where placed[n]?.label.frame.meets(l) == true { if !moves(n) { return nil } }
        }
        for (n, o) in leaders where o.crosses(l) { if !moves(n) { return nil } }
        out.under = under.count
        return out
    }

    // MARK: Taking them

    /// Puts the name of this point at the best place it can have. What it pushes away is placed again.
    mutating func insert(_ i: Int, _ rank: Rank, _ measure: (String) -> CGSize) {
        guard placed[i] == nil else { return }
        let special = rank < .listed, most = layout.bounds.width * 0.6
        var best: (text: String, spot: Spot, gone: Set<Int>, cost: Double)?
        func look(_ spots: [Spot], _ text: String) {
            for spot in spots {
                // Rather in the place of a small name nearby than far away in the open.
                let far = special ? max(0, spot.away - 60) / 30 : 0
                if far >= best?.cost ?? .infinity { break }
                guard let price = price(spot, i, rank) else { continue }
                let cost = price.gone.reduce(far + Double(price.under)) { $0 + (placed[$1]!.rank == .other ? 1 : 4) }
                if cost < best?.cost ?? .infinity { best = (text, spot, price.gone, cost) }
            }
        }
        for (n, width) in MapLabelLayout.widths.enumerated() {
            let text = MapLabelLayout.shorten(points[i].name, to: min(width * layout.scale, most), measure: measure)
            if n > 0, text == MapLabelLayout.shorten(points[i].name, to: min(MapLabelLayout.widths[n - 1] * layout.scale, most), measure: measure) { continue }
            let s = measure(text)
            look(near(i, s) + far(i, s, upTo: 120 * max(1, layout.scale)), text)
            if special, best == nil { look(anywhere(i, s), text) }
            if best?.cost == 0 { break }
        }
        guard let best else { return }
        let gone = best.gone.map { (n: $0, rank: placed[$0]!.rank) }.sorted { ($0.rank, $0.n) < ($1.rank, $1.n) }
        for g in gone { remove(g.n) }
        placed[i] = Placed(label: Label(id: points[i].id, text: best.text, frame: best.spot.frame, leader: best.spot.leader), rank: rank, index: i)
        leaders[i] = best.spot.leader
        for c in cells(best.spot.frame) { names[c].append(i) }
        // Every one of them ranks lower than this one, so this ends.
        for g in gone { insert(g.n, g.rank, measure) }
    }

    /// Makes an important name safe, and visible when it was not.
    mutating func raise(_ i: Int, _ rank: Rank, _ measure: (String) -> CGSize) {
        placed[i]?.rank = rank
        insert(i, rank, measure)
    }

    private mutating func remove(_ i: Int) {
        guard let was = placed.removeValue(forKey: i) else { return }
        leaders[i] = nil
        for c in cells(was.label.frame) { names[c].removeAll { $0 == i } }
    }
}
