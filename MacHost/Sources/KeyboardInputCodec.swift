import Foundation

/// One decoded keyboard operation from a connected tablet.
enum KeyboardInputCommand: Sendable {
    /// Replace `deleteBefore` characters before the Mac cursor with `text`.
    case text(deleteBefore: Int, text: String)
    /// Control key: virtual key code plus Kyi Mal modifier bits.
    case key(code: UInt8, modifiers: UInt8)
}

/// Decoder for client→server wire types 27/28.
///
/// Payload: type byte, four high-bit 7-bit length bytes, then high-bit ASCII
/// hex encoding the body. UTF-8 text is hex encoded so every payload byte has
/// bit 7 set — older hosts skip the frame byte-by-byte instead of mistaking a
/// Burmese UTF-8 byte for a message type.
enum KeyboardInputCodec {
    static let textMessage: UInt8 = 27
    static let keyMessage: UInt8 = 28
    private static let maxBodyLength = 16_384

    static func decode(_ packet: Data) -> KeyboardInputCommand? {
        let bytes = [UInt8](packet)
        guard bytes.count >= 5 else { return nil }
        let type = bytes[0]
        guard type == textMessage || type == keyMessage else { return nil }

        let lengthBytes = Array(bytes[1..<5])
        guard lengthBytes.allSatisfy({ $0 & 0x80 != 0 }) else { return nil }
        let length = lengthBytes.reduce(0) { ($0 << 7) | Int($1 & 0x7F) }
        guard length > 0,
              length <= maxBodyLength * 2,
              bytes.count == 5 + length else { return nil }

        let hexBytes = Array(bytes[5...])
        guard hexBytes.allSatisfy({ $0 & 0x80 != 0 }) else { return nil }
        let nibbles = hexBytes.map { $0 & 0x7F }
        guard nibbles.count % 2 == 0 else { return nil }

        var body: [UInt8] = []
        body.reserveCapacity(nibbles.count / 2)
        var i = 0
        while i < nibbles.count {
            guard let hi = hexValue(nibbles[i]), let lo = hexValue(nibbles[i + 1]) else { return nil }
            body.append(UInt8((hi << 4) | lo))
            i += 2
        }

        if type == keyMessage {
            guard body.count == 2 else { return nil }
            return .key(code: body[0], modifiers: body[1])
        }

        guard body.count >= 2 else { return nil }
        let deleteBefore = (Int(body[0]) << 8) | Int(body[1])
        let textBytes = Array(body.dropFirst(2))
        guard let text = String(bytes: textBytes, encoding: .utf8) else { return nil }
        return .text(deleteBefore: deleteBefore, text: text)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }
}
