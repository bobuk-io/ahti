import BobukCore
import AhtiCore
import BobukUI
import SwiftUI

/// Where things stand in the view. Pure, so the tests can press on the map without a window.
struct Plot: Equatable {
    var size: CGSize
    var scale: Scale
    var lens = Lens.whole
    static let left = 64.0, bottom = 32.0, right = 20.0, top = 16.0

    var frame: CGRect {
        CGRect(x: Self.left, y: Self.top, width: max(1, size.width - Self.left - Self.right), height: max(1, size.height - Self.top - Self.bottom))
    }
    func x(_ idle: Int) -> Double { frame.minX + lens.across(scale.x(idle)) * frame.width }
    func y(_ bytes: UInt64) -> Double { frame.maxY - lens.up(scale.y(bytes)) * frame.height }
    func point(_ it: Item) -> CGPoint { CGPoint(x: x(it.idle), y: y(it.bytes)) }
    /// A place in the view, 0 to 1 from the left and from the bottom.
    func part(_ p: CGPoint) -> (u: Double, v: Double) { ((p.x - frame.minX) / frame.width, (frame.maxY - p.y) / frame.height) }
    func age(at x: Double) -> Int { scale.age(atX: lens.atX((x - frame.minX) / frame.width)) }
    func bytes(at y: Double) -> UInt64 { scale.bytes(atY: lens.atY((frame.maxY - y) / frame.height), fine: lens.times > 3) }
    /// A dot on the edge is still in view.
    func shows(_ p: CGPoint) -> Bool { frame.insetBy(dx: -1, dy: -1).contains(p) }

    func nearest(_ p: CGPoint, _ items: [Item]) -> Item? {
        items.filter { shows(point($0)) }.map { ($0, hypot(point($0).x - p.x, point($0).y - p.y)) }.filter { $0.1 < 16 }.min { $0.1 < $1.1 }?.0
    }
}

/// How wide the words on the map are. The same few are asked for at every move of the hand.
@MainActor final class TextRuler {
    private struct Key: Hashable { var text: String, size: Double, medium: Bool }
    private var known: [Key: CGSize] = [:]
    private var names: (layout: MapLabelLayout, points: [MapLabelLayout.Point], chosen: [String?], labels: [MapLabelLayout.Label])?

    func size(_ text: String, _ size: Double, medium: Bool = false) -> CGSize {
        let key = Key(text: text, size: size, medium: medium)
        if let s = known[key] { return s }
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: medium ? .medium : .regular)
        let s = (text as NSString).size(withAttributes: [.font: font])
        if known.count > 5000 { known = [:] }
        let out = CGSize(width: s.width.rounded(.up) + 1, height: s.height.rounded(.up))
        known[key] = out
        return out
    }

    /// Places the names again only when something about them has changed.
    func labels(_ layout: MapLabelLayout, _ points: [MapLabelLayout.Point], selected: String?, hovered: String?) -> [MapLabelLayout.Label] {
        if let names, names.layout == layout, names.points == points, names.chosen == [selected, hovered] { return names.labels }
        let labels = layout.place(points, selected: selected, hovered: hovered) { size($0, MapText.name * layout.scale) }
        names = (layout, points, [selected, hovered], labels)
        return labels
    }
}

/// The sizes of the text on the map, before the scale of the text.
enum MapText { static let name = 12.0, tick = 11.0 }

/// Everything on the map that has a place of its own: the words of the axes, the controls and the names.
@MainActor struct MapWords {
    struct Tick: Equatable { var text: String, frame: CGRect }
    var ages: [Tick] = [], sizes: [Tick] = []
    /// The handle of the corner and the way back to the whole map.
    var controls: [CGRect] = []
    var labels: [MapLabelLayout.Label] = []

