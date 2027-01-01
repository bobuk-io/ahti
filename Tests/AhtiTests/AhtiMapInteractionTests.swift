@testable import Ahti
@testable import AhtiCore
import AppKit
import BobukUI
import SwiftUI
import Testing

extension OnTheMainThread { @MainActor @Suite struct AhtiMapInteractionTests {
    /// Invented things; no disk is read.
    func model(_ n: Int, listed: Int? = nil) throws -> Model {
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = (0..<n).map { i in
            var it = Item(name: "thing \(i)", path: "/h/\(i)", what: "Cache", care: i % 4 == 3 ? .own : .regen, bytes: UInt64(200 - i) * 1_000_000_000)
            it.idle = i < listed ?? n ? 200 + i : 3
            return it
        }
        m.level.least = smallest; m.level.rest = 30
        return m
    }

    @Test func arrowsInAnEmptyListDoNothing() throws {
        for m in [try model(0), try model(4, listed: 0)] {
            m.step(1); m.step(-1)
            #expect(m.selection == nil && m.selected == nil)
        }
    }

    @Test func arrowsStartAtAnEndAndStopAtTheEnds() throws {
        let m = try model(5), ids = m.level.listed.map(\.id)
        m.step(1)
        #expect(m.selection == ids.first)
        m.step(-1)
        #expect(m.selection == ids.first)
        m.selection = nil
        m.step(-1)
        #expect(m.selection == ids.last)
        m.step(1)
        #expect(m.selection == ids.last)
        m.step(-1)
        #expect(m.selection == ids[3])
    }

    @Test func arrowsNeverChangeAMark() throws {
        let m = try model(12), marks = m.level.marked.map(\.id)
        #expect(!marks.isEmpty && marks.count < 12)
        for by in [1, 1, 1, -1, 1, 1, -1, -1] { m.step(by); #expect(m.level.marked.map(\.id) == marks && m.level.chosen.isEmpty) }
        // Space is the one that marks, and it moves nothing.
        let it = try #require(m.selected)
        m.toggle(it)
        #expect(m.level.isMarked(it) != marks.contains(it.id) && m.selection == it.id)
    }

    @Test func aThingChosenOnTheMapIsWhereTheArrowsGoOn() throws {
        let m = try model(6, listed: 4), plot = Plot(size: CGSize(width: 800, height: 600), scale: m.level.scale)
        let third = m.level.items[2]
        m.selection = plot.nearest(plot.point(third), m.level.items)?.id
        #expect(m.selected == third)
        m.step(1)
        #expect(m.selection == m.level.items[3].id)
        // Outside the list the arrows start anew.
        m.selection = m.level.items[5].id
        m.step(1)
        #expect(m.selection == m.level.items[0].id)
    }

    @Test func theSelectionComesIntoViewCloseUp() throws {
        let m = try model(6)
        m.zoom(12, u: 0, v: 0)
        m.step(1)
        func isSeen() -> Bool { let p = Plot(size: CGSize(width: 800, height: 600), scale: m.level.scale, lens: m.level.lens); return m.selected.map { p.shows(p.point($0)) } == true }
        #expect(!isSeen())
        m.showSelected()
        #expect(isSeen() && m.level.lens.isClose)
        let lens = m.level.lens
        m.showSelected()
        #expect(m.level.lens == lens)
    }

    /// The real views in a window that is never shown.
    @Test func theListScrollsToTheSelectionAndTheMapShowsIt() async throws {
        let m = try model(60)
        m.zoom(12, u: 0, v: 0)
        let theme = ThemeStore(defaults: try #require(UserDefaults(suiteName: "io.bobuk.ahti.interaction")), defaultPreset: .amber, appliesToApplication: false)
        _ = NSApplication.shared
        let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), theme: theme, showsTitle: true)
        defer { window.close() }
        window.setContent(ContentView(model: m, theme: theme))
        try await Task.sleep(for: .milliseconds(300))
        func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        let content = try #require(window.contentView)
        let list = try #require(scrolls(content).max { $0.documentView?.frame.height ?? 0 < $1.documentView?.frame.height ?? 0 })
        let top = list.contentView.bounds.minY, marks = m.level.marked.map(\.id)
        m.step(-1)
        try await Task.sleep(for: .milliseconds(400))
        #expect(m.selection == m.level.listed.last?.id && list.contentView.bounds.minY > top + 500, "\(top) \(list.contentView.bounds)")
        let plot = Plot(size: CGSize(width: 600, height: 500), scale: m.level.scale, lens: m.level.lens)
        let last = try #require(m.selected)
        #expect(plot.shows(plot.point(last)))
        #expect(m.level.marked.map(\.id) == marks && !window.isVisible)
        m.selection = m.level.listed.first?.id
        try await Task.sleep(for: .milliseconds(400))
        #expect(list.contentView.bounds.minY < 100)
    }

