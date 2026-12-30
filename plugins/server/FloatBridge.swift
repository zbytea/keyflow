import Foundation
import Darwin

// The Mach port lives in this login session. Only a show request is accepted.
// There is no file-content transport or persistent background service.
enum FloatBridge {
    static let bundle = "com.openai.codex"
    static func name(_ pid:pid_t) -> CFString { "keyflow.float.\(getuid()).\(pid)" as CFString }

    // Distinguish the desktop's own app-server from a CLI or an isolated test.
    static func desktopPID() -> pid_t? {
        var pid = getppid()
        for _ in 0..<3 {
            guard pid > 1 else { break }
            var info = proc_bsdinfo()
            let len = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,len) == len else { break }
            var path = [CChar](repeating:0,count:Int(MAXPATHLEN))
            if proc_pidpath(pid,&path,UInt32(path.count)) > 0 {
                let exe = URL(fileURLWithPath:String(cString:path))
                if exe.lastPathComponent == "ChatGPT" || exe.lastPathComponent == "Codex" {
                    let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    if Bundle(url:app)?.bundleIdentifier == bundle { return pid }
                }
            }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }

    static func send(to pid:pid_t, request:String) -> String? {
        guard let port = CFMessagePortCreateRemote(nil,name(pid)) else { return nil }
        var reply:Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(port,1,Data(request.utf8) as CFData,
                                               0.25,0.5,CFRunLoopMode.defaultMode.rawValue,&reply)
        guard status == kCFMessagePortSuccess, let reply else { return nil }
        return String(data:reply.takeRetainedValue() as Data, encoding:.utf8)
    }
}
