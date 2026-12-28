import AhtiCore
import AppKit
import BobukUI
import Observation
import SwiftUI

@MainActor extension ThemeStore {
    static let ahti = ThemeStore(keys: StorageKeys(appearance: "appTheme", palette: "appThemePalette"), defaultAppearance: .system, defaultPreset: .amber)
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let model: Model
    let adviser: Adviser
    private let theme: ThemeStore
    private(set) var map: HostedWindowController!
    private(set) var settings: HostedWindowController!
    private let back = StripButton(glyph: .back, label: L("Up · ⌘↑"))
    private let reload = StripButton(glyph: .reload, label: L("Read the disk again · ⌘R"))

    /// The tests bring a model on a made-up home folder.
    init(model: Model? = nil, theme: ThemeStore? = nil, adviser: Adviser? = nil) {
        let model = model ?? Model()
        self.model = model
        self.theme = theme ?? .ahti
        self.adviser = adviser ?? Adviser(model: model)
        super.init()
        build()
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.mainMenu = makeMenu()
        map.show()
        Task { await model.scan() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows seen: Bool) -> Bool {
        if !seen { map.show() }
        return true
    }
    /// The agent is a program of its own and must not outlive the window.
    private var leaving = false
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        if leaving { return .terminateLater }
        leaving = true
        Task { await adviser.shutdown(); app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // MARK: Windows

    private func build() {
        let theme = theme, model = model, adviser = adviser
        back.onPress = { _ in model.up() }
        reload.onPress = { _ in Task { await model.scan() } }
        model.agentName = { adviser.preferences.agent.name }
        model.askAgent = { [weak self] it in adviser.open(about: it, theme: theme) { self?.settings.show() } }
        map = HostedWindowController(frameName: "Map", releasesContentOnClose: false, window: { [back, reload] in
            let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), theme: theme, leading: [back], trailing: [reload], showsTitle: true)
            window.title = "Ahti"
            window.contentMinSize = NSSize(width: 860, height: 560)
            return window
        }, rootView: { [weak self] in ContentView(model: model, theme: theme) { self?.settings.show() } })
        // Closing the map ends the app, also when the chat is still open.
        map.onClose = { NSApplication.shared.terminate(nil) }
        settings = HostedWindowController(frameName: "Settings", window: {
            let window = ChromeWindow(contentRect: NSRect(origin: .zero, size: ChromeMetrics.windowSize(forBody: NSSize(width: 480, height: 640))), theme: theme, showsTitle: true)
            window.title = L("Settings")
            window.contentMinSize = NSSize(width: 480, height: 360)
            return window
        }, rootView: { SettingsRoot(theme: theme, preferences: adviser.preferences) })
        follow()
    }

    /// The strip shows what the model says: where one is, what can be pressed, how far the removal is.
    private func follow() {
        withObservationTracking {
            let level = model.level
            let title = level.folder.map { "\($0.name) · \(Words.size($0.bytes))" } ?? (model.scanned ? L("Ahti · \(Words.size(model.free)) free") : "Ahti")
            back.isEnabled = model.levels.count > 1
            reload.isEnabled = model.isIdle
            let done = model.work.flatMap { $0.total > 1 ? Double($0.done) / Double($0.total) : nil }
            if let window = map.window as? ChromeWindow { window.title = title; window.accentBar.progress = done }
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    // MARK: Menu

    /// A field with the cursor in it keeps its own meaning of a key.
    private var editor: NSTextView? { NSApplication.shared.keyWindow?.firstResponder as? NSTextView }

    @objc func sweep() { if let editor { editor.deleteToBeginningOfLine(nil) } else { Task { await model.sweep() } } }
    @objc func reveal() { model.selected.map(model.reveal) }
    @objc func putBack() { Task { await model.undo() } }
    @objc func scan() { Task { await model.scan() } }
    @objc func goIn() { if let editor { editor.moveToEndOfDocument(nil) } else if let it = model.selected { Task { await model.enter(it) } } }
    @objc func goUp() { if let editor { editor.moveToBeginningOfDocument(nil) } else { model.up() } }
    @objc func goBack() { model.up() }
    @objc func zoomIn() { model.zoom(1.5) }
    @objc func zoomOut() { model.zoom(1 / 1.5) }
    @objc func zoomAll() { model.level.lens = .whole }
    @objc func toggleList() { model.showsList.toggle() }
    @objc func askAgent() { model.askAgent(model.selected) }
    @objc func askJev() { Task { await model.askJev() } }
    @objc func showSettings() { settings.show() }
    @objc func showMap() { map.show() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let typing = editor != nil
        switch item.action {
        case #selector(sweep): return typing || model.canSweep
        case #selector(reveal): return model.selected?.placed == true
        case #selector(putBack): return model.isIdle && !model.swept.isEmpty
        case #selector(scan): return model.isIdle
        case #selector(goIn): return typing || model.isIdle && model.selected?.opens == true
        case #selector(goUp): return typing || model.levels.count > 1
        case #selector(goBack): return model.levels.count > 1
        case #selector(zoomIn): return model.isIdle && !model.level.items.isEmpty
        case #selector(zoomOut), #selector(zoomAll): return model.level.lens.isClose
        case #selector(toggleList): item.title = model.showsList ? L("Hide List") : L("Show List"); return true
        case #selector(askAgent): item.title = L("Sort Out with \(model.agentName())…"); return model.scanned && !model.isReading
        case #selector(askJev): return model.isIdle && !model.unknown.isEmpty
        default: return true
        }
    }

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String, _ fill: (NSMenu) -> Void) {
            let m = NSMenu(title: title)
            fill(m)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
        }
        func own(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) {
            let it = m.addItem(withTitle: title, action: action, keyEquivalent: key)
            it.keyEquivalentModifierMask = flags
            it.target = self
        }
        menu("Ahti") { m in
            m.addItem(withTitle: L("About Ahti"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            m.addItem(.separator())
            own(m, L("Settings…"), #selector(showSettings), ",")
            m.addItem(.separator())
            m.addItem(withTitle: L("Hide Ahti"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            m.addItem(withTitle: L("Quit Ahti"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        menu(L("File")) { m in
            own(m, L("Move to Trash"), #selector(sweep), "\u{8}")
            own(m, L("Show in Finder"), #selector(reveal), "r", [.command, .shift])
            m.addItem(.separator())
            own(m, L("Sort Out with an Agent…"), #selector(askAgent), "j")
            own(m, L("Ask Jev About Unclear Folders"), #selector(askJev))
        }
        menu(L("Edit")) { m in
            own(m, L("Put Back from Trash"), #selector(putBack), "z")
            m.addItem(.separator())
            m.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            m.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            m.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            m.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        }
        menu(L("View")) { m in
            own(m, L("Zoom In"), #selector(zoomIn), "=")
            own(m, L("Zoom Out"), #selector(zoomOut), "-")
            own(m, L("Whole Map"), #selector(zoomAll), "0")
            m.addItem(.separator())
            own(m, L("Hide List"), #selector(toggleList), "l", [.command, .option])
            own(m, L("Read the Disk Again"), #selector(scan), "r")
        }
        menu(L("Go")) { m in
            own(m, L("Into Folder"), #selector(goIn), "\u{F701}")
            own(m, L("Up"), #selector(goUp), "\u{F700}")
            own(m, L("Back"), #selector(goBack), "[")
        }
        menu(L("Window")) { m in
            own(m, L("Map"), #selector(showMap), "1")
            m.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            NSApplication.shared.windowsMenu = m
        }
        return main
    }
}
