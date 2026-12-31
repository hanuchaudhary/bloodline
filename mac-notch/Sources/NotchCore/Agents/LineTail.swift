import Foundation

/// Incremental reader of one append-only JSONL file.
struct LineTail {
    static let startBytes = 1 << 20
    static let stepBytes = 4 << 20

    private var offset = 0
    private var length = 0
    private var inode: UInt64 = 0
    private var started = false
    /// The position is in the middle of a line.
    private var skipping = false
    /// Unix milliseconds of the last write.
    private(set) var modified = 0
    /// The first read began after the start of the file.
    private(set) var clipped = false

    init() {}

    /// Complete lines added since the last call: at most 4 MB, starting 1 MB before the end. `reset` means the file
    /// was replaced or cut, so earlier state is stale. `nil` when the file cannot be read.
    mutating func read(_ path: String) -> (reset: Bool, lines: [Data])? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        let size = Int(st.st_size)
        let reset = started && (st.st_ino != inode || size < offset)
        if reset { self = LineTail() }
        modified = st.modifiedMs
        if started && size == length { return (reset, []) }
        if !started && size > Self.startBytes {
            offset = size - Self.startBytes
            skipping = true
            clipped = true
        }
        inode = st.st_ino
        started = true
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let want = min(size - offset, Self.stepBytes)
        var data = Data(count: want)
        let got = want == 0 ? 0 : max(0, data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, want, off_t(offset)) })
        data = data.prefix(got)
        length = offset + got
        let newline = UInt8(ascii: "\n")
        var from = 0
        if skipping {
            guard let i = data.firstIndex(of: newline) else { offset += got; return (reset, []) }
            from = i + 1
            skipping = false
        }
        guard let last = data[from...].lastIndex(of: newline) else {
            if got == Self.stepBytes { offset += got; skipping = true } else { offset += from }
            return (reset, [])
        }
        offset += last + 1
        return (reset, data[from..<last].split(separator: newline))
    }
}

extension stat {
    var modifiedMs: Int { st_mtimespec.tv_sec * 1000 + st_mtimespec.tv_nsec / 1_000_000 }
}

/// A forgiving view of one JSON value.
struct JSON {
    let value: Any?

    init(_ value: Any?) { self.value = value is NSNull ? nil : value }
    init(_ data: Data) { self.init(try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) }

    subscript(key: String) -> JSON { JSON((value as? [String: Any])?[key]) }
    var string: String { value as? String ?? "" }
    var int: Int { (value as? NSNumber)?.intValue ?? 0 }
    var bool: Bool { value as? Bool ?? false }
    var array: [JSON] { (value as? [Any] ?? []).map { JSON($0) } }
    var exists: Bool { value != nil }
    /// Unix milliseconds of an RFC 3339 time, 0 when missing.
    var time: Int {
        let s = string
        guard !s.isEmpty else { return 0 }
        let date = (try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(s, strategy: .iso8601))
        return date.map { Int($0.timeIntervalSince1970 * 1000) } ?? 0
    }
}
