import Cocoa
import Combine
import SwiftUI

// MARK: - Frosted GroupBox Component

struct FrostedGroupBox<Content: View, Trailing: View>: View {
    let title: String
    var icon: String?
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                trailing
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

extension FrostedGroupBox where Trailing == EmptyView {
    init(title: String, icon: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
        self.trailing = EmptyView()
    }
}

// MARK: - Visual Effect Blur

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Settings View

/// The pages of the settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case overview, display, general, guide, support, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .display: return "Display"
        case .general: return "General"
        case .guide: return "Guide"
        case .support: return "Donate"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "house"
        case .display: return "display"
        case .general: return "gearshape"
        case .guide: return "book"
        case .support: return "heart"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: DisplaySettings
    @ObservedObject var updater = AppUpdater.shared
    @State private var pane: SettingsPane = .overview
    @State private var showResetConfirmation = false
    @State private var headerHovered = false
    // Plain strings for the custom resolution fields: TextField(value:format:)
    // only commits on Return/focus-loss, so clicking Apply read stale values,
    // and .number formatting injected locale grouping separators ("1,200").
    @State private var customWidthText = ""
    @State private var customHeightText = ""
    @State private var daemonEnabled = false

    private var customWidthValue: Int? { Int(customWidthText.trimmingCharacters(in: .whitespaces)) }
    private var customHeightValue: Int? { Int(customHeightText.trimmingCharacters(in: .whitespaces)) }
    private var customResolutionValid: Bool {
        guard let w = customWidthValue, let h = customHeightValue else { return false }
        return DisplaySettings.isValidCustomResolution(width: w, height: h)
    }

    static let sidebarWidth: CGFloat = 236
    /// The width of the old single-column window, so every box lays out
    /// exactly as it always has.
    static let contentWidth: CGFloat = 480
    static let windowHeight: CGFloat = 768
    /// The size the window opens at; also its narrowest. The content column
    /// may grow to `maxContentWidth` when the window is dragged wider.
    static var windowSize: NSSize { NSSize(width: sidebarWidth + 1 + contentWidth, height: windowHeight) }
    static let maxContentWidth: CGFloat = 700
    static let minWindowHeight: CGFloat = 520
    static var minWindowSize: NSSize { NSSize(width: windowSize.width, height: minWindowHeight) }
    static var maxWindowSize: NSSize { NSSize(width: sidebarWidth + 1 + maxContentWidth, height: 1100) }

