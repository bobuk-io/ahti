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

/// Every big thing is a dot by size and time since last use. The corner sets the rule.
struct MapView: View {
    @Bindable var model: Model
    @State private var hovered: Item.ID?
    @State private var grabbed: CGPoint?
    @State private var pulled: CGSize?
    @Environment(\.tokens) private var tokens

    var body: some View {
        GeometryReader { geo in
            let level = model.level, plot = Plot(size: geo.size, scale: level.scale, lens: level.lens)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in draw(ctx, plot, level) }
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

    private func zoomed(_ plot: Plot, _ lens: Lens) -> some View {
        Button(L("×\(lens.times.formatted(.number.precision(.fractionLength(lens.times < 10 ? 1 : 0)).locale(L10n.speech.locale))) · Whole Map")) { model.level.lens = .whole }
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

    private func draw(_ ctx: GraphicsContext, _ plot: Plot, _ level: Level) {
        let f = plot.frame, line = tokens.lineColor, ink = tokens.inkColor, muted = tokens.mutedColor, accent = tokens.accentColor
        func rule(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: Double) { ctx.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(c), lineWidth: w) }
        for (d, name) in level.scale.ageLines(level.lens) {
            rule(CGPoint(x: plot.x(d), y: f.minY), CGPoint(x: plot.x(d), y: f.maxY), line, 0.5)
            ctx.draw(Text(name).font(.system(size: 11).monospacedDigit()).foregroundStyle(muted), at: CGPoint(x: plot.x(d), y: f.maxY + 18))
        }
        if level.items.isEmpty { return }
        for n in level.scale.sizeLines(level.lens) {
            rule(CGPoint(x: f.minX, y: plot.y(n)), CGPoint(x: f.maxX, y: plot.y(n)), line, 0.5)
            ctx.draw(Text(Amount.size(n)).font(.system(size: 11).monospacedDigit()).foregroundStyle(muted), at: CGPoint(x: f.minX - 12, y: plot.y(n)), anchor: .trailing)
        }
        let corner = CGPoint(x: plot.x(level.rest), y: plot.y(level.least))
        // Close up, dots and the rule go on behind the edges of the view.
        var ctx = ctx
        let whole = ctx
        ctx.clip(to: Path(f.insetBy(dx: -12, dy: -12)))
        let left = max(f.minX, corner.x), low = min(f.maxY, corner.y)
        if left < f.maxX, low > f.minY {
            ctx.fill(Path(CGRect(x: left, y: f.minY, width: f.maxX - left, height: low - f.minY)), with: .color(accent.opacity(0.08)))
            if corner.x >= f.minX { rule(CGPoint(x: left, y: low), CGPoint(x: left, y: f.minY), accent, 1.5) }
            if corner.y <= f.maxY { rule(CGPoint(x: left, y: low), CGPoint(x: f.maxX, y: low), accent, 1.5) }
        }
        let seen = level.items.filter { plot.shows(plot.point($0)) }

        var taken = seen.map { CGRect(origin: plot.point($0), size: .zero).insetBy(dx: -7, dy: -7) }
        taken.append(CGRect(origin: corner, size: .zero).insetBy(dx: -15, dy: -15))
        // A stem goes down to what the removal gives back; the rest is shared with clones elsewhere.
        for it in seen where it.shares {
            let p = plot.point(it), end = min(f.maxY, plot.y(it.frees)), on = level.isListed(it)
            let color = it.care.color.opacity(on ? 0.4 : 0.15)
            rule(CGPoint(x: p.x, y: p.y + 6), CGPoint(x: p.x, y: end), color, 1)
            rule(CGPoint(x: p.x - 4, y: end), CGPoint(x: p.x + 4, y: end), color, 1.5)
        }
        // Small first, so that the big ones lie on top; the rest is only a shadow of itself.
        for it in seen.reversed() {
            let p: CGPoint = plot.point(it), on = level.isListed(it), chosen = it.id == model.selection || it.id == hovered
            let r = chosen ? 7.0 : 5.5
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            let color = it.care.color.opacity(on ? 1 : 0.4)
            ctx.fill(dot, with: .color(tokens.panelColor))
            if on, level.sealed == nil, level.isMarked(it) { ctx.fill(dot, with: .color(color)) }
            ctx.stroke(dot, with: .color(color), lineWidth: 2)
            if it.id == model.selection { ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)), with: .color(accent), lineWidth: 2) }
        }
        for it in seen.prefix(80) {
            let on = level.isListed(it), p = plot.point(it)
            let name = it.name.count > 26 ? "\(it.name.prefix(12))…\(it.name.suffix(12))" : it.name
            let text = ctx.resolve(Text(name).font(.system(size: 12)).foregroundStyle(on ? ink : muted))
            let s = text.measure(in: CGSize(width: 300, height: 40))
            let spots: [CGPoint] = [CGPoint(x: p.x + 11, y: p.y - s.height / 2), CGPoint(x: p.x - 11 - s.width, y: p.y - s.height / 2),
                         CGPoint(x: p.x - s.width / 2, y: p.y - 10 - s.height), CGPoint(x: p.x - s.width / 2, y: p.y + 10)]
            guard let at = spots.first(where: { o in
                let r = CGRect(origin: o, size: s)
                return r.minX >= f.minX && r.maxX <= f.maxX + 8 && r.minY >= 0 && r.maxY <= f.maxY && !taken.contains { $0.intersects(r) }
            }) else { continue }
            taken.append(CGRect(origin: at, size: s).insetBy(dx: -2, dy: 0))
            whole.draw(text, at: at, anchor: .topLeading)
        }
    }

    private func card(_ it: Item, _ plot: Plot) -> some View {
        let p = plot.point(it), w: CGFloat = 264
        let below = p.y < plot.size.height / 2
        let edge = w / 2 + 8
        let at = CGPoint(x: min(max(p.x, edge), max(edge, plot.size.width - edge)), y: below ? p.y + 16 : p.y - 16)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(it.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 8)
                Text(Amount.size(it.bytes)).monospacedDigit()
            }
            Text("\(it.what). \(Words.since(it)).").font(.system(size: 12))
            if it.shares { Text(L("Frees \(Words.frees(it.frees)): some of the files are clones and share space with others.")).font(.system(size: 12)) }
            Text(it.after).font(.system(size: 12)).foregroundStyle(tokens.mutedColor)
            if let git = model.gitText(it) { Text(git).font(.system(size: 12)) }
            if let a = model.advice[it.id] { Text(a.text).font(.system(size: 12)) }
            if it.opens { Text(L("Double-click to look inside.")).font(.system(size: 11)).foregroundStyle(tokens.mutedColor) }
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
