@testable import AhtiCore
import Foundation
import Testing

/// Invented maps, the same at every run.
enum Dense {
    struct Dice { var s: UInt64; mutating func roll() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) } }

    /// Dots in heaps and alone, some at the very same place, a third of them with long names.
    static func points(_ n: Int, in size: CGSize, zoom: Double = 1, seed: UInt64 = 7) -> [MapLabelLayout.Point] {
        var dice = Dice(s: seed)
        let heaps = (0..<6).map { _ in CGPoint(x: 0.1 + dice.roll() * 0.8, y: 0.1 + dice.roll() * 0.8) }
        return (0..<n).map { i in
            let a = dice.roll(), b = dice.roll()
            var u = CGPoint(x: a, y: b)
            if i % 3 != 0 { let h = heaps[i % 6]; u = CGPoint(x: h.x + (a - 0.5) * 0.16, y: h.y + (b - 0.5) * 0.16) }
            if i % 10 == 9 { u = heaps[i % 6] }
            let name = i % 3 == 0 ? "com.example.a-very-long-name-of-a-cache-\(i)-without-an-end" : i % 3 == 1 ? "cache-\(i)" : "Old project \(i)"
            let at = CGPoint(x: 64 + ((u.x - 0.5) * zoom + 0.5) * (size.width - 84), y: 16 + ((u.y - 0.5) * zoom + 0.5) * (size.height - 48))
            return .init(id: "\(i)", name: name, at: at, listed: i % 2 == 0)
        }.filter { $0.at.x >= 64 && $0.at.x <= size.width - 20 && $0.at.y >= 16 && $0.at.y <= size.height - 32 }
    }

    static func layout(_ size: CGSize, _ scale: Double) -> MapLabelLayout {
        let f = CGRect(x: 64, y: 16, width: size.width - 84, height: size.height - 48)
        let corner = CGPoint(x: f.minX + f.width * 0.4, y: f.minY + f.height * 0.6)
        return MapLabelLayout(bounds: CGRect(x: f.minX, y: 2, width: f.width + 8, height: f.maxY - 2),
                              blocked: [CGRect(x: corner.x - 15, y: corner.y - 15, width: 30, height: 30), CGRect(x: f.maxX - 130 * scale, y: f.maxY - 32 * scale, width: 126 * scale, height: 28 * scale),
                                        CGRect(x: 2, y: f.midY - 7 * scale, width: 50 * scale, height: 14 * scale)],
                              bars: [CGRect(x: corner.x - 1, y: f.minY, width: 2, height: corner.y - f.minY), CGRect(x: corner.x, y: corner.y - 1, width: f.maxX - corner.x, height: 2)], scale: scale)
    }

    /// About the width of the system font.
    static func measure(_ scale: Double) -> (String) -> CGSize { { CGSize(width: (Double($0.count) * 6.4 * scale).rounded(.up), height: (15 * scale).rounded(.up)) } }

    /// What the map did before: the first eighty things and four fixed places.
    static func before(_ points: [MapLabelLayout.Point], _ l: MapLabelLayout, frame f: CGRect) -> Int {
        let measure = measure(l.scale)
        var taken = points.map { CGRect(x: $0.at.x - 7, y: $0.at.y - 7, width: 14, height: 14) } + [l.blocked[0]], n = 0
        for p in points.prefix(80) {
            let s = measure(p.name.count > 26 ? "\(p.name.prefix(12))…\(p.name.suffix(12))" : p.name), q = p.at
            let spots = [CGPoint(x: q.x + 11, y: q.y - s.height / 2), CGPoint(x: q.x - 11 - s.width, y: q.y - s.height / 2), CGPoint(x: q.x - s.width / 2, y: q.y - 10 - s.height), CGPoint(x: q.x - s.width / 2, y: q.y + 10)]
            guard let at = spots.first(where: { o in
                let r = CGRect(origin: o, size: s)
                return r.minX >= f.minX && r.maxX <= f.maxX + 8 && r.minY >= 0 && r.maxY <= f.maxY && !taken.contains { $0.intersects(r) }
            }) else { continue }
            taken.append(CGRect(origin: at, size: s).insetBy(dx: -2, dy: 0))
            n += 1
        }
        return n
    }
}

@Suite struct MapLabelLayoutTests {
    static let sizes = [CGSize(width: 495, height: 440), CGSize(width: 815, height: 620), CGSize(width: 1400, height: 900)]

