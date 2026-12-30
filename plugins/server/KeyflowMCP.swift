import Foundation
import SQLite3

typealias Object = [String:Any]
private let resource = "ui://keyflow/player-v2.html"
private let panelResource = "ui://keyflow/thread-v2.html"
private let homeResource = "ui://keyflow/home-v1.html"
private let bin = URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
private let icons: [Object] = {
    guard let data = try? Data(contentsOf:bin.deletingLastPathComponent().appendingPathComponent("icon.png")) else { return [] }
    return [["src":"data:image/png;base64," + data.base64EncodedString(), "mimeType":"image/png","sizes":["64x64"]]]
}()
private let mime = "text/html;profile=mcp-app"
private let annotations: Object = ["readOnlyHint":true, "destructiveHint":false, "openWorldHint":false]
private let tools: [Object] = [
    ["name":"open_player", "title":"Open Keyflow",
     "description":"Show an interactive code replay panel. Pass only the current user-requested local project directory, or demo=true for sample code. Monitoring starts when the user clicks Open in the panel.",
     "inputSchema":["type":"object", "properties":[
         "directory":["type":"string","description":"Absolute path to the current local project."],
         "demo":["type":"boolean"]], "additionalProperties":false] as Object,
     "annotations":annotations,
     "_meta":["ui":["resourceUri":resource], "openai/outputTemplate":resource,
              "openai/widgetAccessible":true] as Object],
    ["name":"player_sync","title":"Keyflow playback",
     "description":"Private widget transport. Do not call from the conversation.",
     "inputSchema":["type":"object","properties":[
         "session":["type":"string"],
         "action":["type":"string","enum":["start","poll","close"]],
         "after":["type":"integer","minimum":0]] as Object,
         "required":["session","action"],"additionalProperties":false] as Object,
     "annotations":annotations,
     "_meta":["ui":["visibility":["app"]],"openai/visibility":"private","openai/widgetAccessible":true] as Object],
    ["name":"keyflow_home", "title":"Keyflow", "icons":icons,
     "description":"Choose a local Codex project to replay.",
     "inputSchema":["type":"object","properties":Object(),"additionalProperties":false] as Object,
     "annotations":annotations,
     "_meta":["ui":["resourceUri":homeResource,"visibility":["app"]] as Object,
              "openai/ui":["entrypoints":[["type":"global"]]],
              "openai/widgetAccessible":true] as Object],
    ["name":"keyflow_projects","title":"Keyflow projects",
     "description":"Refresh the project picker or select a listed project.",
     "inputSchema":["type":"object","properties":["path":["type":"string"]],"additionalProperties":false] as Object,
     "annotations":annotations,
     "_meta":["ui":["visibility":["app"]],"openai/visibility":"private","openai/widgetAccessible":true] as Object],
    ["name":"keyflow_panel", "title":"Keyflow", "icons":icons,
     "description":"Open a live replay tab in the current local conversation.",
     "inputSchema":["type":"object", "properties":Object(), "additionalProperties":false] as Object,
     "annotations":annotations,
     "_meta":["ui":["resourceUri":panelResource,"visibility":["app"]] as Object,
              "openai/ui":["entrypoints":[["type":"thread"]]],
              "openai/widgetAccessible":true] as Object]
]