    var body: some View {
        ZStack {
            // This NSVisualEffectView spans the whole window. Left hit-testable
            // it swallows mouse-downs, so isMovableByWindowBackground never
            // fires. Let clicks fall through to the window's content view.
            VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Top band: who we are on the left, the page's name on the
                // right. (The connection is chosen on the Display page.)
                HStack(spacing: 0) {
                    sidebarHeader
                        .frame(width: Self.sidebarWidth)

                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 1)

                    HStack(spacing: 10) {
                        Image(systemName: pane.icon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.accentColor)
                            .frame(width: 26)
                        Text(pane.title)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                    .frame(minWidth: Self.contentWidth, maxWidth: .infinity)
                    // Native drag handle: the titlebar is transparent, so this
                    // band is the reliable place to grab the window.
                    .overlay(WindowDragHandle())
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(.ultraThinMaterial)

                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)

                HStack(spacing: 0) {
                    sidebar
                        .frame(width: Self.sidebarWidth)

                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 1)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            paneContent
                        }
                        .padding(20)
                    }
                    .frame(minWidth: Self.contentWidth, maxWidth: .infinity)
                    // A fresh scroll position for every page.
                    .id(pane)
                }
            }

            // Resize grip: the window can be dragged bigger, say so.
            ResizeGrip()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(5)
                .allowsHitTesting(false)
        }
        .frame(minWidth: Self.windowSize.width, maxWidth: Self.maxWindowSize.width,
               minHeight: Self.minWindowHeight, maxHeight: Self.maxWindowSize.height)
    }

    private func select(_ item: SettingsPane) {
        // No animation: a page is several frosted boxes, and animating the
        // swap re-lays them out on every frame.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { pane = item }
    }

    // MARK: - Top band and sidebar

    private var sidebarHeader: some View {
        // App identity: logo, name, version, slogan. Clicking it opens About.
        Button(action: { select(.about) }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .shadow(color: Color.black.opacity(0.25), radius: 8, y: 4)
                        .scaleEffect(headerHovered ? 1.05 : 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Kyi Mal")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .fixedSize()
                        Text("v\(AppInfo.version)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Text("Turn your tablet into a second display")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("About Kyi Mal")
        .animation(.spring(response: 0.3), value: headerHovered)
        .onHover { headerHovered = $0 }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 3) {
                ForEach(SettingsPane.allCases) { item in
                    if item == .general {
                        Rectangle()
                            .fill(Color.primary.opacity(0.06))
                            .frame(height: 1)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                    }
                    SidebarItem(pane: item, isSelected: pane == item) { select(item) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)

            Spacer(minLength: 0)

            // Footer: Start/Stop and the running capsule.
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)

                VStack(spacing: 10) {
                    if settings.isRunning {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle()
                                        .stroke(Color.green.opacity(0.3), lineWidth: 2)
                                        .scaleEffect(1.5)
                                }
                            Text("Running on port \(settings.port)")
                                .font(.system(size: 12))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            Capsule().fill(.ultraThinMaterial)
                                .overlay {
                                    Capsule().strokeBorder(Color.green.opacity(0.2), lineWidth: 1)
                                }
                        }
                        .transition(.scale.combined(with: .opacity))
                    }

                    Button(action: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            settings.toggleServer()
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: settings.isRunning ? "stop.fill" : "play.fill")
                                .font(.system(size: 12))
                            Text(settings.isRunning ? "Stop" : "Start")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(settings.isRunning ? .red : .accentColor)
                    .controlSize(.large)
                    .disabled(!settings.hasScreenRecordingPermission)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Pages

    @ViewBuilder
    private var paneContent: some View {
        switch pane {
        case .overview: overviewPane
        case .display: displayPane
        case .general: generalPane
        case .guide: GuideContent()
        case .support: SupportContent()
        case .about: AboutContent(updater: updater)
        }
    }

    @ViewBuilder
    private var overviewPane: some View {
        // Status
        FrostedGroupBox(title: "Status", icon: "checkmark.circle") {
            VStack(alignment: .leading, spacing: 12) {
                StatusRow(title: "Virtual Display",
                          status: settings.displayCreated ? "Active" : "Inactive",
                          color: settings.displayCreated ? .green : .secondary,
                          hint: "The macOS virtual display we render into. Created when you click Start; the tablet streams its pixels.")
                StatusRow(title: "Client Connected",
                          status: settings.clientConnected ? "Yes" : "No",
                          color: settings.clientConnected ? .green : .secondary,
                          hint: "Whether the Android client app currently has an active stream session.")
                StatusRow(
                    title: ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? "Screen & System Audio" : "Screen Recording",
                    status: settings.hasScreenRecordingPermission ? "Granted" : "Required",
                    color: settings.hasScreenRecordingPermission ? .green : .red,
                    hint: "macOS privacy permission required to capture the virtual display. Grant in System Settings → Privacy & Security → Screen Recording."
                )
                StatusRow(title: "Accessibility",
                          status: settings.hasAccessibilityPermission ? "Granted" : "Optional",
                          color: settings.hasAccessibilityPermission ? .green : .orange,
                          hint: "Optional permission. Required only if you want touch/tap input from the tablet to control the Mac. Streaming works without it.")
                if settings.isRunning {
                    StatusRow(title: "Capture Method",
                              status: settings.captureMethod,
                              color: settings.captureMethod.contains("fallback") ? .orange : .green,
                              hint: "Which macOS API is currently capturing the virtual display. SCStream is the modern path; CGDisplayStream fallback activates if SCStream fails (e.g. on certain virtual display configs).")
                }

                // Mode-aware contextual rows
                Divider().padding(.vertical, 4)
                if settings.connectionMode == .usb {
                    StatusRow(title: "ADB installed",
                              status: settings.adbInstalled ? "Installed" : "Missing",
                              color: settings.adbInstalled ? .green : .red,
                              hint: "USB mode tunnels the TCP stream through the cable using `adb reverse`. Requires the `adb` command on the Mac. Searched paths: Homebrew, /usr/local/bin, ~/Library/Android/sdk/platform-tools, and PATH (`which adb`).")
                    if !settings.adbInstalled {
                        Text("brew install android-platform-tools")
                            .font(.system(size: 10, design: .monospaced))
                            .padding(6)
                            .background(Color.black.opacity(0.08))
                            .cornerRadius(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    StatusRow(title: "ADB reverse",
                              status: settings.adbReverseConfigured ? "OK" : "Pending",
                              color: settings.adbReverseConfigured ? .green : .orange,
                              hint: "Whether `adb reverse tcp:\(settings.port) tcp:\(settings.port)` is currently configured. The Mac app sets this up automatically when you click Start. Goes green within ~2 seconds after the tablet is plugged in and authorized.")
                    StatusRow(title: "USB device",
                              status: settings.usbDeviceConnected ? "Detected" : "Not detected",
                              color: settings.usbDeviceConnected ? .green : .red,
                              hint: "An Android device authorized for ADB and visible to your Mac. Plug in via USB-C and tap Allow on the device's USB debugging prompt.")
                } else {
                    StatusRow(title: "WiFi",
                              status: settings.wifiConnected ? "Connected" : "Disconnected",
                              color: settings.wifiConnected ? .green : .red,
                              hint: "Whether the Mac currently has a working internet route. Wireless mode requires the Mac to be on a WiFi (or Ethernet) network — the same network the tablet is on.")
                    StatusRow(title: "Listening on",
                              status: settings.listeningAddress.map { "\($0):\(settings.port)" } ?? "—",
                              color: settings.listeningAddress != nil ? .green : .secondary,
                              hint: "The LAN address the tablet must reach. The QR code embeds this exact host:port — if it changes (e.g. you switch WiFi), re-scan the new QR on the tablet.")
                }

                if !settings.hasScreenRecordingPermission {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text(ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? "Screen & System Audio Recording Required" : "Screen Recording Required")
                                .font(.system(size: 12, weight: .medium))
                        }
                        Text(ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
                            ? "Required to capture the virtual display. Go to System Settings > Privacy & Security > Screen & System Audio Recording."
                            : "Required to capture the virtual display.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Button(action: {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                        }) {
                            HStack {
                                Image(systemName: "gear")
                                Text("Open System Settings")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(8)
                }

                if !settings.displaysHaveSeparateSpaces {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text("Tablet goes black in fullscreen apps")
                                .font(.system(size: 12, weight: .medium))
                        }
                        Text("\"Displays have separate Spaces\" is turned off, so macOS blanks every other display — including the tablet — whenever an app enters fullscreen. Turn it on in System Settings → Desktop & Dock → Mission Control, then log out and back in.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(action: {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
                        }) {
                            HStack {
                                Image(systemName: "gear")
                                Text("Open System Settings")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(8)
                }

                if !settings.hasAccessibilityPermission {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill")
                                .foregroundColor(.blue)
                            Text("Enable Touch Control")
                                .font(.system(size: 12, weight: .medium))
                        }
                        Text("Control your Mac from your tablet.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Button(action: {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }) {
                            HStack {
                                Image(systemName: "gear")
                                Text("Open Settings")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.blue.opacity(0.08))
                    .cornerRadius(8)
                }
            }
        }

        // Performance (when connected)
        if settings.clientConnected {
            FrostedGroupBox(title: "Performance", icon: "speedometer") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("FPS")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        Text(String(format: "%.1f", settings.currentFPS))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.green)
                    }
                    Spacer()
                    VStack(alignment: .leading) {
                        Text("Bitrate")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        Text(String(format: "%.1f Mbps", settings.currentBitrate))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.accentColor)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var displayPane: some View {
        // Quick setup: one tap for the display + streaming choices. The
        // detailed groups below stay available for Customize.
        FrostedGroupBox(title: "Quick setup", icon: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Pick a starting point. Change any detail below and this tablet switches to Customize automatically.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 8) {
                    ForEach(QuickPreset.allCases) { preset in
                        QuickPresetTile(
                            preset: preset,
                            isSelected: settings.activePreset == preset.rawValue
                        ) {
                            settings.applyQuickPreset(preset)
                        }
                    }
                }
            }
        }

        // Detailed controls stay out of the way until the user asks for them.
        if settings.activePreset == QuickPreset.custom.rawValue {
            FrostedGroupBox(title: "Display Configuration", icon: "display") {
            VStack(alignment: .leading, spacing: 16) {
                // The display and the connection it takes.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(settings.clientConnected ? Color.green : Color.secondary.opacity(0.3))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Kyi Mal")
                                .font(.system(size: 11, weight: .medium))
                            Text(settings.clientConnected
                                 ? "Streaming to a tablet"
                                 : (settings.isRunning ? "Waiting for a tablet" : "Not running"))
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        ConnectionModePicker(selection: settings.connectionMode) { settings.connectionMode = $0 }
                            .help("How the tablet connects: by cable, or over Wi‑Fi")
                    }
                    .frame(minHeight: 22)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(0.04))
                    )
                    Text("The display takes one connection, USB or Wi‑Fi; changing it disconnects the tablet.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        // Display Configuration
        FrostedGroupBox(title: "Resolution & Orientation", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 16) {
                // Resolution
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Resolution")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("Show all", isOn: $settings.showAllResolutions)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if settings.showAllResolutions {
                                // Custom (Apply) values aren't in any preset group —
                                // surface them so the selection is visible in the list.
                                if !DisplaySettings.allResolutions.contains(settings.resolution) {
                                    HStack(spacing: 6) {
                                        Text("Custom")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("User defined")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.03))

                                    ResolutionRow(resolution: settings.resolution, isSelected: true) {}
                                }
                                ForEach(DisplaySettings.resolutionGroups) { group in
                                    HStack(spacing: 6) {
                                        Text(group.name)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(group.ratio)
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.03))

                                    ForEach(group.resolutions, id: \.self) { res in
                                        ResolutionRow(resolution: res, isSelected: settings.resolution == res) {
                                            settings.resolution = res
                                        }
                                    }
                                }
                            } else {
                                ForEach(DisplaySettings.commonResolutions, id: \.self) { res in
                                    ResolutionRow(resolution: res, isSelected: settings.resolution == res) {
                                        settings.resolution = res
                                    }
                                }
                                // Current selection from the full list or a custom
                                // Apply — keep it visible in the compact list too.
                                if !DisplaySettings.commonResolutions.contains(settings.resolution) {
                                    ResolutionRow(resolution: settings.resolution, isSelected: true) {}
                                }
                            }
                        }
                    }
                    .frame(height: settings.showAllResolutions ? 180 : 140)
                    .background(.ultraThinMaterial)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                    )

                    if settings.showAllResolutions {
                        HStack(spacing: 8) {
                            TextField("W", text: $customWidthText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 70)
                            Text("x")
                                .foregroundColor(.secondary)
                            TextField("H", text: $customHeightText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 70)
                            Button("Apply") {
                                guard customResolutionValid,
                                      let w = customWidthValue,
                                      let h = customHeightValue else { return }
                                settings.customWidth = w
                                settings.customHeight = h
                                settings.applyCustomResolution()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!customResolutionValid)
                        }
                        .onAppear {
                            customWidthText = String(settings.customWidth)
                            customHeightText = String(settings.customHeight)
                        }
                        if !customResolutionValid {
                            Text("Supported range: 640–7680 × 480–4320")
                                .font(.system(size: 10))
                                .foregroundColor(.orange)
                        }
                    }
                }

                // HiDPI (Retina)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HiDPI (Retina)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Text("Renders at 2× resolution for sharper text. Increases bandwidth.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.7))
                    }
                    Spacer()
                    Toggle("", isOn: $settings.hiDPI)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(settings.isRunning)
                }

                // Rotation
                VStack(alignment: .leading, spacing: 8) {
                    Text("Rotation")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
                                .frame(width: 80, height: 50)
                                .scaleEffect(x: settings.flipHorizontal ? -1 : 1, y: settings.flipVertical ? -1 : 1)
                                .rotationEffect(.degrees(Double(settings.rotation)))

                            Text(settings.rotation == 90 || settings.rotation == 270 ? "Portrait" : "Landscape")
                                .font(.system(size: 8))
                                .foregroundColor(.secondary)
                        }
                        .frame(width: 100, height: 80)

                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                RotationButton(degrees: 270, label: "270", isSelected: settings.rotation == 270) {
                                    settings.rotation = 270
                                }
                                RotationButton(degrees: 0, label: "0", isSelected: settings.rotation == 0) {
                                    settings.rotation = 0
                                }
                                RotationButton(degrees: 90, label: "90", isSelected: settings.rotation == 90) {
                                    settings.rotation = 90
                                }
                            }
                            HStack(spacing: 6) {
                                Spacer()
                                RotationButton(degrees: 180, label: "180", isSelected: settings.rotation == 180) {
                                    settings.rotation = 180
                                }
                                Spacer()
                            }
                        }
                    }

                    if settings.rotation == 90 || settings.rotation == 270 {
                        Text("Display will be in portrait mode")
                            .font(.system(size: 10))
                            .foregroundColor(.accentColor)
                    }

                    // Follow the tablet's physical position. The Mac remains
                    // the owner of the display shape; the tablet only reports
                    // that it was turned (wire type 19), and the server does
                    // the same stop/start it already does for resolution changes.
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Follow tablet position")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Text("Turning the tablet restarts the stream in the new shape and reconnects automatically.")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary.opacity(0.7))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("", isOn: $settings.dynamicOrientation)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Flip Horizontally")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Text("Mirror left and right")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary.opacity(0.7))
                            }
                            Spacer()
                            Toggle("", isOn: $settings.flipHorizontal)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Flip Vertically")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Text("Mirror top and bottom")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary.opacity(0.7))
                            }
                            Spacer()
                            Toggle("", isOn: $settings.flipVertical)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }
                    }
                    .padding(.top, 4)

                    HStack {
                        Spacer()
                        Button(action: {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.displays?displayArrangement")!)
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "rectangle.connected.to.line.below")
                                Text("Arrange Displays…")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.top, 10)
                }

            }
        }

        // Display layout (remembered globally and per tablet)
        FrostedGroupBox(title: "Display Layout", icon: "rectangle.on.rectangle") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Display mode", selection: Binding(
                        get: { settings.displayMode },
                        set: { settings.displayMode = $0 }
                    )) {
                        ForEach(DisplayMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    Text(settings.displayMode.help)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if settings.displayMode == .mirror {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Mirror which display", selection: $settings.mirrorTargetID) {
                            Text("Automatic").tag("")
                            ForEach(MirrorTarget.all()) { target in
                                Text(target.label).tag(target.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        Text("Pick the panel you want the tablet to copy. Touch lands on that same panel.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 2)
                }

                Toggle(isOn: $settings.rememberLayout) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember this layout")
                            .font(.system(size: 11))
                        Text("Save size and position for each tablet and restore them on every connect.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                HStack {
                    Spacer()
                    Button("Apply Layout Now") {
                        settings.onApplyLayout?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!settings.isRunning)
                }

                HStack {
                    Spacer()
                    Button("One-Tap Headless Setup") {
                        settings.onEnableHeadless?()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }

        // Refresh Rate (own block)
        FrostedGroupBox(title: "Refresh Rate", icon: "speedometer") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Frame Rate")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(settings.refreshRate) Hz")
                        .font(.system(size: 11, weight: .medium))
                }

                HStack(spacing: 6) {
                    ForEach([30, 60, 90, 120], id: \.self) { rate in
                        BitrateButton(
                            label: "\(rate)",
                            value: rate,
                            currentValue: settings.refreshRate,
                            disabled: false
                        ) {
                            settings.refreshRate = rate
                        }
                    }
                }

                // Custom rate (issue #41): budget tablets can be
                // artifact-free below a preset but not at it —
                // let users find their panel's sweet spot.
                HStack(spacing: 8) {
                    Text("Custom")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(settings.refreshRate) },
                            set: {
                                let rate = Int($0.rounded())
                                // Same-value stores still fire didSet +
                                // UserDefaults writes — skip them.
                                if rate != settings.refreshRate {
                                    settings.refreshRate = rate
                                }
                            }
                        ),
                        in: 15...120,
                        step: 1
                    )
                }

                if settings.refreshRate >= 90 {
                    Text("Only pays off when the Mac's own display also runs this fast — the tablet's decoder budget shrinks as the rate rises, so the same frames arrive softer.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if ![30, 60].contains(settings.refreshRate) {
                    Text("Custom rate — handy when a tablet shows artifacts above a certain FPS")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
        }

        // Streaming Settings
        FrostedGroupBox(title: "Streaming Settings", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 16) {
                // Bitrate
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Bitrate")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(settings.effectiveBitrate) Mbps")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(.accentColor)
                    }

                    HStack(spacing: 6) {
                        BitrateButton(label: "100", value: 100, currentValue: settings.bitrate, disabled: settings.gamingBoost) {
                            settings.bitrate = 100
                        }
                        BitrateButton(label: "300", value: 300, currentValue: settings.bitrate, disabled: settings.gamingBoost) {
                            settings.bitrate = 300
                        }
                        BitrateButton(label: "500", value: 500, currentValue: settings.bitrate, disabled: settings.gamingBoost) {
                            settings.bitrate = 500
                        }
                        BitrateButton(label: "1000", value: 1000, currentValue: settings.bitrate, disabled: settings.gamingBoost) {
                            settings.bitrate = 1000
                        }
                        BitrateButton(label: "2000", value: 2000, currentValue: settings.bitrate, disabled: settings.gamingBoost) {
                            settings.bitrate = 2000
                        }
                    }

                    HStack(spacing: 8) {
                        Text("20")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        Slider(value: Binding(
                            get: { Double(settings.bitrate) },
                            set: { settings.bitrate = Int($0) }
                        ), in: 20...5000, step: 10)
                        .disabled(settings.gamingBoost)
                        Text("5000")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }

                    if settings.gamingBoost {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10))
                            Text("Locked at 1000 Mbps in Gaming Boost")
                                .font(.system(size: 10))
                        }
                        .foregroundColor(.orange)
                    }
                }

                // Quality
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quality Preset")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Picker("", selection: $settings.quality) {
                        Text("Ultra Low").tag("ultralow")
                        Text("Low").tag("low")
                        Text("Medium").tag("medium")
                        Text("High").tag("high")
                    }
                    .pickerStyle(.segmented)
                    .disabled(settings.gamingBoost)

                    if settings.gamingBoost {
                        Text("Quality locked to Ultra Low in Gaming Boost mode")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                    } else if settings.quality == "ultralow" {
                        Text("Fastest encoding, lowest latency")
                            .font(.system(size: 10))
                            .foregroundColor(.green)
                    }
                }
            }
        }

        // Gaming Boost
        FrostedGroupBox(title: "Gaming Boost", icon: settings.gamingBoost ? "bolt.fill" : "bolt") {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Gaming Mode")
                            .font(.system(size: 12, weight: .medium))
                        Text("Optimized for competitive gaming")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $settings.gamingBoost)
                        .labelsHidden()
                }

                if settings.gamingBoost {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.system(size: 10))
                            Text("High bitrate (1000 Mbps)")
                                .font(.system(size: 11))
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.system(size: 10))
                            Text("120 Hz refresh rate")
                                .font(.system(size: 11))
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.system(size: 10))
                            Text("Ultra-low latency encoding")
                                .font(.system(size: 11))
                        }
                    }
                    .padding(.leading, 4)
                    .foregroundColor(.secondary)
                }
            }
        }
        } else {
            // Simple view: keep the screen readable without hiding what is
            // actually running. Everything editable lives under Customize.
            FrostedGroupBox(title: "Current setup", icon: "checkmark.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    let name = QuickPreset(rawValue: settings.activePreset)?.label ?? "Customize"
                    Text("\(name) is active. Tap Customize above to change resolution, orientation, display layout, refresh rate, bitrate or quality.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 14) {
                        Text(settings.resolution.replacingOccurrences(of: "x", with: " × "))
                        Text("\(settings.refreshRate) Hz")
                        Text(settings.rotation == 90 || settings.rotation == 270 ? "Portrait" : "Landscape")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.accentColor)

                    Text("\(settings.effectiveQuality.capitalized) · \(settings.effectiveBitrate) Mbps · \(settings.displayMode.label)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    /// Connection settings live at the bottom of General: the old tab held
    /// only a port field (and, in wireless mode, the pairing section).
    @ViewBuilder
    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connection")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)

            connectionDetails
        }
    }

    @ViewBuilder
    private var connectionDetails: some View {
        // Network Settings (port — applies to both modes; listener binds on it)
        FrostedGroupBox(title: "Network Settings", icon: "network") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Server Port")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    TextField("Port", value: $settings.port, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .disabled(settings.isRunning)
                }

                if settings.isRunning {
                    Text("Stop server to change port")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                } else if settings.connectionMode == .wireless {
                    Text("Changing the port invalidates existing pairings — re-scan the QR on each tablet.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                } else if settings.port != 54321 {
                    Text("Custom port set — Android client must use the same port.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
        }

        // Wireless-mode-only: QR + Paired Devices.
        if settings.connectionMode == .wireless {
            WirelessSection(settings: settings,
                            pairedDeviceStore: (NSApp.delegate as? AppDelegate)?.pairedDeviceStore ?? PairedDeviceStore())
        }
    }

    @ViewBuilder
    private var generalPane: some View {
        // Startup / headless behaviour
        FrostedGroupBox(title: "Startup", icon: "power") {
            VStack(alignment: .leading, spacing: 12) {
                if #available(macOS 13.0, *) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Launch at Login")
                                .font(.system(size: 12, weight: .medium))
                            Text("Run Kyi Mal in the background automatically after you log in.")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { daemonEnabled },
                            set: { newValue in
                                do {
                                    if newValue {
                                        try DaemonManager.shared.enable()
                                    } else {
                                        try DaemonManager.shared.disable()
                                    }
                                } catch {
                                    print("Daemon toggle failed: \(error)")
                                }
                                daemonEnabled = DaemonManager.shared.isEnabled
                            }
                        ))
                        .labelsHidden()
                    }
                    Divider()
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-start streaming on launch")
                            .font(.system(size: 12, weight: .medium))
                        Text("Start the server automatically when the app opens, so the tablet can connect without touching the Mac.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $settings.autoStartStreamingOnLaunch)
                        .labelsHidden()
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Startup mode")
                            .font(.system(size: 12, weight: .medium))
                        Text("Which connection mode to start in when auto-starting.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $settings.startupMode) {
                        Text("USB").tag(ConnectionMode.usb)
                        Text("Wireless").tag(ConnectionMode.wireless)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!settings.autoStartStreamingOnLaunch)
                }
            }
        }
        .onAppear {
            if #available(macOS 13.0, *) {
                daemonEnabled = DaemonManager.shared.isEnabled
            }
        }

        // Touch Control
        FrostedGroupBox(title: "Touch Control", icon: "hand.tap") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Touch Input")
                            .font(.system(size: 12, weight: .medium))
                        Text("Control Mac from tablet touch")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $settings.touchEnabled)
                        .labelsHidden()
                }

                if !settings.touchEnabled {
                    Text("Touch input is disabled — tablet is display-only")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
            }
        }

        // Audio Control
        FrostedGroupBox(title: "Audio Control", icon: "speaker.wave.2") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Audio Output")
                            .font(.system(size: 12, weight: .medium))
                        Text("Where Mac system audio should be heard")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }

                Picker("", selection: $settings.audioOutputMode) {
                    ForEach(AudioOutputMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(settings.audioOutputMode.detail)
                    .font(.system(size: 10))
                    .foregroundColor(settings.audioOutputMode == .macOnly ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        FrostedGroupBox(title: "App", icon: "macwindow") {
            VStack(alignment: .leading, spacing: 12) {
                appActionRow(title: "Restart Kyi Mal",
                             detail: "Closes the app and opens it again.",
                             button: "Restart") {
                    restartApp()
                }
                Divider()
                appActionRow(title: "Quit Kyi Mal",
                             detail: "Stops streaming and closes the app (⌘Q).",
                             button: "Quit") {
                    NSApp.terminate(nil)
                }
                Divider()
                appActionRow(title: "Reset settings",
                             detail: "Puts every setting back to its default value.",
                             button: "Reset…",
                             role: .destructive) {
                    showResetConfirmation = true
                }
            }
        }
        .alert("Reset Settings", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                settings.resetToDefaults()
                if let window = NSApp.windows.first(where: { $0.title == "Kyi Mal" }) {
                    window.center()
                }
            }
        } message: {
            Text("This will reset all settings to default values.")
        }

        connectionSection
    }

    // MARK: - Shared pieces

    private func appActionRow(title: String, detail: String, button: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(button, role: role, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    /// Restart the app by launching a new instance and terminating current one
    private func restartApp() {
        // Get the app bundle path
        guard let appPath = Bundle.main.bundlePath as String? else {
            print("❌ Could not get app path")
            return
        }

        // Use Process to launch a new instance after a short delay
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5 && open \"\(appPath)\""]

        do {
            try task.run()
            // Terminate current app
            NSApp.terminate(nil)
        } catch {
            print("❌ Failed to restart: \(error)")
        }
    }
}

// MARK: - Supporting Views

/// The native segmented control with equal segments filling whatever width it
/// is given. Segments from `enabledCount` on are shown disabled.
struct WideSegmentedControl: NSViewRepresentable {
    let labels: [String]
    @Binding var selectedIndex: Int
    var enabledCount: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.selectedSegment = selectedIndex
        for segment in labels.indices {
            control.setEnabled(segment < (enabledCount ?? labels.count), forSegment: segment)
        }
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.selectedSegment != selectedIndex {
            control.selectedSegment = selectedIndex
        }
    }

    final class Coordinator: NSObject {
        var parent: WideSegmentedControl

        init(_ parent: WideSegmentedControl) {
            self.parent = parent
        }

        @objc func changed(_ sender: NSSegmentedControl) {
            parent.selectedIndex = sender.selectedSegment
        }
    }
}