    /// Nothing lies on anything else, and every line leads from its own dot to its own name.
    func check(_ labels: [MapLabelLayout.Label], _ points: [MapLabelLayout.Point], _ l: MapLabelLayout, selected: String? = nil, hovered: String? = nil, _ note: Comment) {
        let at = Dictionary(uniqueKeysWithValues: points.map { ($0.id, $0) })
        #expect(Set(labels.map(\.id)).count == labels.count, note)
        for (n, a) in labels.enumerated() {
            let own = at[a.id]!
            #expect(l.bounds.contains(a.frame), note)
            #expect(!(l.blocked + l.bars).contains { $0.intersects(a.frame) }, note)
            for p in points {
                let r = p.id == selected ? MapLabelLayout.ring : MapLabelLayout.dot
                #expect(!CGRect(x: p.at.x - r, y: p.at.y - r, width: 2 * r, height: 2 * r).intersects(a.frame), "\(note): \(a.text) lies on \(p.name)")
            }
            for b in labels[(n + 1)...] { #expect(!a.frame.intersects(b.frame), "\(note): \(a.text) and \(b.text)") }
            guard let way = a.leader else {
                #expect(a.frame.insetBy(dx: -MapLabelLayout.gap - 1, dy: -MapLabelLayout.gap - 1).contains(own.at), note)
                continue
            }
            #expect(abs(hypot(way.from.x - own.at.x, way.from.y - own.at.y) - (own.id == selected ? MapLabelLayout.ring : MapLabelLayout.dot)) < 0.01, note)
            #expect(a.frame.insetBy(dx: -2.5, dy: -1.5).contains(way.to), note)
            let slant = atan2(abs(way.to.x - way.from.x), abs(way.to.y - way.from.y)) * 180 / .pi
            #expect(slant >= MapLabelLayout.slant, "\(note): as upright as the mark of a clone")
            // Only the two that must be seen may have a line under other dots.
            if a.id != selected, a.id != hovered {
                for p in points where hypot(p.at.x - own.at.x, p.at.y - own.at.y) > MapLabelLayout.dot {
                    let nearest = (0...60).map { k in let t = Double(k) / 60; return hypot(way.from.x + (way.to.x - way.from.x) * t - p.at.x, way.from.y + (way.to.y - way.from.y) * t - p.at.y) }.min()!
                    #expect(nearest > 5.5, "\(note): the line of \(a.text) runs over \(p.name)")
                }
            }
            for b in labels where b.id != a.id {
                for k in 0...40 {
                    let t = Double(k) / 40, q = CGPoint(x: way.from.x + (way.to.x - way.from.x) * t, y: way.from.y + (way.to.y - way.from.y) * t)
                    #expect(!b.frame.contains(q), "\(note): the line of \(a.text) runs through \(b.text)")
                }
            }
        }
    }

    @Test(arguments: sizes, [1.0, 1.5, 2.0]) func everyPlaceIsFreeAtEverySizeAndZoom(_ size: CGSize, _ scale: Double) {
        for zoom in [1.0, 2.5] {
            for n in [16, 140] {
                let l = Dense.layout(size, scale)
                let points = Dense.points(n, in: size, zoom: zoom), one = points[points.count / 2].id, two = points[(points.count / 2 + 1) % points.count].id
                let labels = l.place(points, selected: one, hovered: two, measure: Dense.measure(scale))
                check(labels, points, l, selected: one, hovered: two, "\(size) ×\(scale) zoom \(zoom), \(points.count) points")
                #expect(labels.first?.id == one, "the selection has a name")
                #expect(labels.dropFirst().first?.id == two, "what is pointed at has a name")
                #expect(labels == l.place(points, selected: one, hovered: two, measure: Dense.measure(scale)), "the same map gives the same places")
            }
        }
    }

    @Test(arguments: sizes, [1.0, 1.5, 2.0]) func moreNamesThanBefore(_ size: CGSize, _ scale: Double) {
        let l = Dense.layout(size, scale), f = CGRect(x: 64, y: 16, width: size.width - 84, height: size.height - 48)
        for n in [60, 140, 260] {
            let points = Dense.points(n, in: size), now = l.place(points, measure: Dense.measure(scale)).count, before = Dense.before(points, l, frame: f)
            print("NAMES \(Int(size.width))×\(Int(size.height)) text ×\(scale), \(points.count) points: \(before) before, \(now) now")
            #expect(now > before)
        }
    }

    @Test func aSmallMapNamesEverythingAlsoPastTheEightieth() {
        let size = CGSize(width: 1800, height: 1200)
        let points = (0..<120).map { i in MapLabelLayout.Point(id: "\(i)", name: "thing \(i)", at: CGPoint(x: 100 + Double(i % 12) * 135, y: 60 + Double(i / 12) * 105), listed: false) }
        let l = MapLabelLayout(bounds: CGRect(origin: .zero, size: size))
        #expect(l.place(points, measure: Dense.measure(1)).count == 120)
    }

    /// The layout runs at every move of the hand.
    @Test func aCrowdedMapIsPlacedQuickly() {
        let size = Self.sizes[2], l = Dense.layout(size, 1), points = Dense.points(260, in: size), measure = Dense.measure(1)
        let took = (0..<5).map { _ in ContinuousClock().measure { _ = l.place(points, selected: "9", hovered: "19", measure: measure) } }.min()!
        print("LAYOUT \(points.count) points: \(took)")
        // A debug build on a busy Mac; the app itself is many times faster.
        #expect(took < .seconds(2))
    }

    @Test func thingsAtOnePlaceGetLinesOfTheirOwn() {
        let points = (0..<12).map { MapLabelLayout.Point(id: "\($0)", name: "twin \($0)", at: CGPoint(x: 400, y: 300), listed: true) }
        let l = MapLabelLayout(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)), labels = l.place(points, measure: Dense.measure(1))
        check(labels, points, l, "one place")
        #expect(labels.count >= 9 && labels.count { $0.leader != nil } >= 3, "\(labels.count)")
    }

