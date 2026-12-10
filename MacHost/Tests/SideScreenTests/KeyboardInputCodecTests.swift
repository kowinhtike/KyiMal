import Foundation
import XCTest
@testable import SideScreen

final class KeyboardInputCodecTests: XCTestCase {
    func testDecodesBurmeseTextWithDeleteCount() {
        // body = 00 01 e1 80 80 ("က", one character before the cursor)
        // hex = 0 0 0 1 e 1 8 0 8 0, each OR 0x80; length = 10.
        let packet: [UInt8] = [
            27, 0x80, 0x80, 0x80, 0x8A,
            0xB0, 0xB0, 0xB0, 0xB1, 0xE5, 0xB1, 0xB8, 0xB0, 0xB8, 0xB0,
        ]
        guard case let .text(deleteBefore, text)? = KeyboardInputCodec.decode(Data(packet)) else {
            return XCTFail("Expected a text command")
        }
        XCTAssertEqual(deleteBefore, 1)
        XCTAssertEqual(text, "က")
    }

    func testDecodesControlKey() {
        // body = 33 00 → hex 3 3 0 0 → b3 b3 b0 b0, length 4.
        let packet: [UInt8] = [28, 0x80, 0x80, 0x80, 0x84, 0xB3, 0xB3, 0xB0, 0xB0]
        guard case let .key(code, modifiers)? = KeyboardInputCodec.decode(Data(packet)) else {
            return XCTFail("Expected a key command")
        }
        XCTAssertEqual(code, 51)
        XCTAssertEqual(modifiers, 0)
    }

    func testRejectsPayloadThatOldHostsCouldMisread() {
        var packet: [UInt8] = [27, 0x80, 0x80, 0x80, 0x86, 0xB0, 0xB0, 0xB0, 0x31, 0x80, 0x80]
        XCTAssertNil(KeyboardInputCodec.decode(Data(packet)))
        packet[5] = 0x30 // one payload byte without the high bit
        XCTAssertNil(KeyboardInputCodec.decode(Data(packet)))
    }

    func testRejectsTruncatedFrame() {
        let packet: [UInt8] = [27, 0x80, 0x80, 0x80, 0x8A, 0xB0]
        XCTAssertNil(KeyboardInputCodec.decode(Data(packet)))
    }
}