    init(_ plot: Plot, _ level: Level, selection: Item.ID? = nil, hovered: Item.ID? = nil, scale: Double = 1, ruler: TextRuler) {
        let f = plot.frame, size = MapText.tick * scale
        // The oldest first; a word that would run into the next one is left out.
        for (d, name) in level.scale.ageLines(level.lens).reversed() {
            let s = ruler.size(name, size), at = CGRect(x: plot.x(d) - s.width / 2, y: f.maxY + 18 - s.height / 2, width: s.width, height: s.height)
            if ages.last.map({ at.maxX + 4 < $0.frame.minX }) ?? true { ages.append(Tick(text: name, frame: at)) }
        }
        if level.items.isEmpty { return }
        // Enlarged words reach into the map: the dots stay where they are.
        for n in level.scale.sizeLines(level.lens) {
            let s = ruler.size(Amount.size(n), size)
            let at = CGRect(x: max(2, f.minX - 12 - s.width), y: plot.y(n) - s.height / 2, width: s.width, height: s.height)
            if sizes.allSatisfy({ !$0.frame.intersects(at) }) { sizes.append(Tick(text: Amount.size(n), frame: at)) }
        }
        let corner = CGPoint(x: plot.x(level.rest), y: plot.y(level.least))
        if f.insetBy(dx: -1, dy: -1).contains(corner) { controls.append(CGRect(origin: corner, size: .zero).insetBy(dx: -15, dy: -15)) }
        if level.lens.isClose {
            let s = ruler.size(MapView.wayBack(level.lens), 12 * scale, medium: true), w = s.width + 26 * scale + 4, h = max(24 * scale, s.height) + 4
            controls.append(CGRect(x: f.maxX - 4 - w, y: f.maxY - 4 - h, width: w, height: h))
        }
        // The two sides of the rule, as far as they are in view.
        var bars: [CGRect] = []
        let left = max(f.minX, corner.x), low = min(f.maxY, corner.y)
        if left < f.maxX, low > f.minY {
            if corner.x >= f.minX { bars.append(CGRect(x: left - 1, y: f.minY, width: 2, height: low - f.minY)) }
            if corner.y <= f.maxY { bars.append(CGRect(x: left, y: low - 1, width: f.maxX - left, height: 2)) }
        }
        let points = level.items.compactMap { it -> MapLabelLayout.Point? in
            let p = plot.point(it)
            guard plot.shows(p) else { return nil }
            return .init(id: it.id, name: it.name, at: p, listed: level.isListed(it))
        }
        let bounds = CGRect(x: f.minX, y: 2, width: f.width + 8, height: f.maxY - 2)
        labels = ruler.labels(MapLabelLayout(bounds: bounds, blocked: controls + (ages + sizes).map(\.frame), bars: bars, scale: scale), points, selected: selection, hovered: hovered)
    }
}

