import Foundation
import XCTest
@testable import SideScreen

final class MacStatusReporterTests: XCTestCase {
    func testSnapshotEncodesAllHealthSections() throws {
        let snapshot = MacStatusReporter.Snapshot(
            schema: MacStatusReporter.schemaVersion,
            app: .init(name: "Kyi Mal", running: true, launchAtLogin: true),
            permissions: .init(screenRecording: true, accessibility: false),
            server: .init(
                running: true,
                listening: true,
                port: 54321,
                mode: "usb",
                adbInstalled: true,
                usbDeviceConnected: true,
                adbReverseConfigured: true,
                listeningAddress: "127.0.0.1"
            ),
            client: .init(connected: true, name: "Tablet", statusCapable: true, audioCapable: true),
            display: .init(
                created: true,
                width: 1920,
                height: 1200,
                rotation: 0,
                dynamicOrientation: true,
                preset: "sharpText",
                tabletAsMain: true
            ),
            pipeline: .init(captureMethod: "ScreenCaptureKit", fps: 60, bitrateMbps: 900, droppedFrames: 2),
            audio: .init(mode: "tabletOnly", capturing: true, muted: false, outputMuted: true),
            wake: .init(installed: true, port: 54_322, token: "abc123"),
            settings: .init(
                preset: "sharpText",
                resolution: "1920x1200",
                rotation: 0,
                dynamicOrientation: true,
                flipHorizontal: false,
                flipVertical: false,
                hiDPI: false,
                refreshRate: 60,
                bitrate: 1000,
                quality: "medium",
                gamingBoost: false,
                touchEnabled: true,
                tabletAsMain: true,
                mirrorMode: false,
                rememberLayout: true,
                audioMode: "tabletOnly",
                autoStart: true,
                startupMode: "usb",
                connectionMode: "usb"
            ),
            lastError: "last failure",
            updatedAt: "2026-12-09T00:00:00Z"
        )

        let data = try JSONEncoder().encode(snapshot)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["schema"] as? Int, 1)
        XCTAssertEqual((json["app"] as? [String: Any])?["name"] as? String, "Kyi Mal")
        XCTAssertEqual((json["permissions"] as? [String: Any])?["accessibility"] as? Bool, false)
        XCTAssertEqual((json["server"] as? [String: Any])?["port"] as? Int, 54321)
        XCTAssertEqual((json["client"] as? [String: Any])?["statusCapable"] as? Bool, true)
        XCTAssertEqual((json["display"] as? [String: Any])?["dynamicOrientation"] as? Bool, true)
        XCTAssertEqual((json["pipeline"] as? [String: Any])?["droppedFrames"] as? Int, 2)
        XCTAssertEqual((json["audio"] as? [String: Any])?["mode"] as? String, "tabletOnly")
        XCTAssertEqual((json["wake"] as? [String: Any])?["installed"] as? Bool, true)
        XCTAssertEqual((json["wake"] as? [String: Any])?["port"] as? Int, 54_322)
        XCTAssertEqual((json["wake"] as? [String: Any])?["token"] as? String, "abc123")
        XCTAssertEqual((json["settings"] as? [String: Any])?["preset"] as? String, "sharpText")
        XCTAssertEqual((json["settings"] as? [String: Any])?["autoStart"] as? Bool, true)
        XCTAssertEqual((json["settings"] as? [String: Any])?["startupMode"] as? String, "usb")
        XCTAssertEqual((json["settings"] as? [String: Any])?["connectionMode"] as? String, "usb")
        XCTAssertEqual(json["lastError"] as? String, "last failure")
    }
}
