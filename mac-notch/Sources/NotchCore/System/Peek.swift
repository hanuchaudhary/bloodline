import Foundation
import SQLite3

/// Read-only views of other programs: SQLite queries, open files and working directories.
enum Peek {
    /// The first column of every row, or `nil` when the database cannot be read. Never writes, not even to the -shm file.
    static func rows(_ database: String, _ sql: String) -> [String]? {
        // Without a -shm file nobody has the database open in WAL mode, and `immutable` keeps SQLite from creating one.
        let mode = access(database + "-shm", F_OK) == 0 ? "readonly_shm=1" : "immutable=1"
        let path = database.replacing("%", with: "%25").replacing("?", with: "%3f").replacing("#", with: "%23")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2("file:\(path)?mode=ro&\(mode)", &db, flags, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 20)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        var rows: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let text = sqlite3_column_text(statement, 0) { rows.append(String(cString: text)) }
            case SQLITE_DONE: return rows
            default: return nil
            }
        }
    }

    /// Paths `pid` has open that contain `part`.
    static func openFiles(_ pid: Int32, containing part: String) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        var info = vnode_fdinfowithpath()
        let length = Int32(MemoryLayout.size(ofValue: info))
        return files.prefix(max(0, Int(got)) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE),
                  proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, length) == length,
                  withUnsafeBytes(of: &info.pvip.vip_path, { strstr($0.baseAddress!, part) }) != nil
            else { return nil }
            return string(&info.pvip.vip_path)
        }
    }

    /// Working directory of `pid`, empty when unknown.
    static func workingDirectory(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let length = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, length) == length else { return "" }
        return string(&info.pvi_cdir.vip_path)
    }

    /// Unix milliseconds when `pid` started, 0 when unknown.
    static func started(_ pid: Int32) -> Int {
        var info = proc_bsdinfo()
        let length = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, length) == length else { return 0 }
        return Int(info.pbi_start_tvsec) * 1000 + Int(info.pbi_start_tvusec) / 1000
    }

    /// The text in a C character array.
    private static func string<T>(_ characters: inout T) -> String {
        withUnsafeBytes(of: &characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