/// Every big thing is a dot by size and time since last use. The corner sets the rule.
struct MapView: View {
    @Bindable var model: Model
    @State private var hovered: Item.ID?
    @State private var grabbed: CGPoint?
    @State private var pulled: CGSize?
    @State private var ruler = TextRuler()
    @Environment(\.tokens) private var tokens
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        GeometryReader { geo in
            let level = model.level, plot = Plot(size: geo.size, scale: level.scale, lens: level.lens)
            let words = MapWords(plot, level, selection: model.selection, hovered: hovered, scale: scale, ruler: ruler)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in draw(ctx, plot, level, words) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { hovered = plot.nearest(p, level.items)?.id } else { hovered = nil }
                    }
                    .gesture(SpatialTapGesture(count: 2).onEnded { tap in
                        if let it = plot.nearest(tap.location, level.items) { Task { await model.enter(it) } }
                    })
                    .simultaneousGesture(SpatialTapGesture().onEnded { tap in model.selection = plot.nearest(tap.location, level.items)?.id })
                    .simultaneousGesture(pan(plot))
                    .background(WheelReader { turn, at in model.turn(turn, plot, at: at) })
                    .contextMenu { if let it = level.items.first(where: { $0.id == hovered ?? model.selection }) { ThingMenu(model: model, item: it) } }
                    .accessibilityLabel(L("Map: size against time without use. The same things are in the list."))
                if !level.items.isEmpty { corner(plot, level) }
                if grabbed == nil, pulled == nil, let it = level.items.first(where: { $0.id == hovered }), plot.shows(plot.point(it)) { card(it, plot) }
                if level.lens.isClose { zoomed(plot, level.lens) }
            }
            .coordinateSpace(.named("plot"))
            .onChange(of: model.selection) { model.showSelected() }
        }
    }

    // MARK: Zoom

    /// Close up, the map moves under the hand.
    private func pan(_ plot: Plot) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("plot"))
            .onChanged { g in
                guard plot.lens.isClose, grabbed == nil else { return }
                let from = pulled ?? .zero
                pulled = g.translation
                model.turn(.move(dx: g.translation.width - from.width, dy: g.translation.height - from.height), plot, at: g.location)
            }
            .onEnded { _ in pulled = nil }
    }

    static func wayBack(_ lens: Lens) -> String {
        L("×\(lens.times.formatted(.number.precision(.fractionLength(lens.times < 10 ? 1 : 0)).locale(L10n.speech.locale))) · Whole Map")
    }

    private func zoomed(_ plot: Plot, _ lens: Lens) -> some View {
        Button(Self.wayBack(lens)) { model.level.lens = .whole }
            .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), height: 24))
            .background(tokens.panelColor, in: RoundedRectangle(cornerRadius: 6))
            .help(L("Show the whole map, ⌘0"))
            .fixedSize()
            .frame(width: plot.frame.width - 8, height: plot.frame.height - 8, alignment: .bottomTrailing)
            .position(x: plot.frame.midX, y: plot.frame.midY)
    }

    // MARK: The corner

    private func corner(_ plot: Plot, _ level: Level) -> some View {
        let x = plot.x(level.rest), y = plot.y(level.least), f = plot.frame
        let across = (f.minX...f.maxX).contains(x), up = (f.minY...f.maxY).contains(y)
        let left = max(f.minX, x), low = min(f.maxY, y)
        return ZStack(alignment: .topLeading) {
            if across { strip(plot, level, side: true).frame(width: 10, height: max(0, low - f.minY)).position(x: x, y: (f.minY + low) / 2) }
            if up { strip(plot, level, side: false).frame(width: max(0, f.maxX - left), height: 10).position(x: (left + f.maxX) / 2, y: y) }
            if across, up { handle(plot, level).position(x: x, y: y) }
        }
    }

    private func handle(_ plot: Plot, _ level: Level) -> some View {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                // One size at every text scale: the names keep clear of exactly this handle (`MapWords.controls`).
                .font(.caption.weight(.bold)).foregroundStyle(tokens.panelColor)
                .frame(width: 26, height: 26)
                .background(tokens.accentColor, in: Circle())
                .overlay(Circle().stroke(tokens.panelColor, lineWidth: 2))
                .contentShape(Circle().inset(by: -8))
                .gesture(drag(plot, level, x: true, y: true))
                .help(L("Drag the corner to change the rule"))
                .accessibilityLabel(L("Limit: bigger than \(Amount.size(level.least)), not used for \(Amount.span(days: level.rest))"))
    }

    /// Each side of the rule moves alone too.
    private func strip(_ plot: Plot, _ level: Level, side: Bool) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(drag(plot, level, x: side, y: !side))
            .onHover { inside in inside ? (side ? NSCursor.resizeLeftRight : .resizeUpDown).set() : NSCursor.arrow.set() }
            .accessibilityHidden(true)
    }

    private func drag(_ plot: Plot, _ level: Level, x: Bool, y: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("plot"))
            .onChanged { g in
                let from = grabbed ?? CGPoint(x: plot.x(level.rest), y: plot.y(level.least))
                grabbed = from
                model.pull(plot, to: CGPoint(x: from.x + g.translation.width, y: from.y + g.translation.height), x: x, y: y)
            }
            .onEnded { _ in grabbed = nil }
    }

    // MARK: Drawing

    private func draw(_ ctx: GraphicsContext, _ plot: Plot, _ level: Level, _ words: MapWords) {
        let f = plot.frame, line = tokens.lineColor, ink = tokens.inkColor, muted = tokens.mutedColor, accent = tokens.accentColor
        func rule(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: Double) { ctx.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(c), lineWidth: w) }
        func write(_ text: String, _ size: Double, _ c: Color, in r: CGRect) {
            ctx.draw(Text(text).font(.system(size: size * scale).monospacedDigit()).foregroundStyle(c), at: CGPoint(x: r.midX, y: r.midY))
        }
        for (d, _) in level.scale.ageLines(level.lens) { rule(CGPoint(x: plot.x(d), y: f.minY), CGPoint(x: plot.x(d), y: f.maxY), line, 0.5) }
        for t in words.ages { write(t.text, MapText.tick, muted, in: t.frame) }
        if level.items.isEmpty { return }
        for n in level.scale.sizeLines(level.lens) { rule(CGPoint(x: f.minX, y: plot.y(n)), CGPoint(x: f.maxX, y: plot.y(n)), line, 0.5) }
        for t in words.sizes { write(t.text, MapText.tick, muted, in: t.frame) }
        let corner = CGPoint(x: plot.x(level.rest), y: plot.y(level.least))
        // Close up, dots and the rule go on behind the edges of the view.
        let whole = ctx
        var ctx = ctx
        ctx.clip(to: Path(f.insetBy(dx: -12, dy: -12)))
        let left = max(f.minX, corner.x), low = min(f.maxY, corner.y)
        if left < f.maxX, low > f.minY {
            ctx.fill(Path(CGRect(x: left, y: f.minY, width: f.maxX - left, height: low - f.minY)), with: .color(accent.opacity(0.08)))
            if corner.x >= f.minX { rule(CGPoint(x: left, y: low), CGPoint(x: left, y: f.minY), accent, 1.5) }
            if corner.y <= f.maxY { rule(CGPoint(x: left, y: low), CGPoint(x: f.maxX, y: low), accent, 1.5) }
        }
        let seen = level.items.filter { plot.shows(plot.point($0)) }
        // A stem goes down to what the removal gives back; the rest is shared with clones elsewhere.
        for it in seen where it.shares {
            let p = plot.point(it), end = min(f.maxY, plot.y(it.frees)), on = level.isListed(it)
            let color = it.care.color.opacity(on ? 0.4 : 0.15)
            rule(CGPoint(x: p.x, y: p.y + 6), CGPoint(x: p.x, y: end), color, 1)
            rule(CGPoint(x: p.x - 4, y: end), CGPoint(x: p.x + 4, y: end), color, 1.5)
        }
        // Thin, slanted and without the colour of a kind: not the upright mark of a clone.
        for l in words.labels { if let way = l.leader { rule(way.from, way.to, muted.opacity(l.id == model.selection ? 1 : 0.6), 0.75) } }
        // Small first, so that the big ones lie on top; the rest is only a shadow of itself. What is
        // pointed at and what is selected lie above any crowd.
        func dot(_ it: Item) {
            let p: CGPoint = plot.point(it), on = level.isListed(it), chosen = it.id == model.selection || it.id == hovered
            let r = chosen ? 7.0 : 5.5
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            let color = it.care.color.opacity(on ? 1 : 0.4)
            ctx.fill(dot, with: .color(tokens.panelColor))
            if on, level.sealed == nil, level.isMarked(it) { ctx.fill(dot, with: .color(color)) }
            ctx.stroke(dot, with: .color(color), lineWidth: 2)
            if it.id == model.selection { ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)), with: .color(accent), lineWidth: 2) }
        }
        seen.reversed().forEach(dot)
        for id in [hovered, model.selection] { seen.first { $0.id == id }.map(dot) }
        let listed = Set(seen.filter(level.isListed).map(\.id))
        for l in words.labels {
            let c = listed.contains(l.id) || l.id == model.selection ? ink : muted
            whole.draw(Text(l.text).font(.system(size: MapText.name * scale).monospacedDigit()).foregroundStyle(c), at: CGPoint(x: l.frame.midX, y: l.frame.midY))
        }
    }

    private func card(_ it: Item, _ plot: Plot) -> some View {
        let p = plot.point(it), w: CGFloat = 264 * min(1.5, max(1, scale))
        let below = p.y < plot.size.height / 2
        let edge = w / 2 + 8
        let at = CGPoint(x: min(max(p.x, edge), max(edge, plot.size.width - edge)), y: below ? p.y + 16 : p.y - 16)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(it.name).scaledFont(size: 13, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(Amount.size(it.bytes)).scaledFont(size: 13).monospacedDigit()
            }
            Text("\(it.what). \(Words.since(it)).").scaledFont(size: 12)
            if it.shares { Text(L("Frees \(Words.frees(it.frees)): some of the files are clones and share space with others.")).scaledFont(size: 12) }
            Text(model.leftoverText(it) ?? it.after).scaledFont(size: 12).foregroundStyle(tokens.mutedColor)
            if let git = model.gitText(it) { Text(git).scaledFont(size: 12) }
            if let a = model.advice[it.id] { Text(a.text).scaledFont(size: 12) }
            if it.opens { Text(L("Double-click to look inside.")).scaledFont(size: 11).foregroundStyle(tokens.mutedColor) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(width: w)
        .background(tokens.elevatedColor, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .frame(width: w, height: 0, alignment: below ? .top : .bottom)
        .position(at)
        .allowsHitTesting(false)
    }
}

extension Model {
    /// The corner, or one of its sides, dragged to a point of the plot; past the ends it stays there.
    func pull(_ plot: Plot, to p: CGPoint, x: Bool = true, y: Bool = true) {
        if x { level.rest = plot.age(at: p.x) }
        if y { level.least = plot.bytes(at: p.y) }
    }

    /// The wheel, a pinch or a drag over a point of the plot.
    func turn(_ w: Wheel, _ plot: Plot, at p: CGPoint) {
        guard isIdle, !level.items.isEmpty else { return }
        switch w {
        case .zoom(let k): let at = plot.part(p); zoom(k, u: at.u, v: at.v)
        case .move(let dx, let dy): level.lens.move(-dx / plot.frame.width, dy / plot.frame.height)
        }
    }
}