    /// The numbers and the longest warning fit into the smallest window the app allows.
    @Test func theSmallestWindowStaysSmall() async throws {
        let m = try model(12), theme = ThemeStore(defaults: try #require(UserDefaults(suiteName: "io.bobuk.ahti.interaction")), defaultPreset: .amber, appliesToApplication: false)
        _ = NSApplication.shared
        for tool in [nil, Tool.simulators] {
            m.level.tool = tool
            for it in m.level.items { m.level.chosen[it.id] = true }
            #expect(m.summary.warning != nil)
            let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560), theme: theme, showsTitle: true)
            window.setContent(ContentView(model: m, theme: theme))
            try await Task.sleep(for: .milliseconds(300))
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(window.frame.size == NSSize(width: 860, height: 560))
            window.close()
        }
    }

    /// What Grew too: its long texts must not ask for the height of a window with no width.
    @Test func theWindowOfWhatGrewStaysAsLowAsItMayBe() async throws {
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" }), store = ScanHistory(folder: h.places.history)
        for n in [1, 2] { _ = store.save(Snapshot(at: 1_795_000_000_000 + n, roots: [.init(path: h.places.home, spot: .init(name: "home", bytes: UInt64(n) * 1_000_000_000, thing: true))])) }
        m.history.refresh(); await m.history.done()
        #expect(m.history.growth?.changes.count == 1)
        let theme = ThemeStore(defaults: try #require(UserDefaults(suiteName: "io.bobuk.ahti.interaction")), defaultPreset: .amber, appliesToApplication: false)
        _ = NSApplication.shared
        let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), theme: theme, showsTitle: true)
        defer { window.close() }
        window.setContent(WhatGrewView(model: m, theme: theme))
        try await Task.sleep(for: .milliseconds(300))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.frame.size == NSSize(width: 520, height: 400))
    }

    /// Finder's icon only for what is one file or folder of its own, and both kinds grow with the text.
    @Test func theIconIsOfTheFileOrOfTheKind() {
        let file = Item(name: "a", path: "/h/a", symbol: "shippingbox", care: .regen, bytes: 1)
        var ordered = file, parts = file, fixed = file
        ordered.order = "id"; parts.parts = [.init(path: "/h/b", dev: 1, ino: 1)]; fixed.fixed = true
        #expect(Icon.file(file) == .file(path: "/h/a"))
        #expect([ordered, parts, fixed].allSatisfy { Icon.file($0) == nil })
        for it in [file, ordered] { for scale in [1.0, 1.6] {
            #expect(abs(NSHostingView(rootView: Icon(item: it).environment(\.panelTextScale, scale)).fittingSize.width - 24 * scale) < 1)
        } }
    }

    /// On the map the colour alone tells the kinds apart.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func everyKindHasAColourOfItsOwn(_ look: NSAppearance.Name) throws {
        var seen: [NSColor] = []
        try #require(NSAppearance(named: look)).performAsCurrentDrawingAppearance { seen = Care.allCases.compactMap { NSColor($0.color).usingColorSpace(.sRGB) } }
        #expect(seen.count == Care.allCases.count)
        for (n, a) in seen.enumerated() { for b in seen[(n + 1)...] {
            let red = abs(a.redComponent - b.redComponent), green = abs(a.greenComponent - b.greenComponent), blue = abs(a.blueComponent - b.blueComponent)
            #expect(red + green + blue > 0.3)
        } }
    }

    @Test func theNamesFollowZoomSizeAndTextWithoutMovingADot() throws {
        let m = try model(90), ruler = TextRuler()
        m.step(1)
        var seen: [[MapLabelLayout.Label]] = []
        for size in [CGSize(width: 480, height: 420), CGSize(width: 900, height: 640)] {
            for scale in [1.0, 1.6, 2] {
                for zoom in [1.0, 4] {
                    m.level.lens = .whole
                    if zoom > 1 { m.zoom(zoom, u: 0.5, v: 0.95) }
                    let plot = Plot(size: size, scale: m.level.scale, lens: m.level.lens), dots = m.level.items.map(plot.point)
                    let words = MapWords(plot, m.level, selection: m.selection, scale: scale, ruler: ruler)
                    #expect(m.level.items.map(plot.point) == dots && !words.labels.isEmpty)
                    let ticks = (words.ages + words.sizes).map(\.frame)
                    #expect(words.controls.count == (zoom > 1 ? 1 : 0) + (plot.shows(CGPoint(x: plot.x(m.level.rest), y: plot.y(m.level.least))) ? 1 : 0))
                    for l in words.labels {
                        #expect(!(ticks + words.controls).contains { $0.intersects(l.frame) } && l.frame.maxX <= size.width && l.frame.minX >= plot.frame.minX)
                        // The font grows with the scale and never shrinks to fit.
                        #expect(l.frame.height >= 14 * scale && l.frame.width >= ruler.size(l.text, 12 * scale).width)
                    }
                    if let it = m.selected, plot.shows(plot.point(it)) { #expect(words.labels.first?.id == it.id) }
                    for (n, t) in ticks.enumerated() { #expect(!ticks[(n + 1)...].contains { $0.intersects(t) }) }
                    #expect(!seen.contains(words.labels))
                    seen.append(words.labels)
                }
            }
        }
    }
} }