/// USB | Wi‑Fi for the display. The highlight slides between the two.
struct ConnectionModePicker: View {
    let selection: ConnectionMode
    let onSelect: (ConnectionMode) -> Void
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ConnectionMode.allCases, id: \.self) { mode in
                Button(action: { if mode != selection { onSelect(mode) } }) {
                    Text(mode == .usb ? "USB" : "Wi‑Fi")
                        .font(.system(size: 10, weight: selection == mode ? .semibold : .regular))
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .background {
                            if selection == mode {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color(nsColor: .controlColor))
                                    .shadow(color: Color.black.opacity(0.18), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "highlight", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: selection)
        .fixedSize()
    }
}

/// Invisible AppKit view that turns a SwiftUI region into a native window drag
/// handle. Using performDrag keeps AppKit's normal window-moving behaviour
/// (snapping, cursor, etc.) instead of reimplementing it with a DragGesture.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragHandleView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragHandleView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

/// The classic three diagonal lines in the window's bottom-right corner.
struct ResizeGrip: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            for offset in stride(from: 3, through: w - 1, by: 4) {
                var path = Path()
                path.move(to: CGPoint(x: w, y: w - offset))
                path.addLine(to: CGPoint(x: w - offset, y: w))
                context.stroke(path, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
            }
        }
        .frame(width: 12, height: 12)
        .help("Drag to resize")
    }
}

