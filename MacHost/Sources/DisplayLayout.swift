import Foundation

/// Everything about how the virtual display sits in macOS's display
/// arrangement. Stored twice: globally as "the layout in use right now" and
/// per tablet in `DeviceProfileStore`, so reconnecting a tablet restores its
/// own size/position/main-mode instead of whichever layout was left behind.
///
/// New fields are decoded with defaults so profiles saved by older versions
/// (which only had `positionX`/`positionY`) still load.
struct DisplayLayout: Codable, Equatable {
    /// Keep the virtual display in the main slot (0,0) even when a physical
    /// display is online. Off by default: the original #39 safety behaviour.
    var tabletAsMain: Bool
    /// Mirror a physical display instead of extending the desktop.
    var mirrorMode: Bool
    /// Whether an arrangement captured from macOS should be saved and re-applied.
    var rememberLayout: Bool
    var positionX: Int?
    var positionY: Int?

    /// Safe default for existing installations: extend, physical display main,
    /// remember whatever arrangement the user last had.
    static let standard = DisplayLayout(
        tabletAsMain: false,
        mirrorMode: false,
        rememberLayout: true,
        positionX: nil,
        positionY: nil
    )

    var position: (x: Int, y: Int)? {
        guard let x = positionX, let y = positionY else { return nil }
        return (x, y)
    }

    init(
        tabletAsMain: Bool = false,
        mirrorMode: Bool = false,
        rememberLayout: Bool = true,
        positionX: Int? = nil,
        positionY: Int? = nil
    ) {
        self.tabletAsMain = tabletAsMain
        self.mirrorMode = mirrorMode
        self.rememberLayout = rememberLayout
        self.positionX = positionX
        self.positionY = positionY
    }

    private enum CodingKeys: String, CodingKey {
        case tabletAsMain, mirrorMode, rememberLayout, positionX, positionY
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tabletAsMain = try values.decodeIfPresent(Bool.self, forKey: .tabletAsMain) ?? false
        mirrorMode = try values.decodeIfPresent(Bool.self, forKey: .mirrorMode) ?? false
        rememberLayout = try values.decodeIfPresent(Bool.self, forKey: .rememberLayout) ?? true
        positionX = try values.decodeIfPresent(Int.self, forKey: .positionX)
        positionY = try values.decodeIfPresent(Int.self, forKey: .positionY)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(tabletAsMain, forKey: .tabletAsMain)
        try values.encode(mirrorMode, forKey: .mirrorMode)
        try values.encode(rememberLayout, forKey: .rememberLayout)
        try values.encodeIfPresent(positionX, forKey: .positionX)
        try values.encodeIfPresent(positionY, forKey: .positionY)
    }

    /// Runtime-only arrangement for a server that is up but has no tablet
    /// streaming yet. The user's saved `tabletAsMain` choice is left intact;
    /// only its application is deferred until a real client connects, so an
    /// unattached virtual display never steals the main slot (menu bar, Dock
    /// and new windows) from a Mac that still has a working screen.
    ///
    /// Mirror/Extend intent is preserved — this changes display ownership,
    /// not whether the tablet is a clone or a separate desktop.
    var parkedWhileWaitingForClient: DisplayLayout {
        var parked = self
        parked.tabletAsMain = false
        parked.rememberLayout = false
        parked.positionX = nil
        parked.positionY = nil
        return parked
    }
}