// Global views have no reliable chat cwd. Read only the local project catalog,
// on demand. A missing or incompatible catalog must never select a fallback cwd.
private func projects() -> [[String:String]] {
    let home = ProcessInfo.processInfo.environment["CODEX_HOME"]
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
    var db:OpaquePointer?, stmt:OpaquePointer?
    defer { sqlite3_finalize(stmt); sqlite3_close(db) }
    let query = """
        SELECT p.name, r.path FROM projects p JOIN project_roots r ON p.id=r.project_id
        ORDER BY p.position, r.position
        """
    guard sqlite3_open_v2(home + "/state_5.sqlite",&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK,
          sqlite3_prepare_v2(db,query,-1,&stmt,nil) == SQLITE_OK else { return [] }
    var list = [[String:String]](), seen = Set<String>()
    while sqlite3_step(stmt) == SQLITE_ROW {
        guard let name = sqlite3_column_text(stmt,0), let path = sqlite3_column_text(stmt,1) else { continue }
        let raw = String(cString:path)
        if raw.hasPrefix("/"), seen.insert(raw).inserted {
            list.append(["name":String(cString:name),"path":raw])
        }
    }
    return list
}

private func result(_ message:String, _ meta:Object = [:], error:Bool = false) -> Object {
    ["content":[["type":"text","text":message]], "_meta":meta, "isError":error]
}

private func record(_ patch:Patch, id:Int) -> Object {
    var rows = [Object]()
    var size = 0
    for line in patch.rows {
        size += line.text.utf8.count + 96
        if size > 96 * 1024 { break }
        rows.append(["n":line.number,"kind":String(describing:line.kind),"text":line.text,"prefix":line.prefix])
    }
    var value:Object = ["id":id,"path":patch.path,"rows":rows,"plus":patch.plus,"minus":patch.minus,
                        "clipped":patch.clipped || rows.count < patch.rows.count]
    #if SNAPSHOT_LABEL
    if let label = patch.snapshotLabel { value["label"] = label }
    #endif
    return value
}

// All session state is accessed on the main queue. No project is scanned at
// startup, on tools/list, or when an old conversation card is redisplayed.
private final class Session {
    let root:URL
    var watcher:Watcher?
    var last = ProcessInfo.processInfo.systemUptime
    var status = WatchStatus.idle
    var total = 0
    var changes = [Object]()
    init(_ root:URL) { self.root = root }

    func start() {
        guard watcher == nil else { return }
        let observer = Watcher()
        watcher = observer
        status = .scanning
        observer.start(root,status:{ [weak self,weak observer] state in
            DispatchQueue.main.async {
                guard let self, let observer, self.watcher === observer else { return }
                self.status = state
            }
        },output:{ [weak self,weak observer] patch in
            DispatchQueue.main.async {
                guard let self, let observer, self.watcher === observer else { return }
                self.total += 1
                self.changes.append(record(patch,id:self.total))
                if self.changes.count > 64 { self.changes.removeFirst() }
            }
        })
    }
    func stop() {
        watcher?.stop()
        watcher = nil
        changes.removeAll()
        status = .idle
    }
    deinit { watcher?.stop() }
}

private final class Server {
    var sessions = [String:Session]()
    let html = try! String(contentsOf:bin.appendingPathComponent("player.html"),encoding:.utf8)

    func expire() {
        let now = ProcessInfo.processInfo.systemUptime
        for (token, session) in sessions {
            let idle = now - session.last
            if idle > 8 && session.watcher != nil { session.stop() }
            if idle > 3600 { sessions[token] = nil }
        }
    }
    func call(_ name:String, _ args:Object) -> Object {
        if name == "keyflow_home" || name == "keyflow_projects" {
            let list = projects()
            if name == "keyflow_projects", let path = args["path"] as? String {
                guard list.contains(where:{ $0["path"] == path }) else {
                    return result("Project no longer listed. Refresh and try again.",error:true)
                }
                return call("open_player",["directory":path])
            }
            return result("Keyflow",["projects":list,"demo":record(.demo,id:0)])
        }
        if name == "open_player" || name == "keyflow_panel" {
            // The thread entrypoint receives {}. Codex starts the local stdio
            // server in this thread's cwd. Never guess from a different chat.
            let panel = name == "keyflow_panel"
            var meta:Object = ["demo":record(.demo,id:0),"threadPanel":panel]
            if panel || args["demo"] as? Bool != true {
                let directory = panel ? FileManager.default.currentDirectoryPath : args["directory"] as? String
                guard let raw = directory, raw.hasPrefix("/"), !raw.contains("\0") else {
                    return result("Select a local project or request a demo.",error:true)
                }
                let root = URL(fileURLWithPath:raw).resolvingSymlinksInPath().standardizedFileURL
                let home = FileManager.default.homeDirectoryForCurrentUser
                guard root.pathComponents.count >= 3, root.path != home.path,
                      !root.path.hasPrefix(home.path + "/Library/"),
                      !root.pathComponents.contains(where:{ $0.hasPrefix(".") && $0 != ".worktrees" }),
                      (try? root.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,
                      FileManager.default.isReadableFile(atPath:root.path) else {
                    if panel {
                        meta["notice"] = "Open Keyflow in a local project to watch files."
                        return result("No local project selected.",meta)
                    }
                    return result("Choose a readable, non-hidden project folder.",error:true)
                }
                if sessions.count >= 24 {
                    guard let oldest = sessions.filter({ $0.value.watcher == nil }).min(by:{ $0.value.last < $1.value.last }) else {
                        return result("Close a Keyflow panel before opening another.",error:true)
                    }
                    sessions[oldest.key] = nil
                }
                let key = UUID().uuidString
                sessions[key] = Session(root)
                meta["session"] = key
                meta["project"] = root.lastPathComponent
                meta["path"] = root.path
            }
            return result(panel ? "Keyflow" : "Keyflow is ready. Use Open in the card to watch, or Play demo for sample code.",meta)
        }
        guard name == "player_sync", let key = args["session"] as? String, let session = sessions[key],
              let action = args["action"] as? String else {
            return result("Session expired. Open Keyflow again from the conversation.",error:true)
        }
        session.last = ProcessInfo.processInfo.systemUptime
        switch action {
        case "start":
            guard session.watcher != nil || sessions.values.filter({ $0.watcher != nil }).count < 3 else {
                return result("Close another Keyflow panel first.",error:true)
            }
            session.start()
        case "poll": break
        case "close": session.stop()
        default: return result("Unknown action.",error:true)
        }
        let after = args["after"] as? Int ?? 0
        let batch = session.changes.filter { ($0["id"] as? Int ?? 0) > after }.prefix(3)
        return result(session.status.rawValue,["events":Array(batch),"latest":session.total,
            "status":session.status.rawValue,"active":session.watcher != nil])
    }
    func handle(_ line:String) {
        guard let req = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Object,
              let id = req["id"], let method = req["method"] as? String else { return }
        let params = req["params"] as? Object ?? [:]
        var reply:Object = ["jsonrpc":"2.0","id":id]
        switch method {
        case "initialize":
            let v = params["protocolVersion"] as? String ?? ""
            reply["result"] = ["protocolVersion":["2024-11-05","2025-03-26","2025-06-18","2025-11-25"].contains(v) ? v : "2025-11-25",
                "capabilities":["tools":Object(),"resources":Object()],
                "serverInfo":["name":"keyflow","version":"0.3.0","icons":icons] as Object] as Object
        case "ping": reply["result"] = Object()
        case "tools/list": reply["result"] = ["tools":tools]
        case "resources/list": reply["result"] = ["resources":[
            ["uri":resource,"name":"Keyflow card","mimeType":mime],
            ["uri":panelResource,"name":"Keyflow","mimeType":mime],
            ["uri":homeResource,"name":"Keyflow projects","mimeType":mime]]]
        case "resources/templates/list": reply["result"] = ["resourceTemplates":[Object]()]
        case "resources/read" where [resource,panelResource,homeResource].contains(params["uri"] as? String ?? ""):
            let uri = params["uri"] as? String ?? resource
            let flags = uri == homeResource ? " data-panel data-home" : " data-panel"
            let text = uri == resource ? html : html.replacingOccurrences(of:"<html lang=\"en\">",with:"<html lang=\"en\"" + flags + ">")
            let meta:Object = ["ui":["prefersBorder":false,"csp":["connectDomains":[String](),"resourceDomains":[String]()]] as Object]
            reply["result"] = ["contents":[["uri":uri,"mimeType":mime,"text":text,"_meta":meta] as Object]]
        case "tools/call": reply["result"] = call(params["name"] as? String ?? "",params["arguments"] as? Object ?? [:])
        default: reply["error"] = ["code":-32601,"message":"Unknown method or resource"] as Object
        }
        if var data = try? JSONSerialization.data(withJSONObject:reply) {
            data.append(10)
            FileHandle.standardOutput.write(data)
        }
    }
}

@main struct KeyflowMCP {
    static func main() {
        let server = Server()
        let timer = DispatchSource.makeTimerSource(queue:.main)
        timer.schedule(deadline:.now()+1,repeating:1)
        timer.setEventHandler { server.expire() }
        timer.resume()
        DispatchQueue.global().async {
            while let line = readLine() { DispatchQueue.main.sync { server.handle(line) } }
            exit(0)
        }
        withExtendedLifetime(timer) { dispatchMain() }
    }
}