/// One row of the settings sidebar.
struct SidebarItem: View {
    let pane: SettingsPane
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: pane.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isSelected ? .white : .accentColor)
                    .frame(width: 20)
                Text(pane.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .foregroundColor(isSelected ? .white : .primary)
            .background(isSelected ? Color.accentColor : Color.primary.opacity(hovering ? 0.06 : 0))
            .cornerRadius(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The Guide page: what Kyi Mal is for and the shortest path through it.
/// Written for the two people who actually use it — someone whose MacBook
/// display is broken or gone, and someone who wants a second screen to carry.
struct GuideContent: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What Kyi Mal is for")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("Kyi Mal gives your Mac a screen you can hold. An Android tablet becomes a real second display over USB or Wi‑Fi — extend the desktop, mirror it, or let the tablet be the Mac's only screen when the built‑in display is broken, detached or gone. Touch and Mac system sound come with it, and the tablet keyboard types into whatever field has focus on the Mac.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frostedCard()

            FrostedGroupBox(title: "First run", icon: "1.circle") {
                VStack(alignment: .leading, spacing: 12) {
                    step("1", "Allow Screen Recording",
                         "macOS asks once on the first launch. Without it the stream is a black rectangle.")
                    step("2", "Start the server",
                         "Overview → Start Server. The virtual display is created the moment a tablet connects.")
                    step("3", "Connect the tablet",
                         "USB: plug in and allow debugging. Wi‑Fi: scan the QR code from the tablet app.")
                    step("4", "Pick a layout",
                         "Display → Extend beside Mac, Extend as main, or Mirror a display.")
                }
            }

            FrostedGroupBox(title: "A Mac with no working screen", icon: "laptopcomputer") {
                VStack(alignment: .leading, spacing: 12) {
                    bullet("Turn on Start at login and Auto‑start",
                           "General. After a reboot the app and the server come back on their own — there is no screen to click.")
                    bullet("Super connect",
                           "Launches Kyi Mal on a Mac where it is not running at all, from the tablet's Mac page.")
                    bullet("Apply rescue setup",
                           "Tablet → Mac page. One tap sets auto‑start, USB mode, tablet as main, touch, tablet‑only sound and the Sharp text preset.")
                }
            }

            FrostedGroupBox(title: "Display modes", icon: "rectangle.on.rectangle") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(DisplayMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.label)
                                .font(.system(size: 12, weight: .medium))
                            Text(mode.help)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            FrostedGroupBox(title: "Typing on the Mac", icon: "keyboard") {
                VStack(alignment: .leading, spacing: 12) {
                    bullet("Floating keyboard button (tablet)",
                           "Opens the tablet's own keyboard. Burmese, emoji and autocorrect work because text is injected as Unicode.")
                    bullet("⌨ chip",
                           "A full Mac keyboard. The right choice for secure fields, the lock screen and shortcuts.")
                    bullet("Accessibility permission",
                           "Required for typing into the Mac. General shows whether it is granted.")
                }
            }

            FrostedGroupBox(title: "If something is wrong", icon: "exclamationmark.triangle") {
                VStack(alignment: .leading, spacing: 12) {
                    bullet("Black screen",
                           "Screen Recording is off, or the tablet connected before the server started.")
                    bullet("USB: no tablet found",
                           "Install adb — brew install --cask android-platform-tools — then run adb devices.")
                    bullet("Wi‑Fi will not pair",
                           "Both devices must be on the same network, and the QR code expires after a few minutes.")
                    bullet("Picture looks stretched",
                           "The stream keeps its exact aspect ratio, so black bars are normal and touch still follows the picture.")
                }
            }
        }
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func bullet(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 4))
                .foregroundColor(.secondary)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The Donate page: one quiet, opt-in place to thank the developer. Nothing
/// in the app is gated behind it — every feature is already free — and it is
/// never shown unprompted, so it stays a thank-you rather than a nag.
struct SupportContent: View {
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.pink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Support Kyi Mal")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                        Text("Free and open source — always")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }

                Divider()

                Text("Kyi Mal is written by one person and stays free for everyone. If it earned a place on your desk, a small tip pays for the coffee and the late-night releases. Nothing in the app is locked behind it — every feature is already yours.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frostedCard()

            FrostedGroupBox(title: "Donate", icon: "banknote") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("KBZPay · Aya Pay · WavePay · MMQR")
                        .font(.system(size: 12, weight: .medium))

                    HStack(spacing: 10) {
                        Button(action: openDonationPage) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                Text("Open donation page")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(action: copyLink) {
                            HStack(spacing: 6) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                Text(copied ? "Copied" : "Copy link")
                            }
                            .font(.system(size: 12))
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11))
                Text("The donation page is hosted on Netlify and may not open from some networks — including inside Myanmar — unless a VPN is on. If it will not load, copy the link and open it with your VPN.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
        }
    }

    private func openDonationPage() {
        NSWorkspace.shared.open(AppInfo.donate)
    }

    private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppInfo.donate.absoluteString, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

