import Foundation
import AppKit
import CoreGraphics
import CGVirtualDisplayBridge

/// Display IDs are session-scoped; the CG UUID survives reboots and hot-plugs.
private func stableDisplayIdentifier(_ displayID: CGDirectDisplayID) -> String {
    if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) {
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }
    return "display-\(displayID)"
}

/// Manages virtual display creation and lifecycle using CGVirtualDisplay API
class VirtualDisplayManager {
    private var virtualDisplay: CGVirtualDisplay?
    private var displayDescriptor: CGVirtualDisplayDescriptor?
    private var displaySettings: CGVirtualDisplaySettings?
    private var screenParamsObserver: NSObjectProtocol?
    /// The arrangement the user actually wants. Kept here so topology changes
    /// re-assert intent instead of blindly forcing a physical main display.
    private var desiredLayout = DisplayLayout.standard
    private var isApplyingLayout = false
    private var layoutCheckWorkItem: DispatchWorkItem?
    /// Fired after the debounced topology check. The AppDelegate uses it to
    /// remember an arrangement the user changed in System Settings while a
    /// tablet was streaming.
    var onArrangementChanged: (() -> Void)?

    var displayID: CGDirectDisplayID? {
        return virtualDisplay?.displayID
    }

    var isActive: Bool {
        return virtualDisplay != nil
    }

    /// Create a virtual display with specified configuration
    /// - Parameters:
    ///   - width: Display width in pixels
    ///   - height: Display height in pixels
    ///   - refreshRate: Refresh rate in Hz (default: 60)
    ///   - hiDPI: Enable HiDPI mode (default: false)
    ///   - name: Display name (default: "Virtual Display")
    func createDisplay(
        width: Int,
        height: Int,
        refreshRate: Int = 60,
        hiDPI: Bool = false,
        name: String = "Virtual Display"
    ) throws {
        // Clean up existing display if any
        destroyDisplay()

        // Physical pixels = 2x logical when HiDPI, 1x otherwise
        let physW = hiDPI ? width * 2 : width
        let physH = hiDPI ? height * 2 : height

        // Create display descriptor
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.name = name
        descriptor.maxPixelsWide = UInt32(physW)
        descriptor.maxPixelsHigh = UInt32(physH)

        // HiDPI needs high PPI so macOS recognises as Retina (≥200 PPI threshold)
        // non-HiDPI stays at 110 PPI (typical tablet assumption)
        let ppi: Double = hiDPI ? 220.0 : 110.0
        descriptor.sizeInMillimeters = CGSize(
            width: Double(physW) * 25.4 / ppi,
            height: Double(physH) * 25.4 / ppi
        )

        // Set vendor/product IDs
        // Use width * 10000 + height so (3840,2400) ≠ (2400,3840) — avoids portrait/landscape collision
        descriptor.productID = UInt32((physW * 10000 + physH) & 0xFFFFFFFF)
        descriptor.vendorID = 0xEEEE
        descriptor.serialNum = 0x0001

        self.displayDescriptor = descriptor

        // Create display settings
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = hiDPI ? 1 : 0

        // HiDPI: anchor mode (physical) + logical mode
        // The anchor tells macOS "this display is high-density" → unlocks HiDPI for logical mode
        // non-HiDPI: single mode at requested resolution
        var modes: [CGVirtualDisplayMode] = []
        if hiDPI {
            modes.append(CGVirtualDisplayMode(
                width: UInt32(physW),
                height: UInt32(physH),
                refreshRate: Double(refreshRate)
            ))
        }
        modes.append(CGVirtualDisplayMode(
            width: UInt32(width),
            height: UInt32(height),
            refreshRate: Double(refreshRate)
        ))
        settings.modes = modes

        self.displaySettings = settings

        // Create virtual display
        guard let display = CGVirtualDisplay(descriptor: descriptor) else {
            throw VirtualDisplayError.creationFailed("Failed to create CGVirtualDisplay")
        }

        self.virtualDisplay = display

        // Apply settings
        let result = display.apply(settings)
        if !result {
            destroyDisplay()
            throw VirtualDisplayError.settingsApplyFailed("Failed to apply settings")
        }

        let modeDesc = hiDPI ? "\(width)x\(height) HiDPI (physical \(physW)x\(physH))" : "\(width)x\(height)"
        print("✅ Virtual display created: \(modeDesc) @ \(refreshRate)Hz (ID: \(display.displayID))")

        registerScreenParamsObserver()
    }

