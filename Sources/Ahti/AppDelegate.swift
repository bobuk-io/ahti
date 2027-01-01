import BobukCore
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
    private(set) var growth: HostedWindowController!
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
        makeMenu().install()
        map.show()
        Task { await model.scan() }
    }

    func applicationWillTerminate(_: Notification) { model.processes.isSeen = false }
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
        reload.onPress = { _ in Task { await model.readAgain() } }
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
        growth = HostedWindowController(frameName: "Growth", window: {
            let window = ChromeWindow(contentRect: NSRect(origin: .zero, size: ChromeMetrics.windowSize(forBody: NSSize(width: 640, height: 680))), theme: theme, showsTitle: true)
            window.title = L("What Grew")
            window.contentMinSize = NSSize(width: 520, height: 400)
            return window
        }, rootView: { WhatGrewView(model: model, theme: theme) })
        model.showGrowth = { [weak self] in self?.showGrowth() }
        follow()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged), name: name, object: nil)
        }
    }

    /// Whether the person can see the window; the tests show none.
    var isSeen: (NSWindow) -> Bool = { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }

    /// The processes are read only for a window that is seen. One that is about to close still says that it is.
    @objc private func windowChanged(_ news: Notification) {
        guard let window = map.window, news.object as? NSWindow === window else { return }
        model.processes.isSeen = news.name != NSWindow.willCloseNotification && isSeen(window)
    }

    /// The strip shows what the model says: where one is, what can be pressed, how far the removal is.
    private func follow() {
        withObservationTracking {
            let level = model.level
            let title = model.mode != .map ? model.mode.title : level.folder.map { "\($0.name) · \(Amount.size($0.bytes))" } ?? (model.scanned ? L("Ahti · \(Amount.size(model.free)) free") : "Ahti")
            back.isEnabled = model.canGoBack
            reload.isEnabled = model.canReadAgain
            let done = model.work.flatMap { $0.total > 1 ? Double($0.done) / Double($0.total) : nil }
            if let window = map.window as? ChromeWindow { window.title = title; window.accentBar.progress = done }
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    // MARK: Menu

    /// A field with the cursor in it keeps its own meaning of a key.
    private var editor: NSTextView? { NSApplication.shared.keyWindow?.firstResponder as? NSTextView }

    @objc func sweep() { if let editor { editor.deleteToBeginningOfLine(nil) } else { Task { await model.removeMarked() } } }
    /// What belongs to the map does nothing while something else stands in its place, whatever key asks for it.
    private func onMap(_ work: () -> Void) { if model.mode == .map { work() } }

    @objc func reveal() { model.shownItem.map(model.reveal) }
    @objc func putBack() { Task { await model.undo() } }
    @objc func scan() { Task { await model.readAgain() } }
    @objc func goIn() { if let editor { editor.moveToEndOfDocument(nil) } else { onMap { if let it = model.selected { Task { await model.enter(it) } } } } }
    @objc func goUp() { if let editor { editor.moveToBeginningOfDocument(nil) } else { model.up() } }
    @objc func goBack() { model.up() }
    @objc func zoomIn() { onMap { model.zoom(1.5) } }
    @objc func zoomOut() { onMap { model.zoom(1 / 1.5) } }
    @objc func zoomAll() { onMap { model.level.lens = .whole } }
    @objc func toggleList() { onMap { model.showsList.toggle() } }
    @objc func askAgent() { onMap { model.askAgent(model.selected) } }
    @objc func askJev() { onMap { Task { await model.askJev() } } }
    @objc func showSettings() { settings.show() }
    @objc func showMap() { map.show(); model.show(.map) }
    @objc func showDuplicates() { map.show(); model.show(.duplicates) }
    @objc func showApplications() { map.show(); model.show(.applications) }
    @objc func showProcesses() { map.show(); model.show(.processes) }
    @objc func showGrowth() { model.history.refresh(); growth.show() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let typing = editor != nil
        // What acts on the map has nothing to act on while something else stands in its place.
        if model.mode != .map, let action = item.action, [#selector(zoomIn), #selector(zoomOut), #selector(zoomAll), #selector(toggleList), #selector(askJev), #selector(askAgent)].contains(action) { return false }
        switch item.action {
        case #selector(sweep):
            item.title = model.mode == .applications ? L("Remove Application…") : L("Move to Trash")
            return typing || model.canRemoveMarked
        case #selector(reveal): return model.shownItem?.placed == true
        case #selector(putBack): return model.canUndo
        case #selector(scan):
            item.title = model.mode == .applications ? L("Read the Applications Again") : L("Read the Disk Again")
            return model.canReadAgain
        case #selector(goIn): return typing || model.isIdle && model.mode == .map && model.selected?.opens == true
        case #selector(showMap), #selector(showDuplicates), #selector(showApplications), #selector(showProcesses):
            let mode: Model.Mode = switch item.action { case #selector(showDuplicates): .duplicates; case #selector(showApplications): .applications; case #selector(showProcesses): .processes; default: .map }
            item.state = model.mode == mode ? .on : .off
            // The window comes to the front at any time; the other ones wait until nothing is on its way.
            return mode == .map || model.canShow(mode)
        case #selector(goUp): return typing || model.canGoBack
        case #selector(goBack): return model.canGoBack
        case #selector(zoomIn): return model.isIdle && !model.level.items.isEmpty
        case #selector(zoomOut), #selector(zoomAll): return model.level.lens.isClose
        case #selector(toggleList): item.title = model.showsList ? L("Hide List") : L("Show List"); return true
        case #selector(askAgent): item.title = L("Sort Out with \(model.agentName())…"); return model.scanned && !model.isReading
        case #selector(askJev): return model.isIdle && !model.unknown.isEmpty
        default: return true
        }
    }

    func makeMenu() -> MainMenu {
        let menu = MainMenu(app: "Ahti", target: self, settings: #selector(showSettings))
        menu.file {
            $0.item(L("Move to Trash"), #selector(sweep), "\u{8}")
            $0.item(L("Show in Finder"), #selector(reveal), "r", [.command, .shift])
            $0.line()
            $0.item(L("Sort Out with an Agent…"), #selector(askAgent), "j")
            $0.item(L("Ask Jev About Unclear Folders"), #selector(askJev))
        }
        menu.edit(undo: { $0.item(L("Put Back from Trash"), #selector(putBack), "z") })
        menu.view {
            $0.item(L("Zoom In"), #selector(zoomIn), "=")
            $0.item(L("Zoom Out"), #selector(zoomOut), "-")
            $0.item(L("Whole Map"), #selector(zoomAll), "0")
            $0.line()
            $0.item(L("Hide List"), #selector(toggleList), "l", [.command, .option])
            $0.item(L("What Grew"), #selector(showGrowth), "g")
            $0.item(L("Find Duplicates"), #selector(showDuplicates), "d")
            $0.item(L("Applications"), #selector(showApplications), "u")
            $0.item(L("CPU and Memory"), #selector(showProcesses), "p")
            $0.item(L("Read the Disk Again"), #selector(scan), "r")
        }
        menu.menu(L("Go")) {
            $0.item(L("Into Folder"), #selector(goIn), "\u{F701}")
            $0.item(L("Up"), #selector(goUp), "\u{F700}")
            $0.item(L("Back"), #selector(goBack), "[")
        }
        menu.window { $0.item(L("Map"), #selector(showMap), "1") }
        return menu
    }
}