/// The About page: version and updates, what the app is, links, support, credits.
struct AboutContent: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: Color.black.opacity(0.25), radius: 8, y: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Kyi Mal")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                        Text("Version \(AppInfo.version)")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Check for Updates…") {
                        AppUpdater.shared.checkForUpdates(nil)
                    }
                    .controlSize(.small)
                    .disabled(!updater.canCheckForUpdates)
                    .help(updater.canCheckForUpdates
                          ? "Look for a newer version now. Kyi Mal also checks once a day."
                          : "Update checks are only available in the released build.")
                }

                Divider()

                Text("Turns an Android tablet or phone into a second display for your Mac — over USB or Wi‑Fi, with touch control. Free and open source.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frostedCard()

            FrostedGroupBox(title: "Links", icon: "link") {
                VStack(spacing: 10) {
                    linkRow("GitHub", "Source code", AppInfo.github)
                    Divider()
                    linkRow("Upstream", "Side Screen by Tran Vuong Quoc Dat", AppInfo.upstream)
                    Divider()
                    linkRow("What's New", "Release notes", AppInfo.changelog)
                    Divider()
                    linkRow("Report a Problem", "Open an issue", AppInfo.reportProblem)
                }
            }

            HStack(spacing: 4) {
                Spacer()
                Text("Developed by Ko Win Htike · Based on Side Screen by Tran Vuong Quoc Dat (MIT)")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
        }
    }

    private func linkRow(_ title: String, _ label: String, _ url: URL) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Link(destination: url) {
                HStack(spacing: 3) {
                    Text(label)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 12))
            }
        }
    }
}

extension View {
    /// The FrostedGroupBox surface without a title row.
    func frostedCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

struct StatusRow: View {
    let title: String
    let status: String
    let color: Color
    var hint: String?
    @State private var showHint = false
    @State private var hovering = false

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
            if let hint = hint {
                Button(action: { showHint.toggle() }) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundColor(hovering ? .accentColor : .secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help(hint)
                .popover(isPresented: $showHint, arrowEdge: .top) {
                    Text(hint)
                        .font(.system(size: 12))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 280, alignment: .leading)
                        .padding(12)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(color)
            }
        }
    }
}

struct QuickPresetTile: View {
    let preset: QuickPreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: preset.symbol)
                    .font(.system(size: 15, weight: .medium))
                Text(preset.label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .fixedSize(horizontal: true, vertical: false)
                Text(preset.detail)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08),
                                  lineWidth: isSelected ? 1 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(preset.detail)
    }
}

struct ResolutionRow: View {
    let resolution: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(resolution.replacingOccurrences(of: "x", with: " x "))
                    .font(.system(size: 12))
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
            .foregroundColor(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct BitrateButton: View {
    let label: String
    let value: Int
    let currentValue: Int
    let disabled: Bool
    let action: () -> Void
    @State private var isHovered = false

    var isSelected: Bool { currentValue == value }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor)
                    } else {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                            }
                    }
                }
                .foregroundColor(isSelected ? .white : (disabled ? .secondary : .primary))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }
}

struct RotationButton: View {
    let degrees: Int
    let label: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 2)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: 1)
                    .frame(width: degrees == 90 || degrees == 270 ? 16 : 24, height: degrees == 90 || degrees == 270 ? 24 : 16)

                Text("\(label)")
                    .font(.system(size: 9))
                    .foregroundColor(isSelected ? .accentColor : .secondary)
            }
            .frame(width: 50, height: 40)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.15))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 1)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                        }
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Display Settings

/// How the tablet relates to the Mac's displays. This is only about the
/// display arrangement — touch is a separate capability and works in all
/// three modes. Main-slot ownership is part of the choice instead of a
/// second, easily missed toggle below it.
enum DisplayMode: String, CaseIterable, Identifiable {
    case extendBeside
    case extendMain
    case mirror

    var id: String { rawValue }

    /// Only switching to/from Mirror changes the display topology enough to
    /// require a full server restart. Moving the main slot does not.
    var isMirror: Bool { self == .mirror }

    var label: String {
        switch self {
        case .extendBeside: return "Extend beside Mac"
        case .extendMain: return "Extend as main"
        case .mirror: return "Mirror a display"
        }
    }

    var help: String {
        switch self {
        case .extendBeside:
            return "Tablet becomes a second desktop beside the Mac. The menu bar and Dock stay on the Mac."
        case .extendMain:
            return "Tablet becomes the main desktop. The menu bar and Dock move to the tablet."
        case .mirror:
            return "Tablet shows an exact copy of the chosen display. Touch lands on that same display."
        }
    }
}

/// One tap for the display + streaming choices that matter for a tablet.
/// `custom` means the user has gone into the detailed controls; it is saved
/// per tablet like every preset so the exact tuned values come back.
enum QuickPreset: String, CaseIterable, Identifiable {
    case sharpText
    case light
    case gaming
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sharpText: return "Sharp text"
        case .light: return "Light"
        case .gaming: return "Gaming"
        case .custom: return "Customize"
        }
    }

    var detail: String {
        switch self {
        case .sharpText: return "60 Hz · Medium · 1000 Mbps"
        case .light: return "60 Hz · Ultra Low · 300 Mbps"
        case .gaming: return "120 Hz · Gaming Boost"
        case .custom: return "Tune every setting yourself"
        }
    }

    var symbol: String {
        switch self {
        case .sharpText: return "textformat.size"
        case .light: return "leaf"
        case .gaming: return "bolt.fill"
        case .custom: return "slider.horizontal.3"
        }
    }
}

/// Where the Mac's system audio should be heard. `tabletOnly` is the default:
/// it keeps the old default-on behaviour but mutes the Mac while the tablet
/// plays, so there is only one copy of the sound.
enum AudioOutputMode: String, CaseIterable, Identifiable {
    case tabletOnly
    case macOnly
    case both

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tabletOnly: return "Tablet"
        case .macOnly: return "Mac"
        case .both: return "Both"
        }
    }

    var detail: String {
        switch self {
        case .tabletOnly: return "Tablet sound only — Mac speakers are muted while it plays"
        case .macOnly: return "Mac sound only — no audio is captured or sent"
        case .both: return "Mac and tablet together"
        }
    }
}

class DisplaySettings: ObservableObject {
    private let defaults: UserDefaults
    private let keyPrefix = "SideScreen_"

    @Published var resolution: String {
        didSet { save("resolution", resolution) }
    }
    @Published var refreshRate: Int {
        didSet { save("refreshRate", refreshRate) }
    }
    @Published var hiDPI: Bool {
        didSet { save("hiDPI", hiDPI) }
    }
    @Published var bitrate: Int {
        didSet { save("bitrate", bitrate) }
    }
    @Published var quality: String {
        didSet { save("quality", quality) }
    }
    @Published var gamingBoost: Bool {
        didSet { save("gamingBoost", gamingBoost) }
    }
    /// Last Quick setup choice. Saved globally and in each tablet profile.
    @Published var activePreset: String {
        didSet { save("activePreset", activePreset) }
    }
    @Published var port: UInt16 {
        didSet { save("port", Int(port)) }
    }
    @Published var rotation: Int {
        didSet { save("rotation", rotation) }
    }
    /// Let the tablet's physical position drive the virtual display shape.
    /// The Mac still owns the shape; the tablet only reports a rotation change
    /// (wire type 19), which triggers a stop/start and an auto-reconnect.
    @Published var dynamicOrientation: Bool {
        didSet { save("dynamicOrientation", dynamicOrientation) }
    }
    @Published var flipHorizontal: Bool {
        didSet { save("flipHorizontal", flipHorizontal) }
    }
    @Published var flipVertical: Bool {
        didSet { save("flipVertical", flipVertical) }
    }
    @Published var showAllResolutions: Bool {
        didSet { save("showAllResolutions", showAllResolutions) }
    }
    @Published var customWidth: Int {
        didSet { save("customWidth", customWidth) }
    }
    @Published var customHeight: Int {
        didSet { save("customHeight", customHeight) }
    }
    @Published var touchEnabled: Bool {
        didSet { save("touchEnabled", touchEnabled) }
    }
    /// Where system audio should be heard. `macOnly` stops the audio capture
    /// stream entirely — no buffers, no encoding, no network packets — so the
    /// session stays screen-only. Default is `tabletOnly` (the old default-on
    /// behaviour) with the Mac speakers muted while the tablet plays.
    @Published var audioOutputMode: AudioOutputMode {
        didSet {
            save("audioOutputMode", audioOutputMode.rawValue)
            onAudioOutputModeChanged?(audioOutputMode)
        }
    }

    /// Kept as a convenience for the "is audio streaming at all?" question.
    var streamSystemAudio: Bool { audioOutputMode != .macOnly }
    @Published var connectionMode: ConnectionMode {
        didSet { save("connectionMode", connectionMode.rawValue) }
    }
    @Published var autoStartStreamingOnLaunch: Bool {
        didSet { save("autoStartStreamingOnLaunch", autoStartStreamingOnLaunch) }
    }
    @Published var startupMode: ConnectionMode {
        didSet { save("startupMode", startupMode.rawValue) }
    }