    /// Re-assert the user's layout after topology changes (hot-plug, wake,
    /// WindowServer re-adopting a remembered arrangement). Debounced because
    /// one CG reconfiguration fires several notifications, and skipped while
    /// we are applying a layout ourselves.
    private func registerScreenParamsObserver() {
        guard screenParamsObserver == nil else { return }
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleLayoutCheck()
        }
    }

    private func scheduleLayoutCheck() {
        layoutCheckWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isApplyingLayout else { return }
            self.enforceLayoutInvariant()
            self.onArrangementChanged?()
        }
        layoutCheckWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Every geometry change goes through one session-scoped transaction.
    /// Baking the virtual display into WindowServer's permanent prefs lets
    /// the system re-adopt it as main on later startups (issue #39).
    private func configureDisplay(_ body: (CGDisplayConfigRef) -> CGError, label: String) throws {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            throw VirtualDisplayError.configurationFailed("Failed to begin display configuration")
        }
        let result = body(config)
        guard result == .success else {
            CGCancelDisplayConfiguration(config)
            throw VirtualDisplayError.configurationFailed("\(label) failed: \(result.rawValue)")
        }
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
            throw VirtualDisplayError.configurationFailed("Failed to commit display configuration")
        }
    }

    private func removeScreenParamsObserver() {
        if let token = screenParamsObserver {
            NotificationCenter.default.removeObserver(token)
            screenParamsObserver = nil
        }
    }

    /// Clone the main display configuration
    func cloneMainDisplay() throws {
        guard let mainDisplay = CGMainDisplayID() as CGDirectDisplayID? else {
            throw VirtualDisplayError.mainDisplayNotFound
        }

        let width = Int(CGDisplayPixelsWide(mainDisplay))
        let height = Int(CGDisplayPixelsHigh(mainDisplay))

        // Get refresh rate
        var refreshRate = 60
        if let mode = CGDisplayCopyDisplayMode(mainDisplay) {
            refreshRate = Int(mode.refreshRate)
        }

        try createDisplay(
            width: width,
            height: height,
            refreshRate: refreshRate,
            name: "Virtual Display (Clone)"
        )
    }

    /// Physical display the tablet mirrors. Nil means "whichever physical
    /// display is online first". Set by AppDelegate from the user's choice.
    var mirrorTarget: CGDirectDisplayID?

    /// Mirror a physical display. With no physical display online there is
    /// nothing to mirror, so report it instead of silently doing nothing.
    func enableMirrorMode(target: CGDirectDisplayID? = nil) throws {
        guard let display = virtualDisplay else {
            throw VirtualDisplayError.displayNotCreated
        }
        // A remembered target may belong to a display that has since been
        // unplugged; fall back rather than mirroring into nothing.
        let online = onlinePhysicalDisplays()
        let requested = target ?? mirrorTarget
        guard let mirrorTarget = requested.flatMap({ online.contains($0) ? $0 : nil }) ?? online.first else {
            throw VirtualDisplayError.mirrorModeFailed("No physical display available to mirror")
        }
        try configureDisplay({
            CGConfigureDisplayMirrorOfDisplay($0, display.displayID, mirrorTarget)
        }, label: "Mirror mode")
        print("✅ Mirror mode enabled (mirroring display \(mirrorTarget))")
    }

    /// Disable mirror mode (extend mode).
    func disableMirrorMode() throws {
        guard let display = virtualDisplay else {
            throw VirtualDisplayError.displayNotCreated
        }
        try configureDisplay({
            // Setting mirror to kCGNullDirectDisplay disables mirroring.
            CGConfigureDisplayMirrorOfDisplay($0, display.displayID, CGDirectDisplayID(kCGNullDirectDisplay))
        }, label: "Extend mode")
        print("✅ Extend mode enabled (mirror disabled)")
    }

    func setMirrorMode(_ enabled: Bool) throws {
        if enabled {
            try enableMirrorMode()
        } else {
            try disableMirrorMode()
        }
    }

    func isMirrored() -> Bool {
        guard let displayID else { return false }
        return CGDisplayIsInMirrorSet(displayID) != 0
    }

    /// Get current display position (origin)
    func getDisplayPosition() -> CGPoint? {
        guard let displayID = displayID else { return nil }
        let bounds = CGDisplayBounds(displayID)
        return bounds.origin
    }

    /// Set display position in arrangement (session-scoped on purpose).
    func setDisplayPosition(x: Int32, y: Int32) throws {
        guard let display = virtualDisplay else {
            throw VirtualDisplayError.displayNotCreated
        }
        try configureDisplay({
            CGConfigureDisplayOrigin($0, display.displayID, x, y)
        }, label: "Display origin")
        print("📍 Display position set to (\(x), \(y))")
    }

    /// The arrangement macOS currently reports. Only the origins are read
    /// live: main/mirror flags are explicit user choices, so capturing a
    /// momentary state before the debounced invariant runs must not overwrite
    /// them. The AppDelegate copies this into settings when the tablet leaves.
    func currentLayout() -> DisplayLayout? {
        guard let displayID else { return nil }
        var layout = desiredLayout
        let origin = CGDisplayBounds(displayID).origin
        layout.positionX = Int(origin.x)
        layout.positionY = Int(origin.y)
        layout.arrangement = currentArrangement()
        return layout
    }

    /// Every online display's live origin, keyed by stable identity so the
    /// arrangement can be re-applied after the virtual display is recreated
    /// with a different CoreGraphics ID.
    func currentArrangement() -> DisplayArrangement? {
        guard displayID != nil else { return nil }
        var online = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &online, &count) == .success else { return nil }
        let main = CGMainDisplayID()
        let placements = online.prefix(Int(count)).map { id -> DisplayArrangement.Placement in
            let identifier = id == displayID ? DisplayArrangement.virtualIdentifier : stableDisplayIdentifier(id)
            let origin = CGDisplayBounds(id).origin
            return DisplayArrangement.Placement(
                identifier: identifier,
                originX: Int(origin.x),
                originY: Int(origin.y)
            )
        }
        let mainIdentifier = main == displayID
            ? DisplayArrangement.virtualIdentifier
            : stableDisplayIdentifier(main)
        return DisplayArrangement(placements: placements, mainIdentifier: mainIdentifier)
    }

    /// Put every remembered display back at the exact origin the user last
    /// saw. Newly attached displays are parked to the right so nothing is
    /// stacked. Returns false when the saved arrangement cannot be applied,
    /// letting the caller fall back to the simpler main-slot helpers.
    @discardableResult
    private func applyArrangement(_ arrangement: DisplayArrangement) -> Bool {
        guard displayID != nil else { return false }
        var online = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &online, &count) == .success else { return false }

        var byIdentifier: [String: CGDirectDisplayID] = [:]
        for id in online.prefix(Int(count)) {
            let key = id == displayID ? DisplayArrangement.virtualIdentifier : stableDisplayIdentifier(id)
            byIdentifier[key] = id
        }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        var placed = Set<CGDirectDisplayID>()
        var nextX: Int32 = 0

        for placement in arrangement.placements {
            guard let id = byIdentifier[placement.identifier], !placed.contains(id) else { continue }
            let x = Int32(placement.originX)
            let y = Int32(placement.originY)
            guard CGConfigureDisplayOrigin(config, id, x, y) == .success else {
                CGCancelDisplayConfiguration(config)
                return false
            }
            placed.insert(id)
            nextX = max(nextX, x + Int32(CGDisplayBounds(id).width))
        }
        // A display added after the arrangement was saved has no remembered
        // slot; line it up to the right instead of overlapping the others.
        for id in byIdentifier.values where !placed.contains(id) {
            guard CGConfigureDisplayOrigin(config, id, nextX, 0) == .success else {
                CGCancelDisplayConfiguration(config)
                return false
            }
            nextX += Int32(CGDisplayBounds(id).width)
        }
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else { return false }
        print("📐 Restored full display arrangement (\(arrangement.placements.count) displays)")
        return true
    }

    /// Publish what the user chose. Topology observers use this to re-assert
    /// intent after a hot-plug instead of forcing a physical main display.
    func setDesiredLayout(_ layout: DisplayLayout) {
        desiredLayout = layout
    }

    /// Put the tablet in the main slot and line physical displays up to its
    /// right, so a headless or broken-screen Mac boots with the menu bar on
    /// the display the user can actually see.
    private func makeVirtualMain() {
        guard let displayID else { return }
        let physical = onlinePhysicalDisplays()
        guard !physical.isEmpty else {
            try? setDisplayPosition(x: 0, y: 0)
            return
        }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        var nextX = Int32(CGDisplayBounds(displayID).width)
        for id in physical {
            let width = Int32(CGDisplayBounds(id).width)
            guard CGConfigureDisplayOrigin(config, id, nextX, 0) == .success else {
                CGCancelDisplayConfiguration(config)
                return
            }
            nextX += width
        }
        guard CGConfigureDisplayOrigin(config, displayID, 0, 0) == .success else {
            CGCancelDisplayConfiguration(config)
            return
        }
        if CGCompleteDisplayConfiguration(config, .forSession) == .success {
            print("🖥️ Tablet kept as main display")
        }
    }

    /// The original #39 safety net, now only used when the user has NOT asked
    /// for the tablet to be main: a physical display owns slot (0,0).
    private func makePhysicalMain(_ physical: [CGDirectDisplayID]) {
        guard let displayID, let physicalMain = physical.first else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        let physicalWidth = Int32(CGDisplayBounds(physicalMain).width)
        guard CGConfigureDisplayOrigin(config, physicalMain, 0, 0) == .success,
              CGConfigureDisplayOrigin(config, displayID, physicalWidth, 0) == .success else {
            CGCancelDisplayConfiguration(config)
            return
        }
        if CGCompleteDisplayConfiguration(config, .forSession) == .success {
            print("🛟 Physical display restored as main — virtual display parked beside it")
        }
    }

    /// Default placement before an arrangement was captured, and the parking
    /// spot while no tablet is streaming: beside the physical main display,
    /// never owning the main slot itself. WindowServer can re-adopt a virtual
    /// display as main from a previous session, so merely reading
    /// `CGMainDisplayID()` here is not enough — when a physical screen exists,
    /// explicitly move it back to (0,0) and park the virtual display beside it.
    private func parkBesideMain() {
        guard let displayID else { return }
        let physical = onlinePhysicalDisplays()
        guard !physical.isEmpty else {
            // True headless: there is nothing to yield the main slot to.
            try? setDisplayPosition(x: 0, y: 0)
            return
        }
        if CGMainDisplayID() == displayID || CGDisplayBounds(displayID).origin.x == 0 {
            makePhysicalMain(physical)
            return
        }
        try? setDisplayPosition(x: Int32(CGDisplayBounds(CGMainDisplayID()).maxX), y: 0)
    }

    /// Apply a saved (or just chosen) layout exactly once at startup, after a
    /// profile switch, or when the user presses Apply in Settings.
    func restoreLayout(_ layout: DisplayLayout) {
        desiredLayout = layout
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        // Mirroring changes topology, so settle it before placing origins.
        if isMirrored() != layout.mirrorMode {
            try? setMirrorMode(layout.mirrorMode)
        }

        // A full arrangement beats the generic main-slot helpers: it includes
        // the order of the physical displays the user set in System Settings.
        // Mirror mode shares origins, so its simpler placement path is kept.
        if !layout.mirrorMode, let arrangement = layout.arrangement,
           applyArrangement(arrangement) {
            return
        }

        // Being main is an explicit choice, independent of whether a precise
        // dragged position is remembered.
        if layout.tabletAsMain {
            makeVirtualMain()
            return
        }

        guard layout.rememberLayout, let position = layout.position else {
            parkBesideMain()
            return
        }
        try? setDisplayPosition(x: Int32(position.x), y: Int32(position.y))
        print("📍 Restored display position: (\(position.x), \(position.y))")
    }

    /// Online displays other than this virtual display. Filters by the vendor
    /// ID our descriptor registers (0xEEEE) so a stale SideScreen display from
    /// a previous instance is not mistaken for a physical screen.
    private func onlinePhysicalDisplays() -> [CGDirectDisplayID] {
        var online = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &online, &count) == .success else { return [] }
        return online.prefix(Int(count)).filter { id in
            id != displayID && CGDisplayVendorNumber(id) != 0xEEEE
        }
    }

    /// Re-assert only the invariants WindowServer or a hot-plug can violate.
    /// Exact user-dragged positions are deliberately NOT rewritten here, so
    /// arranging displays in System Settings still works.
    private func enforceLayoutInvariant() {
        guard let displayID else { return }
        let physical = onlinePhysicalDisplays()
        guard !physical.isEmpty else { return } // true headless: tablet is main naturally

        isApplyingLayout = true
        defer { isApplyingLayout = false }

        let virtualIsMain = CGMainDisplayID() == displayID
        if desiredLayout.tabletAsMain {
            if !virtualIsMain { makeVirtualMain() }
        } else if virtualIsMain {
            makePhysicalMain(physical)
        }

        if isMirrored() != desiredLayout.mirrorMode {
            try? setMirrorMode(desiredLayout.mirrorMode)
        }
    }

    /// Verify the virtual display is registered in the system display list
    func verifyDisplayRegistered() -> Bool {
        guard let displayID = displayID else {
            debugLog("verifyDisplayRegistered: no displayID set")
            return false
        }

        var onlineDisplays = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        let err = CGGetOnlineDisplayList(16, &onlineDisplays, &displayCount)

        guard err == .success else {
            debugLog("verifyDisplayRegistered: CGGetOnlineDisplayList failed with \(err)")
            return false
        }

        let onlineIDs = Array(onlineDisplays.prefix(Int(displayCount)))
        let found = onlineIDs.contains(displayID)
        debugLog("verifyDisplayRegistered: displayID \(displayID) \(found ? "FOUND" : "NOT FOUND") in online displays \(onlineIDs)")
        return found
    }

    /// Destroy the virtual display
    func destroyDisplay() {
        removeScreenParamsObserver()
        layoutCheckWorkItem?.cancel()
        layoutCheckWorkItem = nil
        isApplyingLayout = false
        if virtualDisplay != nil {
            virtualDisplay = nil
            displayDescriptor = nil
            displaySettings = nil
            print("🗑️  Virtual display destroyed")
        }
    }

    deinit {
        destroyDisplay()
    }
}

