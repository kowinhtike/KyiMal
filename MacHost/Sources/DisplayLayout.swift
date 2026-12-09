import Foundation

/// The exact arrangement of every online display, keyed by stable identity
/// rather than by the session-scoped CoreGraphics display ID. `positionX/Y`
/// only remembers where the tablet was; this remembers where the physical
/// displays sat around it too, so an Extend arrangement the user tuned in
/// System Settings survives a server restart instead of being recomputed in
/// hot-plug order.
struct DisplayArrangement: Codable, Equatable {
    /// The tablet's virtual display gets a role key: its CG UUID changes every
    /// time the server creates it.
    static let virtualIdentifier = "virtual"

    struct Placement: Codable, Equatable {
        let identifier: String
        let originX: Int
        let originY: Int
    }

    var placements: [Placement]
    /// The display at (0,0), i.e. the one carrying the menu bar and Dock.
    var mainIdentifier: String
}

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
    /// Full arrangement captured from macOS, including physical displays.
    /// Nil for older profiles and while the server is merely waiting.
    var arrangement: DisplayArrangement?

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
        positionY: Int? = nil,
        arrangement: DisplayArrangement? = nil
    ) {
        self.tabletAsMain = tabletAsMain
        self.mirrorMode = mirrorMode
        self.rememberLayout = rememberLayout
        self.positionX = positionX
        self.positionY = positionY
        self.arrangement = arrangement
    }

    private enum CodingKeys: String, CodingKey {
        case tabletAsMain, mirrorMode, rememberLayout, positionX, positionY, arrangement
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tabletAsMain = try values.decodeIfPresent(Bool.self, forKey: .tabletAsMain) ?? false
        mirrorMode = try values.decodeIfPresent(Bool.self, forKey: .mirrorMode) ?? false
        rememberLayout = try values.decodeIfPresent(Bool.self, forKey: .rememberLayout) ?? true
        positionX = try values.decodeIfPresent(Int.self, forKey: .positionX)
        positionY = try values.decodeIfPresent(Int.self, forKey: .positionY)
        arrangement = try values.decodeIfPresent(DisplayArrangement.self, forKey: .arrangement)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(tabletAsMain, forKey: .tabletAsMain)
        try values.encode(mirrorMode, forKey: .mirrorMode)
        try values.encode(rememberLayout, forKey: .rememberLayout)
        try values.encodeIfPresent(positionX, forKey: .positionX)
        try values.encodeIfPresent(positionY, forKey: .positionY)
        try values.encodeIfPresent(arrangement, forKey: .arrangement)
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
        parked.arrangement = nil
        return parked
    }
}
