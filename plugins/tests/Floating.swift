import AppKit
import SwiftUI
import SQLite3

/// Local-only AppKit integration test. No real chat, project or visible window.
@main
struct FloatingTest {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Keyflow-" + UUID().uuidString)
        let fm = FileManager.default
        let root = tmp.appendingPathComponent("what-if")
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:tmp) }
        setenv("CODEX_HOME",tmp.path,1)
        let code = root.appendingPathComponent("demo.py")
        try "x = 1\n".write(to:code,atomically:true,encoding:.utf8)
        let catalog = ProjectCatalog(home:tmp.path)
        func execute(_ file:String,_ sql:String) {
            var db:OpaquePointer?
            defer { sqlite3_close(db) }
            precondition(sqlite3_open(tmp.appendingPathComponent(file).path,&db) == SQLITE_OK)
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        }
        let id = UUID().uuidString
        let path = root.path.replacingOccurrences(of:"'",with:"''")
        execute("state_5.sqlite","""
            CREATE TABLE threads(id TEXT,cwd TEXT,archived INTEGER);
            INSERT INTO threads VALUES ('\(id)','\(path)',0);
            CREATE TABLE project_roots(project_id TEXT,path TEXT,position INTEGER);
            INSERT INTO project_roots VALUES ('test','\(path)',0);
            CREATE TABLE projects(id TEXT,name TEXT,position INTEGER);
            INSERT INTO projects VALUES ('test','what-if',0);
            """)
        execute(".codex-global-state.sqlite","""
            CREATE TABLE settings(key TEXT,value TEXT);
            INSERT INTO settings VALUES ('desktop-last-route-v1','{"route":"/local/\(id)"}');
            """)
        precondition(catalog.focused()?.path == root.path && catalog.listed(root.path)?.path == root.path)
        execute(".codex-global-state.sqlite","""
            UPDATE settings SET value='{"route":"/new"}';
            INSERT INTO settings VALUES ('electron-owner-value:selected-project:one','{"type":"local","projectId":"test"}');
            """)
        precondition(catalog.focused()?.path == root.path)
        execute(".codex-global-state.sqlite","DELETE FROM settings")
        precondition(catalog.focused() == nil)
        execute("state_5.sqlite","DELETE FROM project_roots")
        let controller = FloatController(.current)
        let player = controller.player
        let panel = controller.panel
        func wait(_ seconds:Double) { RunLoop.main.run(until:Date().addingTimeInterval(seconds)) }
        func until(_ reason:String,_ isReady:()->Bool) {
            let end = Date().addingTimeInterval(6)
            while !isReady() && Date() < end { wait(0.02) }
            precondition(isReady(),reason)
        }
        func shot(_ window:FloatWindow,_ filename:String) throws {
            wait(0.18)
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+filename+".png"))
        }
        controller.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
        precondition(controller.register())
        precondition(controller.handle("launcher") == "ok" && player.folder == nil)
        precondition(controller.handle("project:" + root.path) == "invalid")
        precondition(panel.styleMask.contains(.nonactivatingPanel) && panel.styleMask.contains(.resizable))
        precondition(controller.button.contentView?.hitTest(NSPoint(x:48,y:15)) is LauncherButton)
        try shot(controller.button,"float-button")
        precondition(controller.button.contentView!.accessibilityPerformPress())
        precondition(controller.handle("status").hasPrefix("player") && player.folder == nil)
        controller.open(root)
        until("baseline") { player.status == .watching }
        wait(0.95)
        panel.appearance = NSAppearance(named:.aqua)
        try shot(panel,"float-idle")
        player.demo()
        until("playing") { player.step > 0 }
        try "x = 2\nprint(x)\n".write(to:code,atomically:true,encoding:.utf8)
        until("event") { player.history.first?.patch.path == "demo.py" && player.step > 0 && !player.showingDemo }
        precondition(controller.handle("launcher") == "ok" && player.folder == root)
        player.toggle()
        try "x = 3\n".write(to:code,atomically:true,encoding:.utf8)
        until("queued") { player.pending.count == 1 }
        player.markRead()
        precondition(player.pending.isEmpty && !player.playing && player.history.count == 2)
        try shot(panel,"float-live")
        panel.appearance = NSAppearance(named:.darkAqua)
        panel.setContentSize(NSSize(width:272,height:170))
        try shot(panel,"float-small")
        controller.close()
        try "x = 4\n".write(to:code,atomically:true,encoding:.utf8)
        wait(0.5)
        precondition(controller.handle("status").hasPrefix("button"))
        precondition(player.folder == nil && player.history.isEmpty && player.patch == nil && player.status == .idle)
        controller.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
        print("PASS: button, window, real saves, demo, pause, history, mark read, collapse and release")
    }
}