// MARK: - Mirror targets

/// A physical display the tablet can mirror. Identified by its CoreGraphics
/// UUID rather than its display ID, because display IDs are session-scoped and
/// change on every reboot or hot-plug.
struct MirrorTarget: Identifiable, Hashable {
    let id: String
    let displayID: CGDirectDisplayID
    let name: String
    let width: Int
    let height: Int
    let isBuiltIn: Bool

    var label: String { "\(name) — \(width)×\(height)" }

    /// Every online physical display, built-in first so the Mac's own panel
    /// (the one a "touch screen" makes sense for) is the obvious choice.
    static func all() -> [MirrorTarget] {
        var online = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &online, &count) == .success else { return [] }
        let targets = online.prefix(Int(count)).compactMap { make(for: $0) }
        return targets.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
            return lhs.width * lhs.height > rhs.width * rhs.height
        }
    }

    /// Resolve a stored UUID back to the display it belongs to right now.
    /// Returns nil when the display is gone, so callers can fall back.
    static func resolve(id: String?) -> CGDirectDisplayID? {
        guard let id, !id.isEmpty else { return nil }
        return all().first { $0.id == id }?.displayID
    }

    private static func make(for displayID: CGDirectDisplayID) -> MirrorTarget? {
        // Skip our own virtual display: it registers vendor 0xEEEE.
        guard CGDisplayVendorNumber(displayID) != 0xEEEE else { return nil }
        let targetID = stableDisplayIdentifier(displayID)
        let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
        let size = ScreenCapture.physicalSize(for: displayID)
        return MirrorTarget(
            id: targetID,
            displayID: displayID,
            name: screenName(for: displayID) ?? (isBuiltIn ? "Built-in Display" : "External Display"),
            width: size.width,
            height: size.height,
            isBuiltIn: isBuiltIn
        )
    }

    private static func screenName(for displayID: CGDirectDisplayID) -> String? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }?.localizedName
    }
}

// MARK: - Error Types
enum VirtualDisplayError: Error, LocalizedError {
    case creationFailed(String)
    case settingsApplyFailed(String)
    case displayNotCreated
    case mainDisplayNotFound
    case configurationFailed(String)
    case mirrorModeFailed(String)

    var errorDescription: String? {
        switch self {
        case .creationFailed(let msg):
            return "Virtual display creation failed: \(msg)"
        case .settingsApplyFailed(let msg):
            return "Settings apply failed: \(msg)"
        case .displayNotCreated:
            return "Virtual display has not been created"
        case .mainDisplayNotFound:
            return "Main display not found"
        case .configurationFailed(let msg):
            return "Display configuration failed: \(msg)"
        case .mirrorModeFailed(let msg):
            return "Mirror mode operation failed: \(msg)"
        }
    }
}
