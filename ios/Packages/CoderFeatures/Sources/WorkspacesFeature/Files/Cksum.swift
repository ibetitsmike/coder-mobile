import Foundation

struct Cksum: Sendable {
    private var crc: UInt32 = 0
    private var length: UInt64 = 0

    mutating func update(_ bytes: Data) {
        bytes.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = Self.updateByte(crc, byte: byte)
            }
        }
        length += UInt64(bytes.count)
    }

    func result() -> String {
        var final = crc
        var remaining = length
        while remaining > 0 {
            final = Self.updateByte(final, byte: UInt8(truncatingIfNeeded: remaining))
            remaining >>= 8
        }
        final = ~final
        return "\(final) \(length)"
    }

    private static let table: [UInt32] = (0...255).map { value in
        var crc = UInt32(value) &<< 24
        for _ in 0..<8 {
            crc = (crc & 0x8000_0000 != 0) ? (crc &<< 1) ^ 0x04C1_1DB7 : crc &<< 1
        }
        return crc
    }

    private static func updateByte(_ crc: UInt32, byte: UInt8) -> UInt32 {
        let index = Int(((crc >> 24) ^ UInt32(byte)) & 0xff)
        return (crc &<< 8) ^ table[index]
    }
}
