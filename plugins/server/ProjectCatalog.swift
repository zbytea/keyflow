import Foundation
import SQLite3

/// Local Codex metadata only. Never pick the last background thread by recency.
struct ProjectCatalog {
    var home = ProcessInfo.processInfo.environment["CODEX_HOME"]
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path

    static func directory(_ raw:String) -> URL? {
        guard raw.hasPrefix("/"), !raw.contains("\0") else { return nil }
        let url = URL(fileURLWithPath:raw).resolvingSymlinksInPath().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard url.pathComponents.count >= 3, url.path != home.path,
              url.path != home.path + "/Library", !url.path.hasPrefix(home.path + "/Library/"),
              !url.pathComponents.contains(where:{ $0.hasPrefix(".") && $0 != ".worktrees" }),
              (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isReadableFile(atPath:url.path) else { return nil }
        return url
    }

    private func rows(_ query:String, value:String? = nil, settings:Bool = false) -> [[String]] {
        var db:OpaquePointer?, stmt:OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        let path = home + (settings ? "/.codex-global-state.sqlite" : "/state_5.sqlite")
        guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK,
              sqlite3_prepare_v2(db,query,-1,&stmt,nil) == SQLITE_OK else { return [] }
        if let value { sqlite3_bind_text(stmt,1,value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        var list = [[String]]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            list.append((0..<sqlite3_column_count(stmt)).map {
                sqlite3_column_text(stmt,$0).map { String(cString:$0) } ?? ""
            })
        }
        return list
    }

    func projects() -> [[String:String]] {
        let query = """
            SELECT p.name, r.path FROM projects p JOIN project_roots r ON p.id=r.project_id
            ORDER BY p.position, r.position
            """
        var seen = Set<String>()
        return rows(query).compactMap { row in
            guard row[1].hasPrefix("/"), seen.insert(row[1]).inserted else { return nil }
            return ["name":row[0],"path":row[1]]
        }
    }

    func listed(_ path:String) -> URL? {
        guard projects().contains(where:{ $0["path"] == path }) else { return nil }
        return Self.directory(path)
    }

    func focused() -> URL? {
        let entries = rows("""
            SELECT key, value FROM settings WHERE key IN ('desktop-last-route-v1','new-task-project-by-computer')
            OR key GLOB 'electron-owner-value:selected-project:*'
            """,settings:true)
        func object(_ prefix:String) -> [String:Any]? {
            let matches = entries.filter { $0[0].hasPrefix(prefix) }
            guard matches.count == 1 else { return nil }
            return try? JSONSerialization.jsonObject(with:Data(matches[0][1].utf8)) as? [String:Any]
        }
        guard let route = object("desktop-last-route-v1")?["route"] as? String,
              let path = URLComponents(string:route)?.path else { return nil }
        let parts = path.split(separator:"/")
        if parts.count == 2, parts[0] == "local", UUID(uuidString:String(parts[1])) != nil {
            return rows("SELECT cwd FROM threads WHERE id=? AND archived=0 LIMIT 1",
                        value:String(parts[1])).first?.first.flatMap(Self.directory)
        }
        guard ["/","/new","/local/new"].contains(path) else { return nil }
        let selected = object("electron-owner-value:selected-project:")
        let draft = object("new-task-project-by-computer")?.compactMap { key, value -> String? in
            let identity = try? JSONDecoder().decode([String].self,from:Data(key.utf8))
            return identity?.last == "local" ? value as? String : nil
        } ?? []
        let id = selected?["type"] as? String == "local" ? selected?["projectId"] as? String : nil
        guard let project = id ?? (draft.count == 1 ? draft.first : nil) else { return nil }
        let paths = rows("SELECT path FROM project_roots WHERE project_id=?",value:project)
        return paths.count == 1 ? Self.directory(paths[0][0]) : nil
    }
}
