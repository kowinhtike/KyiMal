import Foundation
import XCTest
@testable import SideScreen

/// Layout persistence must survive app restarts AND older saved profiles —
/// a user upgrading must not lose the tablet they last connected.
final class DisplayLayoutTests: XCTestCase {
    private func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func sampleArrangement() -> DisplayArrangement {
        DisplayArrangement(
            placements: [
                .init(identifier: DisplayArrangement.virtualIdentifier, originX: 0, originY: 0),
                .init(identifier: "monitor-uuid", originX: 1920, originY: 0),
                .init(identifier: "macbook-uuid", originX: 3840, originY: 0)
            ],
            mainIdentifier: DisplayArrangement.virtualIdentifier
        )
    }

    func testStandardLayoutIsUnchangedSafetyBehaviour() {
        let layout = DisplayLayout.standard
        XCTAssertFalse(layout.tabletAsMain)
        XCTAssertFalse(layout.mirrorMode)
        XCTAssertTrue(layout.rememberLayout)
        XCTAssertNil(layout.position)
    }

    func testOldLayoutJSONDecodesWithDefaults() throws {
        let layout: DisplayLayout = try decode(#"{"positionX":1440,"positionY":0}"#)
        XCTAssertFalse(layout.tabletAsMain)
        XCTAssertFalse(layout.mirrorMode)
        XCTAssertTrue(layout.rememberLayout)
        XCTAssertEqual(layout.position?.x, 1440)
        XCTAssertEqual(layout.position?.y, 0)
    }

    func testLayoutRoundTrip() throws {
        let layout = DisplayLayout(
            tabletAsMain: true,
            mirrorMode: true,
            rememberLayout: true,
            positionX: -1920,
            positionY: 120,
            arrangement: sampleArrangement()
        )
        let data = try JSONEncoder().encode(layout)
        let back = try JSONDecoder().decode(DisplayLayout.self, from: data)
        XCTAssertEqual(back, layout)
        XCTAssertEqual(back.arrangement?.placements.map(\.identifier), [
            DisplayArrangement.virtualIdentifier, "monitor-uuid", "macbook-uuid"
        ])
        XCTAssertEqual(back.arrangement?.mainIdentifier, DisplayArrangement.virtualIdentifier)
    }

    /// Profiles written by versions before layout intent existed only had a
    /// position. They must still load, with physical-display-main behaviour.
    func testLegacyProfileSettingsDecode() throws {
        let legacy = #"""
        {"resolution":"1920x1200","refreshRate":60,"hiDPI":false,"rotation":0,
         "flipHorizontal":false,"flipVertical":false,"bitrate":1000,"quality":"ultralow",
         "gamingBoost":false,"touchEnabled":true,"positionX":2560,"positionY":0}
        """#
        let settings: ProfileSettings = try decode(legacy)
        XCTAssertEqual(settings.resolution, "1920x1200")
        XCTAssertEqual(settings.positionX, 2560)
        XCTAssertFalse(settings.tabletAsMain)
        XCTAssertFalse(settings.mirrorMode)
        XCTAssertTrue(settings.rememberLayout)
    }

    func testProfileSettingsRoundTripKeepsLayout() throws {
        var settings = ProfileSettings(
            resolution: "2560x1600", refreshRate: 120, hiDPI: true, rotation: 90,
            flipHorizontal: false, flipVertical: false, bitrate: 1500, quality: "high",
            gamingBoost: false, touchEnabled: true, positionX: 0, positionY: 0
        )
        settings.tabletAsMain = true
        settings.mirrorMode = true
        settings.rememberLayout = false
        settings.arrangement = sampleArrangement()

        let data = try JSONEncoder().encode(settings)
        let back = try JSONDecoder().decode(ProfileSettings.self, from: data)
        XCTAssertEqual(back, settings)
    }

    func testStorePersistsLayoutPerTablet() {
        let suite = "DisplayLayoutTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = DeviceProfileStore(defaults: defaults)

        var first = ProfileSettings(
            resolution: "1920x1200", refreshRate: 60, hiDPI: false, rotation: 0,
            flipHorizontal: false, flipVertical: false, bitrate: 1000, quality: "ultralow",
            gamingBoost: false, touchEnabled: true, positionX: 0, positionY: 0
        )
        first.tabletAsMain = true
        store.save(DeviceProfile(id: "tab-a", name: "A", lastConnected: Date(timeIntervalSince1970: 100), settings: first))

        var second = first
        second.tabletAsMain = false
        second.mirrorMode = true
        second.positionX = 1920
        store.save(DeviceProfile(id: "tab-b", name: "B", lastConnected: Date(timeIntervalSince1970: 200), settings: second))

        XCTAssertTrue(store.profile(id: "tab-a")?.settings.tabletAsMain == true)
        XCTAssertFalse(store.profile(id: "tab-a")?.settings.mirrorMode == true)
        XCTAssertEqual(store.profile(id: "tab-b")?.settings.positionX, 1920)
        XCTAssertTrue(store.profile(id: "tab-b")?.settings.mirrorMode == true)
    }

    /// Layout flags must not force a display rebuild: only displayShape does.
    func testDisplayShapeIgnoresLayoutIntent() {
        var a = ProfileSettings(
            resolution: "1920x1200", refreshRate: 60, hiDPI: false, rotation: 0,
            flipHorizontal: false, flipVertical: false, bitrate: 1000, quality: "ultralow",
            gamingBoost: false, touchEnabled: true, positionX: 0, positionY: 0
        )
        var b = a
        b.tabletAsMain = true
        b.mirrorMode = true
        b.rememberLayout = false
        b.positionX = 2560
        XCTAssertEqual(a.displayShape, b.displayShape)
    }

    /// A brand-new Mac has no saved value: it must come up streaming so the
    /// tablet can cache the wake token without any Mac-side clicking. An
    /// explicitly saved false (existing users) must still win.
    func testFreshInstallAutoStartsByDefault() {
        let suiteName = "FreshInstallDefaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let fresh = DisplaySettings(defaults: defaults)
        XCTAssertTrue(fresh.autoStartStreamingOnLaunch)
        fresh.resetToDefaults()
        XCTAssertTrue(fresh.autoStartStreamingOnLaunch)

        defaults.set(false, forKey: "SideScreen_autoStartStreamingOnLaunch")
        let existing = DisplaySettings(defaults: defaults)
        XCTAssertFalse(existing.autoStartStreamingOnLaunch)

        defaults.removePersistentDomain(forName: suiteName)
    }

    /// A server waiting for its first tablet must park the virtual display
    /// without losing the user's saved intent, including Mirror/Extend.
    func testParkedLayoutDefersMainButKeepsSavedChoice() {
        let saved = DisplayLayout(
            tabletAsMain: true,
            mirrorMode: true,
            rememberLayout: true,
            positionX: 1440,
            positionY: 0,
            arrangement: sampleArrangement()
        )

        let parked = saved.parkedWhileWaitingForClient

        XCTAssertFalse(parked.tabletAsMain)
        XCTAssertFalse(parked.rememberLayout)
        XCTAssertNil(parked.positionX)
        XCTAssertNil(parked.positionY)
        XCTAssertNil(parked.arrangement)
        XCTAssertTrue(parked.mirrorMode)

        XCTAssertTrue(saved.tabletAsMain)
        XCTAssertTrue(saved.rememberLayout)
        XCTAssertNotNil(saved.arrangement)
        XCTAssertEqual(saved.position?.x, 1440)
        XCTAssertEqual(saved.position?.y, 0)
    }

    /// The parked copy is runtime-only: DisplaySettings must still report the
    /// saved tabletAsMain value after one is derived from it.
    func testParkedLayoutDoesNotMutateDisplaySettings() {
        let suiteName = "ParkedLayoutDefaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let settings = DisplaySettings(defaults: defaults)
        settings.tabletAsMain = true
        let parked = settings.currentLayout.parkedWhileWaitingForClient

        XCTAssertFalse(parked.tabletAsMain)
        XCTAssertTrue(settings.tabletAsMain)
        XCTAssertTrue(settings.currentLayout.tabletAsMain)

        defaults.removePersistentDomain(forName: suiteName)
    }

    /// The full arrangement is saved globally and per tablet. Explicit
    /// settings edits carry no arrangement and must not erase the remembered
    /// physical-display order.
    func testDisplaySettingsKeepsFullArrangement() {
        let suiteName = "ArrangementDefaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let settings = DisplaySettings(defaults: defaults)
        XCTAssertNil(settings.currentLayout.arrangement)

        let arrangement = sampleArrangement()
        settings.applyLayout(DisplayLayout(
            tabletAsMain: true,
            mirrorMode: false,
            rememberLayout: true,
            positionX: 0,
            positionY: 0,
            arrangement: arrangement
        ))

        XCTAssertEqual(settings.currentLayout.arrangement, arrangement)
        XCTAssertEqual(settings.profileSettings.arrangement, arrangement)

        // A settings-only change has no arrangement; the saved one survives.
        settings.applyLayout(DisplayLayout(
            tabletAsMain: false,
            mirrorMode: false,
            rememberLayout: true,
            positionX: 1920,
            positionY: 0
        ))
        XCTAssertEqual(settings.currentLayout.arrangement, arrangement)

        settings.resetToDefaults()
        XCTAssertNil(settings.savedArrangement)

        defaults.removePersistentDomain(forName: suiteName)
    }

    /// One picker owns both the arrangement type and the main slot. Mirror
    /// keeps the last Extend choice so switching back is not surprising.
    func testDisplayModeThreeWayMapping() {
        let suiteName = "DisplayModeDefaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let settings = DisplaySettings(defaults: defaults)
        XCTAssertEqual(settings.displayMode, .extendBeside)

        settings.displayMode = .extendMain
        XCTAssertTrue(settings.tabletAsMain)
        XCTAssertFalse(settings.mirrorMode)
        XCTAssertEqual(settings.displayMode, .extendMain)

        settings.displayMode = .mirror
        XCTAssertTrue(settings.mirrorMode)
        XCTAssertTrue(settings.tabletAsMain, "the last Extend choice survives a Mirror detour")
        XCTAssertEqual(settings.displayMode, .mirror)

        settings.displayMode = .extendBeside
        XCTAssertFalse(settings.tabletAsMain)
        XCTAssertFalse(settings.mirrorMode)
        XCTAssertEqual(settings.displayMode, .extendBeside)

        defaults.removePersistentDomain(forName: suiteName)
    }
}
