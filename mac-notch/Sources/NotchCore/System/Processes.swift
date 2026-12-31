import Foundation

/// The process table, read straight from the kernel.
public enum Processes {
    private static let agentWords = ["claude", "codex", "opencode", "copilot", "gemini", "node", "bun"]

    /// Every process on this machine; empty on failure. A Node or Bun program goes by its script's path.
    public static func list() -> [ProcessRow] {
        // Unlike `proc_pidinfo`, this also gives the terminal of root's processes, such as the `login` above a shell.
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        let table = [kinfo_proc](unsafeUninitializedCapacity: size / stride + 64) { buffer, count in
            var bytes = buffer.count * stride
            count = sysctl(&mib, 3, buffer.baseAddress, &bytes, nil, 0) == 0 ? bytes / stride : 0
        }
        var ttys: [dev_t: String] = [-1: ""]    // NODEV
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var rows: [ProcessRow] = []
        rows.reserveCapacity(table.count)
        for info in table {
            let pid = info.kp_proc.p_pid
            guard pid > 0 else { continue }     // The kernel
            let device = info.kp_eproc.e_tdev
            let tty = ttys[device] ?? ttyName(device)
            ttys[device] = tty
            let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
            var command = length > 0
                ? path.withUnsafeBytes { String(decoding: $0.prefix(length), as: UTF8.self) }
                : withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if command == "node" || command == "bun" || command.hasSuffix("/node") || command.hasSuffix("/bun") {
                command = scriptPath(pid) ?? command
            }
            if !command.isEmpty {
                rows.append(ProcessRow(pid: pid, parent: info.kp_eproc.e_ppid, tty: tty, command: command))
            }
        }
        return rows
    }

    /// The processes an adapter may ask about, agents and their children, so that polls do not search the whole table.
    static func relevant(_ all: [ProcessRow]) -> [ProcessRow] {
        // `strstr` rather than `contains`, which costs more than the rest of a poll over hundreds of paths.
        let agents = Set(all.lazy.filter { row in agentWords.contains { strstr(row.command, $0) != nil } }.map(\.pid))
        return all.filter { agents.contains($0.pid) || agents.contains($0.parent) }
    }

    /// `devname_r` may search all of /dev, so it only runs when the usual name is wrong.
    private static func ttyName(_ device: dev_t) -> String {
        let usual = String(format: "ttys%03d", device & 0xffffff)
        var st = stat()
        if stat("/dev/" + usual, &st) == 0 && st.st_rdev == device { return usual }
        var name = [CChar](repeating: 0, count: 64)
        guard devname_r(device, S_IFCHR, &name, Int32(name.count)) != nil else { return "" }
        return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// The script a Node or Bun process runs, such as `/opt/homebrew/bin/gemini`.
    private static func scriptPath(_ pid: Int32) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        return script(arguments: bytes.prefix(size))
    }

    /// The first argument that is not an option. The bytes hold the argument count, the executable's path, padding,
    /// then the arguments, each ending in a zero.
    static func script(arguments bytes: ArraySlice<UInt8>) -> String? {
        let header = MemoryLayout<Int32>.size
        guard bytes.count > header else { return nil }
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var rest = bytes.dropFirst(header).drop { $0 != 0 }.drop { $0 == 0 }
        for i in 0..<max(0, count) {
            guard !rest.isEmpty else { return nil }
            let word = rest.prefix { $0 != 0 }
            if i > 0, let first = word.first, first != UInt8(ascii: "-") { return String(decoding: word, as: UTF8.self) }
            rest = rest.dropFirst(word.count + 1)
        }
        return nil
    }
}
