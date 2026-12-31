/// One message on the earbuds' control channel.
struct BudsFrame: Equatable, Sendable {
    static let start: UInt8 = 0x55
    static let headerSize = 8
    static let maxPayload = 512
    private static let crcBit: UInt16 = 0x0020
    private static let errorMask: UInt16 = 0x001F

    var command: UInt16
    var operation: UInt8
    var payload: [UInt8] = []
    /// The earbuds refused the request.
    var isError = false

    /// The bytes of a request.
    var encoded: [UInt8] {
        let size = UInt16(payload.count)
        var bytes: [UInt8] = [Self.start, 0x60, 0x01, command.low, command.high, size.low, size.high, operation]
        bytes += payload
        let crc = Self.crc(bytes)
        return bytes + [crc.low, crc.high]
    }

    /// CRC-16/MODBUS.
    static func crc(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0xFFFF) { crc, byte in
            (0..<8).reduce(crc ^ UInt16(byte)) { crc, _ in crc & 1 == 1 ? crc >> 1 ^ 0xA001 : crc >> 1 }
        }
    }

    /// Finds frames in a stream that splits and joins them freely.
    struct Decoder {
        private var buffer: [UInt8] = []

        mutating func append(_ bytes: [UInt8]) -> [BudsFrame] {
            buffer += bytes
            var frames: [BudsFrame] = []
            while let start = buffer.firstIndex(of: BudsFrame.start) {
                buffer.removeFirst(start)
                guard buffer.count >= headerSize else { return frames }
                let control = word(1), length = Int(word(5))
                let hasCRC = control & crcBit != 0
                // Without a CRC, the reserved control bits are the only hint that this is a real start.
                guard length <= maxPayload, hasCRC || control & 0xF000 == 0 else {
                    buffer.removeFirst()
                    continue
                }
                let end = headerSize + length, total = end + (hasCRC ? 2 : 0)
                guard buffer.count >= total else { return frames }
                guard !hasCRC || word(end) == BudsFrame.crc(buffer[..<end]) else {
                    buffer.removeFirst()
                    continue
                }
                frames.append(BudsFrame(
                    command: word(3), operation: buffer[7], payload: Array(buffer[headerSize..<end]),
                    isError: control & errorMask != 0))
                buffer.removeFirst(total)
            }
            buffer.removeAll()
            return frames
        }

        private func word(_ index: Int) -> UInt16 { UInt16(buffer[index]) | UInt16(buffer[index + 1]) << 8 }
    }
}

private extension UInt16 {
    var low: UInt8 { UInt8(truncatingIfNeeded: self) }
    var high: UInt8 { UInt8(truncatingIfNeeded: self >> 8) }
}