    // MARK: Display layout
    /// Keep the tablet in the main slot even while a physical display is online.
    @Published var tabletAsMain: Bool {
        didSet { save("tabletAsMain", tabletAsMain) }
    }
    /// Mirror a physical display instead of extending the desktop.
    @Published var mirrorMode: Bool {
        didSet { save("mirrorMode", mirrorMode) }
    }
    /// Which physical display to mirror, as a CoreGraphics display UUID.
    /// Empty means "whichever physical display is online first".
    @Published var mirrorTargetID: String {
        didSet { save("mirrorTargetID", mirrorTargetID) }
    }
    /// One choice covers both the relationship to the Mac's displays and who
    /// owns the main slot. The stored booleans stay the source of truth so
    /// old profiles and the remote settings editor keep working unchanged.
    var displayMode: DisplayMode {
        get {
            if mirrorMode { return .mirror }
            return tabletAsMain ? .extendMain : .extendBeside
        }
        set {
            switch newValue {
            case .extendBeside:
                mirrorMode = false
                tabletAsMain = false
            case .extendMain:
                mirrorMode = false
                tabletAsMain = true
            case .mirror:
                // Keep the last Extend choice intact for when the user
                // switches back; Mirror itself does not own the main slot.
                mirrorMode = true
            }
        }
    }
    /// Save the arrangement macOS reports and re-apply it on the next connect.
    @Published var rememberLayout: Bool {
        didSet { save("rememberLayout", rememberLayout) }
    }

    // Runtime state (not persisted)
    @Published var displayCreated = false
    @Published var clientConnected = false
    /// Device name of the wireless client currently streaming (nil when none).
    /// WirelessSection reads this to show a "Connected" badge on the matching row.
    @Published var currentWirelessDevice: String?
    /// One-time wireless pairing code (issue #35). Non-nil only while the
    /// server is running in wireless mode; never persisted.
    @Published var pairingCode: String?
    @Published var hasScreenRecordingPermission = false
    @Published var hasAccessibilityPermission = false
    /// Mirrors `NSScreen.screensHaveSeparateSpaces`. When the user has turned
    /// off "Displays have separate Spaces", macOS blanks every other display
    /// (including our virtual one) whenever any app goes fullscreen — the
    /// tablet shows black while the stream keeps flowing (issue #50). The
    /// setting only takes effect after logout, so this is a per-session fact.
    @Published var displaysHaveSeparateSpaces = true
    @Published var adbInstalled = false
    @Published var adbReverseConfigured = false
    @Published var usbDeviceConnected = false
    @Published var wifiConnected = false
    @Published var listeningAddress: String?
    @Published var isRunning = false
    @Published var currentFPS: Double = 0
    @Published var currentBitrate: Double = 0
    @Published var captureMethod: String = "Initializing..."

    /// True while a preset or a tablet profile is writing several fields at
    /// once, so the auto-Customize observer does not fire for our own writes.
    private var isApplyingPresetOrProfile = false
    private var presetCancellable: AnyCancellable?

    /// The six fields the Quick setup card owns. A named struct instead of a
    /// six-element tuple keeps `presetSnapshot != now` readable and keeps
    /// SwiftLint's `large_tuple` rule useful.
    private struct PresetSnapshot: Equatable {
        let resolution: String
        let refreshRate: Int
        let hiDPI: Bool
        let bitrate: Int
        let quality: String
        let gamingBoost: Bool
    }

    /// Last values the Quick setup card owns. Runtime changes (FPS, connection
    /// state) also fire objectWillChange, so compare snapshots instead.
    private var presetSnapshot: PresetSnapshot?

    private var presetValues: PresetSnapshot {
        PresetSnapshot(
            resolution: resolution,
            refreshRate: refreshRate,
            hiDPI: hiDPI,
            bitrate: bitrate,
            quality: quality,
            gamingBoost: gamingBoost
        )
    }

    var onToggleServer: (() -> Void)?
    /// Start/stop the separate audio capture stream and apply the chosen
    /// Mac-speaker policy without restarting video.
    var onAudioOutputModeChanged: ((AudioOutputMode) -> Void)?
    /// Re-apply the chosen layout to the live virtual display without
    /// restarting the stream.
    var onApplyLayout: (() -> Void)?
    /// Configure everything a display-less Mac needs in one action.
    var onEnableHeadless: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.resolution = defaults.string(forKey: keyPrefix + "resolution") ?? "1920x1200"
        self.refreshRate = defaults.object(forKey: keyPrefix + "refreshRate") as? Int ?? 60  // Default: 60 — balanced for most tablets. 120 may saturate high-res panel pipelines.
        self.hiDPI = defaults.bool(forKey: keyPrefix + "hiDPI")
        self.bitrate = defaults.object(forKey: keyPrefix + "bitrate") as? Int ?? 1000  // Default: 1000 Mbps
        // Default "medium": measured on a Retina capture, Ultra Low encodes to
        // the same ~13 ms frame age at a third of the bitrate — i.e. no latency
        // win, only a softer picture.
        self.quality = defaults.string(forKey: keyPrefix + "quality") ?? "medium"
        self.gamingBoost = defaults.bool(forKey: keyPrefix + "gamingBoost")
        self.activePreset = defaults.string(forKey: keyPrefix + "activePreset") ?? QuickPreset.sharpText.rawValue
        // Default port 54321 (was 8888 in <=0.7.1; 8888 collides with jupyter/splunk/HP printers).
        // Existing users keep their saved value.
        self.port = UInt16(defaults.object(forKey: keyPrefix + "port") as? Int ?? 54321)
        self.rotation = defaults.object(forKey: keyPrefix + "rotation") as? Int ?? 0
        // Opt-in: a tablet that rotates itself should not reshape the display
        // until the user asks for it. Saved value wins for existing users.
        self.dynamicOrientation = defaults.object(forKey: keyPrefix + "dynamicOrientation") as? Bool ?? false
        self.flipHorizontal = defaults.bool(forKey: keyPrefix + "flipHorizontal")
        self.flipVertical = defaults.bool(forKey: keyPrefix + "flipVertical")
        self.showAllResolutions = defaults.bool(forKey: keyPrefix + "showAllResolutions")
        self.customWidth = defaults.object(forKey: keyPrefix + "customWidth") as? Int ?? 1920
        self.customHeight = defaults.object(forKey: keyPrefix + "customHeight") as? Int ?? 1200
        self.touchEnabled = defaults.object(forKey: keyPrefix + "touchEnabled") as? Bool ?? true
        // Migrate the old on/off switch. On becomes tablet-only (the default
        // streaming behaviour); off becomes mac-only (screen-only session).
        if let savedMode = defaults.string(forKey: keyPrefix + "audioOutputMode"),
           let mode = AudioOutputMode(rawValue: savedMode) {
            self.audioOutputMode = mode
        } else {
            let oldStreamEnabled = defaults.object(forKey: keyPrefix + "streamSystemAudio") as? Bool ?? true
            self.audioOutputMode = oldStreamEnabled ? .tabletOnly : .macOnly
        }
        let modeRaw = defaults.string(forKey: keyPrefix + "connectionMode") ?? ConnectionMode.usb.rawValue
        self.connectionMode = ConnectionMode(rawValue: modeRaw) ?? .usb
        // A screenless Mac gets one action: launch the app. Fresh installs must
        // therefore come up streaming on their own; an explicitly saved false
        // still wins for existing users who turned it off.
        self.autoStartStreamingOnLaunch = defaults.object(forKey: keyPrefix + "autoStartStreamingOnLaunch") as? Bool ?? true
        let startupRaw = defaults.string(forKey: keyPrefix + "startupMode") ?? modeRaw
        self.startupMode = ConnectionMode(rawValue: startupRaw) ?? .usb
        self.tabletAsMain = defaults.object(forKey: keyPrefix + "tabletAsMain") as? Bool ?? false
        self.mirrorMode = defaults.object(forKey: keyPrefix + "mirrorMode") as? Bool ?? false
        self.mirrorTargetID = defaults.string(forKey: keyPrefix + "mirrorTargetID") ?? ""
        self.rememberLayout = defaults.object(forKey: keyPrefix + "rememberLayout") as? Bool ?? true

