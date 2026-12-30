import AppKit
import SwiftUI

// One process per desktop instance. The compact launcher is idle until clicked.
@MainActor
final class FloatController:NSObject, NSApplicationDelegate, NSWindowDelegate {
    let host:NSRunningApplication
    let catalog = ProjectCatalog()
    let player = FloatPlayer()
    let button = FloatWindow(size:NSSize(width:96,height:30),player:false)
    let panel = FloatWindow(size:NSSize(width:332,height:212),player:true)
    private var expanded = false
    private var hiddenButton = false
    private var automatic = true
    private var lastBounds:CGRect?
    private var offset = CGSize(width:18,height:60)
    private var frontID:CGWindowID?
    private var readyAt = 0.0
    private var nextCheck = 0.0
    private var port:CFMessagePort?
    private var timer:Timer?

    init(_ host:NSRunningApplication) { self.host = host }
    private var window:FloatWindow { expanded ? panel : button }

    func applicationDidFinishLaunching(_ notification:Notification) {
        let control = LauncherButton(frame:NSRect(origin:.zero,size:button.frame.size))
        control.onClick = { [weak self] in self?.open(nil) }
        control.onHide = { [weak self] in self?.hiddenButton = true; self?.interrupt() }
        button.contentView = control
        button.delegate = self
        panel.delegate = self
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didDeactivateApplicationNotification,NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            nc.addObserver(self,selector:#selector(interrupt),name:name,object:nil)
        }
        timer = Timer(timeInterval:0.12,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer!,forMode:.common)
        sample()
    }

    @objc private func interrupt() {
        frontID = nil
        lastBounds = nil
        window.conceal()
    }

    // Only use the front window's owner, numeric ID and frame, never its pixels.
    private func frontWindow() -> (CGWindowID,CGRect)? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier,
              host.isActive, let top = NSScreen.screens.first?.frame.maxY,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
                as? [[String:Any]] else { return nil }
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let owner = row[kCGWindowOwnerPID as String] as? pid_t,
                  let number = row[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = row[kCGWindowBounds as String] as? [String:Any],
                  let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary),
                  rect.width > 180, rect.height > 100 else { continue }
            guard owner == host.processIdentifier else { return nil }
            return (number,CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height))
        }
        return nil
    }

    private func sample() {
        if host.isTerminated { player.stop(); NSApp.terminate(nil); return }
        if hiddenButton { return }
        guard let (number,bounds) = frontWindow() else { interrupt(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if number != frontID {
            interrupt()
            frontID = number
            readyAt = now + 0.55
        }
        guard now >= readyAt else { return }
        if expanded && automatic && now >= nextCheck {
            nextCheck = now + 0.65
            resolve()
        }
        if bounds != lastBounds {
            lastBounds = bounds
            window.place(in:bounds,offset:offset)
        }
        window.reveal()
    }

    func windowDidMove(_ notification:Notification) {
        guard let w = notification.object as? FloatWindow, w === window,
              let bounds = lastBounds, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        offset = CGSize(width:max(0,bounds.maxX-w.frame.maxX),height:max(0,bounds.maxY-w.frame.maxY))
    }

    private func resolve() {
        if let url = catalog.focused(), url != player.folder { player.watch(url) }
    }

    func open(_ root:URL?) {
        hiddenButton = false
        button.conceal()
        expanded = true
        automatic = root == nil
        if let root { player.watch(root) }
        else { resolve() }
        let view = FloatView(player:player,close:{ [weak self] in self?.close() },
                             choose:{ [weak self] in self?.choose() },
                             follow:{ [weak self] in self?.open(nil) },automatic:automatic)
        let content = FirstClick(rootView:view.clipShape(RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Theme.text.opacity(0.14))))
        content.sizingOptions = []
        panel.contentView = content
        lastBounds = nil
        sample()
    }

    func close() {
        panel.conceal()
        expanded = false
        player.stop()
        panel.contentView = nil
        lastBounds = nil
        sample()
    }

    private func choose() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let projects = catalog.projects()
        for entry in projects {
            guard let name = entry["name"], let path = entry["path"] else { continue }
            let item = menu.addItem(withTitle:name,action:#selector(selectProject(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = path
            item.toolTip = path
            if player.folder?.path == path { item.state = .on }
        }
        if projects.isEmpty { menu.addItem(withTitle:"No local Codex projects",action:nil,keyEquivalent:"").isEnabled = false }
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }

    @objc private func selectProject(_ item:NSMenuItem) {
        if let path = item.representedObject as? String, let root = catalog.listed(path) { open(root) }
    }

    func handle(_ command:String) -> String {
        switch command {
        case "launcher": break // Repeated discovery must never unhide or start watching.
        case "follow": open(nil)
        case "status": return (expanded ? "player" : "button") + (window.isVisible ? " visible" : " hidden")
        default:
            guard command.hasPrefix("project:"), let root = catalog.listed(String(command.dropFirst(8))) else { return "invalid" }
            open(root)
        }
        return "ok"
    }

    func register() -> Bool {
        var context = CFMessagePortContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),
                                           retain:nil,release:nil,copyDescription:nil)
        port = CFMessagePortCreateLocal(nil,FloatBridge.name(host.processIdentifier),{ _,_,data,info in
            guard let info, let data, CFDataGetLength(data) < 8192,
                  let request = String(data:data as Data,encoding:.utf8) else { return nil }
            let result = MainActor.assumeIsolated { Unmanaged<FloatController>.fromOpaque(info).takeUnretainedValue().handle(request) }
            return Unmanaged.passRetained(Data(result.utf8) as CFData)
        },&context,nil)
        guard let port else { return false }
        CFMessagePortSetDispatchQueue(port,.main)
        return true
    }

    func applicationWillTerminate(_ notification:Notification) {
        timer?.invalidate()
        player.stop()
        if let port { CFMessagePortInvalidate(port) }
    }
}