    @Test func theImportantNamesStayWhenThereIsNoRoom() {
        // Room for a few names only.
        let l = MapLabelLayout(bounds: CGRect(x: 0, y: 0, width: 260, height: 120))
        let points = (0..<24).map { MapLabelLayout.Point(id: "\($0)", name: "thing number \($0)", at: CGPoint(x: 20 + Double($0 % 8) * 31, y: 25 + Double($0 / 8) * 35), listed: $0 >= 12) }
        let plain = l.place(points, measure: Dense.measure(1))
        #expect(plain.count < points.count && !plain.isEmpty)
        // A listed one is hidden only when no unlisted name stands in its way.
        #expect(plain.first.map { Int($0.id)! >= 12 } == true)
        for i in points.indices {
            let one = "\(i)", two = "\((i + 5) % points.count)", got = l.place(points, selected: one, hovered: two, measure: Dense.measure(1))
            #expect(got.prefix(2).map(\.id) == [one, two], "the selection comes first, then the pointer")
            check(got, points, l, selected: one, hovered: two, "selected \(i)")
        }
    }

    /// The smallest window with the list beside the map and enlarged text: the arrows go through all of it.
    @Test func everySelectionOfACrowdedNarrowMapHasItsName() {
        let size = CGSize(width: 417, height: 390), l = Dense.layout(size, 1.6), points = Dense.points(130, in: size)
        for p in points {
            let labels = l.place(points, selected: p.id, measure: Dense.measure(1.6))
            #expect(labels.first?.id == p.id, "\(p.name)")
            if Int(p.id)! % 10 == 0 { check(labels, points, l, selected: p.id, "\(p.name) selected") }
        }
    }

    @Test func pointingAtAVisibleNameMovesNothing() {
        let size = Self.sizes[1], l = Dense.layout(size, 1)
        let points = Dense.points(140, in: size), base = l.place(points, measure: Dense.measure(1)), all = Set(base.map { "\($0)" })
        for (n, b) in base.enumerated() where n % 6 == 0 {
            #expect(Set(l.place(points, hovered: b.id, measure: Dense.measure(1)).map { "\($0)" }) == all, "\(b.text)")
        }
    }

    @Test func aLongNameLosesItsMiddle() {
        let m = Dense.measure(1), long = "com.example.very.long.name.of.a.cache.folder"
        let short = MapLabelLayout.shorten(long, to: 100, measure: m)
        #expect(m(short).width <= 100 && short.hasPrefix("com.exa") && short.hasSuffix("folder") && short.filter { $0 == "…" }.count == 1)
        #expect(MapLabelLayout.shorten("uv", to: 100, measure: m) == "uv")
        // A letter of several parts is never cut.
        #expect(MapLabelLayout.shorten("👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦", to: 26, measure: m) == "👩‍👩‍👧‍👦👩‍👩‍👧‍👦…👩‍👩‍👧‍👦" )
    }

    @Test func anEmptyMapAndATinyOneAreFine() {
        #expect(MapLabelLayout(bounds: CGRect(x: 0, y: 0, width: 400, height: 300)).place([], measure: Dense.measure(1)).isEmpty)
        let one = [MapLabelLayout.Point(id: "a", name: "name", at: CGPoint(x: 5, y: 5), listed: true)]
        #expect(MapLabelLayout(bounds: CGRect(x: 0, y: 0, width: 10, height: 10)).place(one, selected: "a", measure: Dense.measure(1)).isEmpty)
    }
}