        // Older installs saved tuned values but no preset id. They get the
        // default id, which would wrongly claim "Sharp text" — detect the
        // mismatch and label them Customize instead.
        if let preset = QuickPreset(rawValue: activePreset),
           preset != .custom,
           !settingsMatch(preset) {
            activePreset = QuickPreset.custom.rawValue
        }
        presetSnapshot = presetValues
        presetCancellable = objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let now = self.presetValues
                defer { self.presetSnapshot = now }
                guard !self.isApplyingPresetOrProfile,
                      self.activePreset != QuickPreset.custom.rawValue else { return }
                if let last = self.presetSnapshot, last != now {
                    self.activePreset = QuickPreset.custom.rawValue
                }
            }

        print("Loaded settings: \(resolution) @ \(refreshRate)Hz, bitrate=\(bitrate), quality=\(quality)")
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: keyPrefix + key)
    }

    /// Full macOS arrangement (tablet + physical displays) captured while a
    /// tablet was streaming. Stored as JSON so the whole set is restored as
    /// one unit; older installs simply have no value here.
    var savedArrangement: DisplayArrangement? {
        get {
            guard let data = defaults.data(forKey: keyPrefix + "arrangement") else { return nil }
            return try? JSONDecoder().decode(DisplayArrangement.self, from: data)
        }
        set {
            guard let newValue else {
                defaults.removeObject(forKey: keyPrefix + "arrangement")
                return
            }
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: keyPrefix + "arrangement")
        }
    }

    /// The tablet-specific slice of the settings, including the layout
    /// VirtualDisplayManager last captured (same `SideScreen_` keys).
    var profileSettings: ProfileSettings {
        let hasPosition = rememberLayout && defaults.bool(forKey: keyPrefix + "hasPosition")
        return ProfileSettings(
            resolution: resolution,
            refreshRate: refreshRate,
            hiDPI: hiDPI,
            rotation: rotation,
            dynamicOrientation: dynamicOrientation,
            flipHorizontal: flipHorizontal,
            flipVertical: flipVertical,
            bitrate: bitrate,
            quality: quality,
            gamingBoost: gamingBoost,
            touchEnabled: touchEnabled,
            positionX: hasPosition ? defaults.integer(forKey: keyPrefix + "positionX") : nil,
            positionY: hasPosition ? defaults.integer(forKey: keyPrefix + "positionY") : nil,
            arrangement: rememberLayout ? savedArrangement : nil,
            tabletAsMain: tabletAsMain,
            mirrorMode: mirrorMode,
            rememberLayout: rememberLayout,
            activePreset: activePreset
        )
    }

    /// The live layout as the display manager should apply it. A layout the
    /// user asked not to remember carries no position.
    var currentLayout: DisplayLayout {
        let hasPosition = rememberLayout && defaults.bool(forKey: keyPrefix + "hasPosition")
        return DisplayLayout(
            tabletAsMain: tabletAsMain,
            mirrorMode: mirrorMode,
            rememberLayout: rememberLayout,
            positionX: hasPosition ? defaults.integer(forKey: keyPrefix + "positionX") : nil,
            positionY: hasPosition ? defaults.integer(forKey: keyPrefix + "positionY") : nil,
            arrangement: rememberLayout ? savedArrangement : nil
        )
    }

    /// Store a layout captured from macOS's live arrangement.
    func applyLayout(_ layout: DisplayLayout) {
        if tabletAsMain != layout.tabletAsMain { tabletAsMain = layout.tabletAsMain }
        if mirrorMode != layout.mirrorMode { mirrorMode = layout.mirrorMode }
        if rememberLayout != layout.rememberLayout { rememberLayout = layout.rememberLayout }
        applyPosition(from: layout)
        // A captured layout carries the whole arrangement; explicit settings
        // changes carry no arrangement and must not erase the saved one.
        if let arrangement = layout.arrangement { savedArrangement = arrangement }
    }

    private func applyPosition(from layout: DisplayLayout) {
        if let position = layout.position {
            save("positionX", position.x)
            save("positionY", position.y)
            save("hasPosition", true)
        } else {
            defaults.removeObject(forKey: keyPrefix + "hasPosition")
        }
    }

    /// Make `profile` the current settings. Only changed values are assigned,
    /// so observers fire just for what actually differs.
    func apply(_ profile: ProfileSettings) {
        isApplyingPresetOrProfile = true
        defer {
            presetSnapshot = presetValues
            isApplyingPresetOrProfile = false
        }
        if resolution != profile.resolution { resolution = profile.resolution }
        if refreshRate != profile.refreshRate { refreshRate = profile.refreshRate }
        if hiDPI != profile.hiDPI { hiDPI = profile.hiDPI }
        if rotation != profile.rotation { rotation = profile.rotation }
        if dynamicOrientation != profile.dynamicOrientation { dynamicOrientation = profile.dynamicOrientation }
        if flipHorizontal != profile.flipHorizontal { flipHorizontal = profile.flipHorizontal }
        if flipVertical != profile.flipVertical { flipVertical = profile.flipVertical }
        if bitrate != profile.bitrate { bitrate = profile.bitrate }
        if quality != profile.quality { quality = profile.quality }
        if gamingBoost != profile.gamingBoost { gamingBoost = profile.gamingBoost }
        if activePreset != profile.activePreset { activePreset = profile.activePreset }
        if touchEnabled != profile.touchEnabled { touchEnabled = profile.touchEnabled }
        if tabletAsMain != profile.tabletAsMain { tabletAsMain = profile.tabletAsMain }
        if mirrorMode != profile.mirrorMode { mirrorMode = profile.mirrorMode }
        if rememberLayout != profile.rememberLayout { rememberLayout = profile.rememberLayout }
        if let arrangement = profile.arrangement { savedArrangement = arrangement }
        if let preset = QuickPreset(rawValue: activePreset),
           preset != .custom,
           !settingsMatch(preset) {
            activePreset = QuickPreset.custom.rawValue
        }
        applyPosition(from: DisplayLayout(
            tabletAsMain: profile.tabletAsMain,
            mirrorMode: profile.mirrorMode,
            rememberLayout: profile.rememberLayout,
            positionX: profile.positionX,
            positionY: profile.positionY
        ))
    }

    /// Whether the live behaviour fields equal what `preset` promises.
    /// Resolution and orientation are intentionally excluded: presets do not
    /// own the physical shape of the tablet.
    private func settingsMatch(_ preset: QuickPreset) -> Bool {
        guard !hiDPI else { return false }
        switch preset {
        case .sharpText:
            return refreshRate == 60 && bitrate == 1000 && quality == "medium" && !gamingBoost
        case .light:
            return refreshRate == 60 && bitrate == 300 && quality == "ultralow" && !gamingBoost
        case .gaming:
            return refreshRate == 120 && bitrate == 1000 && quality == "ultralow" && gamingBoost
        case .custom:
            return true
        }
    }

    /// Apply a Quick setup choice in one batch. Resolution is deliberately
    /// left alone — it is the physical shape the user picked above; presets
    /// only change the streaming/display *behaviour* on top of it.
    func applyQuickPreset(_ preset: QuickPreset) {
        guard preset != .custom else {
            activePreset = QuickPreset.custom.rawValue
            return
        }
        isApplyingPresetOrProfile = true
        defer {
            presetSnapshot = presetValues
            isApplyingPresetOrProfile = false
        }
        hiDPI = false
        switch preset {
        case .sharpText:
            refreshRate = 60
            bitrate = 1000
            quality = "medium"
            gamingBoost = false
        case .light:
            refreshRate = 60
            bitrate = 300
            quality = "ultralow"
            gamingBoost = false
        case .gaming:
            refreshRate = 120
            bitrate = 1000
            quality = "ultralow"
            gamingBoost = true
        case .custom:
            break
        }
        activePreset = preset.rawValue
    }

    struct ResolutionGroup: Identifiable {
        let id = UUID()
        let name: String
        let ratio: String
        let resolutions: [String]
    }

    static let resolutionGroups: [ResolutionGroup] = [
        ResolutionGroup(name: "16:10", ratio: "Widescreen", resolutions: [
            "1280x800", "1440x900", "1680x1050", "1920x1200", "2304x1440", "2560x1600"
        ]),
        ResolutionGroup(name: "16:9", ratio: "HD/4K", resolutions: [
            "1280x720", "1366x768", "1600x900", "1920x1080", "2560x1440", "3840x2160"
        ]),
        ResolutionGroup(name: "4:3", ratio: "Classic", resolutions: [
            "1024x768", "1280x960", "1600x1200"
        ]),
        ResolutionGroup(name: "3:2", ratio: "Surface/Pixel", resolutions: [
            "1920x1280", "2160x1440", "2736x1824"
        ]),
        ResolutionGroup(name: "5:3", ratio: "Tablet Wide", resolutions: [
            "2000x1200", "2560x1536", "2800x1680"
        ]),
        ResolutionGroup(name: "4:3", ratio: "iPad", resolutions: [
            "2048x1536", "2224x1668", "2388x1668", "2732x2048"
        ])
    ]

    static let commonResolutions = [
        "1920x1080", "1920x1200", "2560x1440", "2560x1600"
    ]

    static var allResolutions: [String] {
        resolutionGroups.flatMap { $0.resolutions }
    }

    var effectiveBitrate: Int {
        return gamingBoost ? 1000 : bitrate
    }

    var effectiveQuality: String {
        return gamingBoost ? "ultralow" : quality
    }

    var effectiveRefreshRate: Int {
        return gamingBoost ? 120 : refreshRate
    }

    func toggleServer() {
        onToggleServer?()
    }

    func resetToDefaults() {
        let keys = ["resolution", "refreshRate", "hiDPI", "bitrate", "quality",
                    "gamingBoost", "activePreset", "port", "rotation", "dynamicOrientation", "flipHorizontal", "flipVertical", "showAllResolutions",
                    "customWidth", "customHeight", "touchEnabled", "audioOutputMode", "streamSystemAudio", "autoStartStreamingOnLaunch", "startupMode",
                    "tabletAsMain", "mirrorMode", "rememberLayout",
                    "positionX", "positionY", "hasPosition", "arrangement"]
        for key in keys {
            defaults.removeObject(forKey: keyPrefix + key)
        }

        resolution = "1920x1200"
        refreshRate = 120  // Default: highest FPS
        hiDPI = false
        bitrate = 1000  // Default: 1000 Mbps
        quality = "medium"  // Sharp text at the same measured latency as Ultra Low
        gamingBoost = false
        activePreset = QuickPreset.sharpText.rawValue
        port = 54321
        rotation = 0
        dynamicOrientation = false
        flipHorizontal = false
        flipVertical = false
        showAllResolutions = false
        customWidth = 1920
        customHeight = 1200
        touchEnabled = true
        audioOutputMode = .tabletOnly
        autoStartStreamingOnLaunch = true
        startupMode = .usb
        tabletAsMain = false
        mirrorMode = false
        mirrorTargetID = ""
        rememberLayout = true

        print("Settings reset to defaults")
    }

    var resolutionSize: (width: Int, height: Int) {
        let parts = resolution.split(separator: "x")
        let baseWidth = Int(parts[0]) ?? 1920
        let baseHeight = Int(parts[1]) ?? 1200
        if rotation == 90 || rotation == 270 {
            return (baseHeight, baseWidth)
        }
        return (baseWidth, baseHeight)
    }

    static func isValidCustomResolution(width: Int, height: Int) -> Bool {
        width >= 640 && width <= 7680 && height >= 480 && height <= 4320
    }

    func applyCustomResolution() {
        if DisplaySettings.isValidCustomResolution(width: customWidth, height: customHeight) {
            resolution = "\(customWidth)x\(customHeight)"
        }
    }
}

// MARK: - Window Controller

class SettingsWindowController: NSWindowController, NSWindowDelegate {
    convenience init(settings: DisplaySettings) {
        let window = ConstrainedWindow(
            contentRect: NSRect(origin: .zero, size: SettingsView.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        window.title = "Kyi Mal"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .windowBackgroundColor
        window.isMovableByWindowBackground = true
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(settings: settings))
        // Resizable within limits; the size is remembered between launches.
        window.contentMinSize = SettingsView.minWindowSize
        window.contentMaxSize = SettingsView.maxWindowSize
        window.setFrameAutosaveName("SideScreenSettingsWindow")
        window.isReleasedWhenClosed = false

        self.init(window: window)
        window.delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let screen = window.screen ?? NSScreen.main else { return }

        var frame = window.frame
        let visibleFrame = screen.visibleFrame
        let minVisibleWidth: CGFloat = 100
        let minVisibleHeight: CGFloat = 50

        if frame.maxX < visibleFrame.minX + minVisibleWidth {
            frame.origin.x = visibleFrame.minX - frame.width + minVisibleWidth
        } else if frame.minX > visibleFrame.maxX - minVisibleWidth {
            frame.origin.x = visibleFrame.maxX - minVisibleWidth
        }

        if frame.maxY < visibleFrame.minY + minVisibleHeight {
            frame.origin.y = visibleFrame.minY - frame.height + minVisibleHeight
        } else if frame.minY > visibleFrame.maxY - minVisibleHeight {
            frame.origin.y = visibleFrame.maxY - minVisibleHeight
        }

        if window.frame != frame {
            window.setFrame(frame, display: true)
        }
    }
}

class ConstrainedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let screen = screen ?? self.screen ?? NSScreen.main else {
            return frameRect
        }

        var constrainedRect = frameRect
        let visibleFrame = screen.visibleFrame
        let minVisibleWidth: CGFloat = 100
        let minVisibleHeight: CGFloat = 50

        if constrainedRect.maxX < visibleFrame.minX + minVisibleWidth {
            constrainedRect.origin.x = visibleFrame.minX - constrainedRect.width + minVisibleWidth
        } else if constrainedRect.minX > visibleFrame.maxX - minVisibleWidth {
            constrainedRect.origin.x = visibleFrame.maxX - minVisibleWidth
        }

        if constrainedRect.maxY < visibleFrame.minY + minVisibleHeight {
            constrainedRect.origin.y = visibleFrame.minY - constrainedRect.height + minVisibleHeight
        } else if constrainedRect.minY > visibleFrame.maxY - minVisibleHeight {
            constrainedRect.origin.y = visibleFrame.maxY - minVisibleHeight
        }

        return constrainedRect
    }
}

// MARK: - Wireless Section

struct WirelessSection: View {
    @ObservedObject var settings: DisplaySettings
    let pairedDeviceStore: PairedDeviceStore
    @State private var qrImage: NSImage?
    @State private var pairedDevices: [PairedDevice] = []
    @State private var showResetConfirm = false
    /// Used to force the relative-time labels to recompute every tick even when
    /// the underlying lastConnected timestamp hasn't changed (e.g. while a
    /// device is disconnected and we still want "5 minutes ago" to count up).
    @State private var nowTick: Date = Date()

    var body: some View {
        VStack(spacing: 12) {
            if !settings.isRunning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text("Click Start at the top to begin listening, then scan the QR.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(8)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(6)
            }
            FrostedGroupBox(title: "Pair Device", icon: "qrcode") {
                VStack(spacing: 8) {
                    if let qr = qrImage {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 180, height: 180)
                            .padding(8)
                            .background(Color.white)
                            .cornerRadius(8)
                    } else {
                        Text("Generating QR…").foregroundColor(.secondary)
                    }
                    Text("Scan this QR from Kyi Mal Android (Wireless tab)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Text(LANAddressResolver.primaryIPv4().map { "Listening: \($0):\(settings.port)" } ?? "WiFi disconnected — no LAN address")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                    if let code = settings.pairingCode {
                        HStack(spacing: 10) {
                            VStack { Divider() }
                            Text("No camera on your tablet?")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .fixedSize()
                            VStack { Divider() }
                        }
                        .padding(.top, 8)
                        Text(PairingCode.display(code))
                            .font(.system(size: 28, weight: .bold, design: .monospaced))
                            .kerning(3)
                            .textSelection(.enabled)
                        Text("Type this one-time code in the Android app instead.\nA new code is issued after each pairing.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            FrostedGroupBox(
                title: "Paired Devices (\(pairedDevices.count))",
                icon: "ipad.and.iphone",
                content: {
                if pairedDevices.isEmpty {
                    Text("No devices paired yet.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 6) {
                        ForEach(pairedDevices, id: \.name) { device in
                            let isLive = settings.currentWirelessDevice == device.name
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name).font(.system(size: 12, weight: .medium))
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(isLive ? Color.green : Color.secondary)
                                            .frame(width: 6, height: 6)
                                        Text(isLive ? "Connected" : relativeTimeString(from: device.lastConnected, to: nowTick))
                                            .font(.system(size: 10))
                                            .foregroundColor(isLive ? .green : .secondary)
                                    }
                                }
                                Spacer()
                                Button("Forget") {
                                    pairedDeviceStore.forget(name: device.name)
                                    refreshPaired()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(6)
                            .background(.ultraThinMaterial)
                            .cornerRadius(6)
                        }
                    }
                }
                Button("Reset Token (forget all)") {
                    showResetConfirm = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .foregroundColor(.red)
                .padding(.top, 6)
            },
            trailing: {
                Button(action: {
                    nowTick = Date()
                    refreshPaired()
                }) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("Refresh list and timestamps")
            })
        }
        .onAppear {
            refreshQR()
            refreshPaired()
            nowTick = Date()
        }
        // One-parameter onChange(of:perform:) works on macOS 13+. The
        // two-parameter form requires macOS 14 and would block Ventura.
        // Deprecation is a compile-time warning only on Xcode 15+ SDKs.
        .onChange(of: settings.port) { _ in refreshQR() }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { now in
            nowTick = now
            refreshPaired()
        }
        .alert("Reset Token?", isPresented: $showResetConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                _ = WirelessAuth.reset()
                pairedDeviceStore.clear()
                refreshQR()
                refreshPaired()
            }
        } message: {
            Text("This will disconnect all paired devices. They will need to scan the new QR to connect again.")
        }
    }

    private func refreshQR() {
        let token = WirelessAuth.loadOrCreate()
        let host = LANAddressResolver.primaryIPv4() ?? "0.0.0.0"
        let name = Host.current().localizedName ?? "Mac"
        let url = PairingURL.build(host: host, port: settings.port, token: token, name: name)
        qrImage = QRRenderer.render(url: url, size: 180)
    }

    private func refreshPaired() {
        pairedDevices = pairedDeviceStore.all()
    }

    private func relativeTimeString(from past: Date, to now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(past))
        if elapsed < 30 { return "just now" }
        if elapsed < 60 { return "\(Int(elapsed)) seconds ago" }
        if elapsed < 3600 {
            let m = Int(elapsed / 60)
            return "\(m) minute\(m == 1 ? "" : "s") ago"
        }
        if elapsed < 86400 {
            let h = Int(elapsed / 3600)
            return "\(h) hour\(h == 1 ? "" : "s") ago"
        }
        let d = Int(elapsed / 86400)
        return "\(d) day\(d == 1 ? "" : "s") ago"
    }
}
