package com.sidescreen.app

import android.annotation.SuppressLint
import android.app.Dialog
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.graphics.drawable.ColorDrawable
import android.hardware.usb.UsbManager
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.TextureView
import android.view.View
import android.view.Window
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.ListView
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.constraintlayout.widget.ConstraintLayout
import androidx.constraintlayout.widget.ConstraintSet
import androidx.core.view.doOnLayout
import androidx.lifecycle.lifecycleScope
import com.google.android.material.button.MaterialButton
import com.google.android.material.slider.Slider
import com.google.android.material.switchmaterial.SwitchMaterial
import com.sidescreen.app.databinding.ActivityMainBinding
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.net.InetSocketAddress
import java.net.Socket

private fun mainDiag(msg: String) = DiagLog.log("MA", msg)

private const val MAC_APP_URL = "https://github.com/kowinhtike/KyiMal"
private const val REPORT_PROBLEM_URL = "https://github.com/kowinhtike/KyiMal/issues/new/choose"

class MainActivity : AppCompatActivity() {
    private lateinit var wirelessController: WirelessTabController
    private lateinit var appUpdater: AppUpdater
    private lateinit var reviewPrompter: ReviewPrompter
    private val pairedHostStorage by lazy { PairedHostStorage(this) }
    private val cameraPerm by lazy { CameraPermissionManager(this) }
    private lateinit var binding: ActivityMainBinding
    private lateinit var prefs: PreferencesManager
    private var videoDecoder: VideoDecoder? = null
    private var streamClient: StreamClient? = null

    /** Settings dialog's Mac page; recreated whenever the dialog opens. */
    private var macTabController: MacTabController? = null

    /** Created only when the Mac actually sends audio; stopped on disconnect. */
    private var audioPlayer: AudioPlayer? = null

    /** In-flight code-pairing attempt (issue #35); cancelled when its dialog closes. */
    private var pairingJob: Job? = null
    private var currentSurfaceHolder: SurfaceHolder? = null
    private var currentTextureSurface: Surface? = null
    private var decoderUsingTextureView = false

    // Logical desktop behind the stream, 0 when the Mac predates desktopGeometry.
    // Shown next to the stream size; never used to size the decoder.
    private var desktopWidth = 0
    private var desktopHeight = 0

    private var displayWidth = 0 // 0 = no config received yet
    private var displayHeight = 0 // 0 = no config received yet
    private var displayRotation = 0 // 0, 90, 180, 270 degrees
    private var displayFlipHorizontal = false
    private var displayFlipVertical = false

    /** True when the Mac asked this tablet to follow its sensor (displayConfig flag bit 4). */
    private var hostDynamicOrientation = false

    /** Debounces configuration changes so a turn produces one restart, not a burst. */
    private var orientationReportJob: Job? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var pingJob: kotlinx.coroutines.Job? = null

    // For dragging stats overlay
    private var isDraggingOverlay = false
    private var overlayDx = 0f
    private var overlayDy = 0f

    // Input prediction for low-latency gaming
    private val inputPredictor = InputPredictor()

    /** Tablet IME → focused Mac text field bridge. */
    private lateinit var keyboardBridge: KeyboardInputBridge

    /** Only one keyboard surface is active at a time. */
    private enum class InputMode { DEVICE, MODIFIER, VIRTUAL }

    private var inputMode: InputMode? = null

    // Checklist status handler
    private val checklistHandler = Handler(Looper.getMainLooper())
    private var checklistRunnable: Runnable? = null
    private var isConnected = false // Track connection state to prevent checklist conflicts
    private var autoConnectJob: Job? = null
    private var autoConnectInProgress = false

    /** Throttle the retry toast: a toast every 3 s would be worse than the flicker. */
    private var lastAutoFailureToastMs = 0L

    /** Let the Super connect result stay visible instead of being buried by retry toasts. */
    private var suppressAutoFailureToastUntilMs = 0L

    // Demo mode: plays a bundled clip so the app can be tried without a Mac
    private var demoPlayer: DemoPlayer? = null
    private var demoActive = false
    private var demoTouchHintShown = false

    /** True while video is on screen — a real session or the demo. Drives the streaming chrome. */
    private val isStreamingUi get() = isConnected || demoActive

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        DiagLog.init(applicationContext)
        prefs = PreferencesManager(this)

        // Allow rotation based on device sensor when not connected
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR

        // Keep screen on
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Enable edge-to-edge display (draw behind system bars and cutout)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }

        binding = ActivityMainBinding.inflate(layoutInflater)
        setContentView(binding.root)
        appUpdater = AppUpdater(this)
        reviewPrompter = ReviewPrompter(this) { !isStreamingUi }

        // Apply fullscreen mode immediately
        enableFullscreenMode()

        // Enable performance mode for gaming (after binding is initialized)
        enablePerformanceMode()

        setupSurface()
        setupUI()
        setupKeyboardInput()
        setupDraggableOverlay()
        setupSettingsButton()
        restoreOverlayPosition()
        restoreSettingsButtonPosition()
        startChecklistUpdates()
        setupModeToggle()
        setupWirelessController()
        startAutoReconnectLoop()
    }

    private fun setupModeToggle() {
        // Restore previous mode and reflect in toggle.
        val saved = prefs.connectionMode
        binding.modeToggleGroup.check(if (saved == ConnectionMode.WIRELESS) R.id.modeWireless else R.id.modeUSB)
        applyModeVisibility(saved)

        binding.modeToggleGroup.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val mode = if (checkedId == R.id.modeWireless) ConnectionMode.WIRELESS else ConnectionMode.USB
            prefs.connectionMode = mode
            applyModeVisibility(mode)
            if (mode == ConnectionMode.WIRELESS) {
                wirelessController.show()
            }
        }
    }

    /**
     * USB already retries every 3 s while auto-reconnect is on, so the manual
     * Connect button would be a redundant no-op. Wi-Fi has its own Reconnect
     * button in the wireless panel. Keep manual Connect only for the case
     * where the user deliberately turned auto-reconnect off.
     */
    private fun updateUsbConnectVisibility() {
        binding.connectButton.visibility = if (prefs.autoReconnect) View.GONE else View.VISIBLE
    }

    private fun applyModeVisibility(mode: ConnectionMode) {
        binding.usbModeContent.visibility = if (mode == ConnectionMode.USB) View.VISIBLE else View.GONE
        binding.wirelessModeContent.visibility = if (mode == ConnectionMode.WIRELESS) View.VISIBLE else View.GONE
        updateUsbConnectVisibility()
        // USB checklist polls 127.0.0.1:port every 2s via adb-reverse to verify Mac
        // server reachability. While in Wireless mode that probe creates loopback
        // connections that fight the wireless session for the Mac's single client
        // slot — kicking the wireless client off seconds after it auths. Pause
        // checklist updates whenever Wireless is the active tab.
        if (mode == ConnectionMode.WIRELESS) {
            stopChecklistUpdates()
        } else {
            startChecklistUpdates()
        }
    }

    private fun setupWirelessController() {
        wirelessController =
            WirelessTabController(
                activity = this,
                views =
                    WirelessTabController.Views(
                        connecting = binding.wirelessConnecting,
                        firstTime = binding.wirelessFirstTime,
                        connected = binding.wirelessConnected,
                        pairedIdle = binding.wirelessPairedIdle,
                        repair = binding.wirelessTokenMismatch,
                        permDenied = binding.wirelessPermDenied,
                        scanButton = binding.wirelessScanButton,
                        rescanButton = binding.wirelessRescanButton,
                        enterCodeButton = binding.wirelessEnterCodeButton,
                        repairEnterCodeButton = binding.wirelessRepairEnterCodeButton,
                        permDeniedEnterCodeButton = binding.wirelessPermDeniedEnterCodeButton,
                        disconnectButton = binding.wirelessDisconnectButton,
                        forgetButton = binding.wirelessForgetButton,
                        reconnectButton = binding.wirelessReconnectButton,
                        idleForgetButton = binding.wirelessIdleForgetButton,
                        openSettingsButton = binding.wirelessOpenSettingsButton,
                        connectedMacName = binding.connectedMacName,
                        connectedMacIp = binding.connectedMacIp,
                        connectingLabel = binding.connectingLabel,
                        connectingSubtitle = binding.connectingSubtitle,
                        idleMacName = binding.idleMacName,
                        idleMacIp = binding.idleMacIp,
                        repairTitle = binding.repairTitle,
                        repairMessage = binding.repairMessage,
                    ),
                storage = pairedHostStorage,
                cameraPerm = cameraPerm,
                onConnectRequested = { host, port, token, deviceName, macName ->
                    connectWireless(host, port, token, deviceName, macName)
                },
                onCodePairRequested = { showCodePairingDialog() },
            )
        wirelessController.bind()
        binding.wirelessDisconnectButton.setOnClickListener { disconnect() }
        if (prefs.connectionMode == ConnectionMode.WIRELESS) {
            wirelessController.show()
        }
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: android.content.Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == WirelessTabController.REQ_SCAN && resultCode == RESULT_OK) {
            val url = data?.getStringExtra(QRScannerActivity.EXTRA_URL) ?: return
            wirelessController.onScanResult(url)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == WirelessTabController.REQ_CAMERA) {
            val granted = grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED
            wirelessController.onCameraPermissionResult(granted)
        }
    }

    /**
     * Enable performance mode for streaming
     * NOTE: setSustainedPerformanceMode is DISABLED - it causes thermal throttling
     * which makes the entire device laggy. Normal power management is more efficient.
     */
    private fun enablePerformanceMode() {
        try {
            // REMOVED: setSustainedPerformanceMode(true)
            // Sustained performance mode forces max CPU/GPU clocks which causes
            // thermal throttling on extended use, making the device laggy.
            // Let the SoC manage power efficiently instead.

            // Use PARTIAL_WAKE_LOCK with timeout to prevent battery drain
            // Screen is already kept on via FLAG_KEEP_SCREEN_ON
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock =
                powerManager.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "SideScreen::PerformanceMode",
                )
            // 30 minute timeout instead of infinite acquire
            wakeLock?.acquire(30 * 60 * 1000L)

            log("🎮 Performance mode ENABLED (balanced)")
        } catch (e: Exception) {
            log("⚠️ Performance mode failed: ${e.message}")
        }
    }

    /**
     * Enable fullscreen immersive mode
     * Uses modern WindowInsets API on Android R+ for better system compatibility
     * Also handles display cutout (notch) to use full screen area
     */
    private fun enableFullscreenMode() {
        // Ensure we draw behind the cutout
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.let { controller ->
                controller.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
                controller.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            )
        }
    }

    /**
     * Disable fullscreen mode (when disconnected)
     */
    private fun disableFullscreenMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.show(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_VISIBLE
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun setupSurface() {
        binding.surfaceView.holder.addCallback(
            object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    mainDiag("surfaceCreated")
                    log("Surface created")
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder,
                    format: Int,
                    width: Int,
                    height: Int,
                ) {
                    mainDiag("surfaceChanged: ${width}x$height")
                    log("Surface changed: ${width}x$height")
                    currentSurfaceHolder = holder
                    initializeDecoderForCurrentSurface()
                }

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    mainDiag("surfaceDestroyed")
                    log("Surface destroyed")
                    if (!decoderUsingTextureView) {
                        videoDecoder?.release()
                        videoDecoder = null
                    }
                    currentSurfaceHolder = null
                }
            },
        )

        binding.textureView.surfaceTextureListener =
            object : TextureView.SurfaceTextureListener {
                override fun onSurfaceTextureAvailable(
                    surface: SurfaceTexture,
                    width: Int,
                    height: Int,
                ) {
                    mainDiag("textureAvailable: ${width}x$height")
                    currentTextureSurface = Surface(surface)
                    initializeDecoderForCurrentSurface()
                }

                override fun onSurfaceTextureSizeChanged(
                    surface: SurfaceTexture,
                    width: Int,
                    height: Int,
                ) {
                    mainDiag("textureSizeChanged: ${width}x$height")
                    applyTextureTransform()
                }

                override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
                    mainDiag("textureDestroyed")
                    if (decoderUsingTextureView) {
                        videoDecoder?.release()
                        videoDecoder = null
                    }
                    currentTextureSurface?.release()
                    currentTextureSurface = null
                    return true
                }

                override fun onSurfaceTextureUpdated(surface: SurfaceTexture) = Unit
            }

        if (binding.textureView.isAvailable && currentTextureSurface == null) {
            binding.textureView.surfaceTexture?.let { currentTextureSurface = Surface(it) }
        }

        binding.surfaceView.setOnTouchListener { view, event ->
            if (demoActive) showDemoTouchHint(event) else handleTouch(view, event)
            true
        }
        binding.textureView.setOnTouchListener { view, event ->
            if (demoActive) showDemoTouchHint(event) else handleTouch(view, event)
            true
        }
    }

    private fun setupUI() {
        binding.connectButton.setOnClickListener {
            var host =
                binding.hostInput.text
                    .toString()
                    .ifEmpty { "127.0.0.1" }
            val port =
                binding.portInput.text
                    .toString()
                    .toIntOrNull() ?: 54321

            // Convert localhost to 127.0.0.1 for better Android compatibility
            if (host.equals("localhost", ignoreCase = true)) {
                host = "127.0.0.1"
            }

            // Validate input
            if (host.isBlank()) {
                showError("Please enter a host address")
                return@setOnClickListener
            }

            updateStatus("Connecting...")
            connect(host, port)
        }

        binding.disconnectButton.setOnClickListener {
            disconnect()
        }

        // Headless rescue must work even when the local panel is the only UI
        // available (Mac server stopped, so no floating gear and no Mac page).
        binding.localSuperConnectButton.setOnClickListener {
            superConnect(null)
        }

        // Advanced settings toggle
        var advancedVisible = false
        binding.showAdvanced.setOnClickListener {
            advancedVisible = !advancedVisible
            binding.advancedSettings.visibility = if (advancedVisible) View.VISIBLE else View.GONE
            binding.showAdvanced.text = if (advancedVisible) "Hide Advanced Settings" else "Advanced Settings"
        }

        binding.demoButton.setOnClickListener { startDemo() }
        binding.watchVideoButton.setOnClickListener { showHowItWorksVideo() }
        binding.getMacAppLink.setOnClickListener {
            try {
                startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(MAC_APP_URL)))
            } catch (_: Exception) {
                showError("Open $MAC_APP_URL in a browser to download the Mac app.")
            }
        }
        binding.reportProblemLink.setOnClickListener {
            try {
                startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(REPORT_PROBLEM_URL)))
            } catch (_: Exception) {
                showError("Open $REPORT_PROBLEM_URL in a browser to report a problem.")
            }
        }

        // Initial status
        updateStatus("Ready to connect")
    }

    // ==================== Demo Mode ====================

    private fun startDemo() {
        if (demoActive || isConnected) return
        val player =
            try {
                DemoPlayer(applicationContext) { videoDecoder }
            } catch (e: Exception) {
                mainDiag("Demo load failed: ${e.message}")
                showError("Could not start the demo: ${e.message}")
                return
            }
        mainDiag("Demo started")
        demoActive = true
        demoTouchHintShown = false
        // Cancel any in-flight connection attempt (USB connect or wireless
        // auto-reconnect) so its callbacks can't feed real frames into the demo
        // decoder or flip the UI to "connected" mid-demo.
        streamClient?.disconnect()
        streamClient = null
        stopAudioPlayback()
        videoDecoder?.release()
        videoDecoder = null

        displayWidth = DemoPlayer.WIDTH
        displayHeight = DemoPlayer.HEIGHT
        desktopWidth = 0
        desktopHeight = 0
        displayRotation = 0
        displayFlipHorizontal = false
        displayFlipVertical = false

        binding.settingsPanel.visibility = View.GONE
        applySettingsButtonVisibility()
        restoreSettingsButtonPosition()
        enableFullscreenMode()
        applyRotation(0, false, false)
        // The clip is a real 16:10 extended display: letterbox it instead of stretching
        // UI text on phones (a real session sizes the Mac display to the tablet).
        setVideoAspect(DemoPlayer.WIDTH, DemoPlayer.HEIGHT)
        updateResolutionOverlay()
        binding.resolutionText.append(" (demo)")
        binding.latencyText.text = "—"
        updateOverlayVisibility(prefs.showStatsOverlay)
        initializeDecoderForCurrentSurface()

        player.onStats = { fps, mbps ->
            runOnUiThread {
                binding.fpsText.text = String.format("%.1f", fps)
                binding.bitrateText.text = String.format("%.1f Mbps", mbps)
            }
        }
        demoPlayer = player
        player.start()
        android.widget.Toast
            .makeText(this, "Demo mode — open Settings (⚙) or press Back to exit", android.widget.Toast.LENGTH_LONG)
            .show()
    }

    private fun stopDemo() {
        if (!demoActive) return
        mainDiag("Demo stopped")
        demoPlayer?.stop()
        demoPlayer = null
        demoActive = false
        videoDecoder?.release()
        videoDecoder = null
        displayWidth = 0
        displayHeight = 0

        binding.settingsButton.visibility = View.GONE
        binding.statusBar.visibility = View.GONE
        binding.settingsPanel.visibility = View.VISIBLE
        clearVideoAspect()
        // Recreate the surface so the last demo frame doesn't linger behind the panel
        binding.surfaceView.visibility = View.GONE
        binding.surfaceView.post { binding.surfaceView.visibility = View.VISIBLE }
        disableFullscreenMode()
        resetOrientationToSensor()
    }

    /**
     * Keep the video surface at the stream's exact width:height ratio. Some
     * vendor decoders (HyperOS among them) ignore MediaCodec's SCALE_TO_FIT
     * and stretch the picture to whatever size the SurfaceView happens to be,
     * which makes icons taller than they are wide. Letterboxing the view
     * itself keeps the frame square-pixel correct; the leftover ConstraintLayout
     * space is the black window background. Both views are set because the
     * TextureView replaces the SurfaceView while a flip is active.
     */
    private fun setVideoAspect(
        width: Int,
        height: Int,
    ) {
        if (width <= 0 || height <= 0) return
        val ratio = "$width:$height"
        for (view in listOf(binding.surfaceView, binding.textureView)) {
            val params = view.layoutParams as? ConstraintLayout.LayoutParams ?: continue
            if (params.dimensionRatio == ratio) continue
            params.dimensionRatio = ratio
            view.layoutParams = params
        }
        mainDiag("Video aspect set to $ratio")
    }

    private fun clearVideoAspect() {
        for (view in listOf(binding.surfaceView, binding.textureView)) {
            val params = view.layoutParams as? ConstraintLayout.LayoutParams ?: continue
            if (params.dimensionRatio == null) continue
            params.dimensionRatio = null
            view.layoutParams = params
        }
    }

    /** Plays the bundled recording of a real Mac + phone session, looping, full screen. */
    private fun showHowItWorksVideo() {
        val dialog = Dialog(this, android.R.style.Theme_Black_NoTitleBar_Fullscreen)
        dialog.setContentView(R.layout.dialog_how_it_works)
        val video = dialog.findViewById<android.widget.VideoView>(R.id.howItWorksVideo)
        video.setVideoURI(android.net.Uri.parse("android.resource://$packageName/${R.raw.how_it_works}"))
        video.setOnPreparedListener { player ->
            player.isLooping = true
            video.start()
        }
        dialog.findViewById<View>(R.id.closeVideoButton).setOnClickListener { dialog.dismiss() }
        dialog.setOnDismissListener { video.stopPlayback() }
        dialog.show()
    }

    /** Touch has nothing to control in demo mode — say what it would do instead. */
    private fun showDemoTouchHint(event: MotionEvent) {
        if (event.actionMasked != MotionEvent.ACTION_UP || demoTouchHintShown) return
        demoTouchHintShown = true
        android.widget.Toast
            .makeText(
                this,
                "Demo mode — when connected, touching here clicks, drags and scrolls on your Mac.",
                android.widget.Toast.LENGTH_LONG,
            ).show()
    }

    /**
     * All-in-one auto reconnect: connect as soon as the app opens, then keep
     * checking every 3 seconds and reconnect whenever the link drops —
     * USB cable replugged or Wi-Fi temporarily unavailable.
     */
    private fun startAutoReconnectLoop() {
        autoConnectJob?.cancel()
        autoConnectJob =
            lifecycleScope.launch {
                var firstAttempt = true
                while (isActive && prefs.autoReconnect) {
                    if (!firstAttempt) delay(3000)
                    val showConnecting = firstAttempt
                    firstAttempt = false

                    if (!prefs.autoReconnect || isStreamingUi || isFinishing || isDestroyed) {
                        continue
                    }

                    // Suppress per-attempt error dialogs while auto mode is on.
                    autoConnectInProgress = true
                    when (prefs.connectionMode) {
                        ConnectionMode.WIRELESS -> {
                            val entry = pairedHostStorage.load()
                            if (entry != null) {
                                if (showConnecting) wirelessController.showAutoConnecting(entry)
                                connectWireless(
                                    entry.host,
                                    entry.port,
                                    entry.token,
                                    WirelessTabController.defaultDeviceName(this@MainActivity),
                                    entry.macName,
                                )
                            }
                        }
                        ConnectionMode.USB -> {
                            val port =
                                binding.portInput.text
                                    .toString()
                                    .toIntOrNull() ?: 54321
                            if (showConnecting) updateStatus("Connecting...")
                            connect("127.0.0.1", port)
                        }
                    }
                }
                autoConnectInProgress = false
            }
    }

    private fun showError(message: String) {
        if (autoConnectInProgress) {
            mainDiag("auto-connect retry — suppressed: $message")
            return
        }
        runOnUiThread {
            // connect() fails on a background thread, often seconds after the user rotated
            // the tablet or left the app. By then this Activity is destroyed and Dialog.show()
            // throws BadTokenException (top crash on 1.0.2). The status line already says
            // "Connection failed", so just drop the dialog.
            if (isFinishing || isDestroyed) {
                mainDiag("showError skipped — activity gone: $message")
                return@runOnUiThread
            }
            try {
                android.app.AlertDialog
                    .Builder(this)
                    .setTitle("Connection Error")
                    .setMessage(message)
                    .setPositiveButton("OK", null)
                    .show()
            } catch (e: android.view.WindowManager.BadTokenException) {
                mainDiag("showError failed — no window token: ${e.message}")
            }
        }
    }

    /**
     * Auto-reconnect keeps polling every 3 s while the Mac server is down.
     * A failed attempt must not rebuild the disconnected UI — just tell the
     * user once in a while, then try again silently.
     */
    private fun notifyAutoConnectFailure(detail: String = "Mac server not ready — retrying…") {
        if (!autoConnectInProgress || isFinishing || isDestroyed) return
        val now = System.currentTimeMillis()
        if (now < suppressAutoFailureToastUntilMs) return
        if (now - lastAutoFailureToastMs < 10_000) return
        lastAutoFailureToastMs = now
        runOnUiThread {
            if (isFinishing || isDestroyed) return@runOnUiThread
            android.widget.Toast
                .makeText(this, detail, android.widget.Toast.LENGTH_SHORT)
                .show()
        }
    }

    private fun updateStatus(status: String) {
        runOnUiThread {
            binding.statusText.text = status
        }
    }

    /** Send the P0 rescue command only on a real configured stream. */
    private fun sendHeadlessRescueCommand() {
        val client = streamClient
        if (client == null || !isConnected) {
            android.widget.Toast
                .makeText(this, "Connect to the Mac first", android.widget.Toast.LENGTH_SHORT)
                .show()
            return
        }
        client.sendHeadlessRescueCommand()
        android.widget.Toast
            .makeText(this, "Rescue setup sent to Mac", android.widget.Toast.LENGTH_SHORT)
            .show()
    }

    /** Send edited Mac settings only on a real configured stream. */
    private fun sendMacSettingsCommand(settings: MacStatusWire.MacSettings) {
        val client = streamClient
        if (client == null || !isConnected) {
            android.widget.Toast
                .makeText(this, "Connect to the Mac first", android.widget.Toast.LENGTH_SHORT)
                .show()
            return
        }
        client.sendMacSettings(settings)
    }

    /** One button for both states: running app with a stopped server, or app not running. */
    private fun superConnect(wake: MacStatusWire.WakeTarget?) {
        suppressAutoFailureToastUntilMs = System.currentTimeMillis() + 20_000
        updateStatus("Waiting for Mac server…")
        val client = streamClient
        if (client != null && isConnected) {
            client.sendStartServerCommand()
            android.widget.Toast
                .makeText(this, "Starting Mac server…", android.widget.Toast.LENGTH_SHORT)
                .show()
            return
        }

        val target = wake ?: prefs.wakeToken?.let { MacStatusWire.WakeTarget(prefs.wakePort, it) }
        if (target == null) {
            android.widget.Toast
                .makeText(this, "Launch Kyi Mal on Mac, grant Screen Recording once", android.widget.Toast.LENGTH_LONG)
                .show()
            return
        }

        android.widget.Toast
            .makeText(this, "Waking Mac…", android.widget.Toast.LENGTH_SHORT)
            .show()
        lifecycleScope.launch(Dispatchers.IO) {
            val result = WakeHelperClient.wake(target.port, target.token)
            runOnUiThread {
                val message =
                    result.fold(
                        onSuccess = { "Wake sent — waiting for the Mac" },
                        onFailure = { "Wake failed: ${it.message ?: "helper not reachable"}" },
                    )
                android.widget.Toast.makeText(this@MainActivity, message, android.widget.Toast.LENGTH_LONG).show()
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility", "InflateParams")
    private fun setupDraggableOverlay() {
        binding.statusBar.setOnTouchListener { view, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    isDraggingOverlay = true
                    overlayDx = view.x - event.rawX
                    overlayDy = view.y - event.rawY
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    if (isDraggingOverlay) {
                        // Calculate new position
                        var newX = event.rawX + overlayDx
                        var newY = event.rawY + overlayDy

                        // Constrain to the parent. The overlay can be wider than a
                        // phone in portrait; OverlayBounds pins it instead of throwing.
                        val parent = view.parent as View
                        newX = OverlayBounds.clamp(newX, parent.width, view.width)
                        newY = OverlayBounds.clamp(newY, parent.height, view.height)

                        view
                            .animate()
                            .x(newX)
                            .y(newY)
                            .setDuration(0)
                            .start()
                    }
                    true
                }

                MotionEvent.ACTION_UP -> {
                    if (isDraggingOverlay) {
                        // Save position
                        prefs.overlayX = view.x
                        prefs.overlayY = view.y
                        isDraggingOverlay = false
                    }
                    true
                }

                else -> {
                    false
                }
            }
        }
    }

    private fun restoreOverlayPosition() {
        val x = prefs.overlayX
        val y = prefs.overlayY

        if (x >= 0 && y >= 0) {
            binding.statusBar.post {
                binding.statusBar.x = x
                binding.statusBar.y = y
            }
        }

        // Apply opacity to both overlay and settings button
        val opacity = prefs.overlayOpacity
        updateOverlayOpacity(opacity)
        updateSettingsButtonOpacity(opacity)

        // Apply visibility
        updateOverlayVisibility(prefs.showStatsOverlay)
    }

    private fun updateOverlayOpacity(opacity: Float) {
        binding.statusBar.alpha = opacity
        if (::keyboardBridge.isInitialized) updateKeyboardButtonState()
    }

    private fun updateOverlayVisibility(show: Boolean) {
        if ((streamClient != null || demoActive) && show) {
            binding.statusBar.visibility = View.VISIBLE
            // Restore position when showing
            val x = prefs.overlayX
            val y = prefs.overlayY
            if (x >= 0 && y >= 0) {
                binding.statusBar.post {
                    binding.statusBar.x = x
                    binding.statusBar.y = y
                }
            }
        } else {
            binding.statusBar.visibility = View.GONE
        }
    }

    @SuppressLint("InflateParams", "SetTextI18n")
    private fun showSettingsDialog() {
        val dialog = Dialog(this)
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
        dialog.setContentView(R.layout.dialog_settings)
        dialog.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))

        val view = dialog.findViewById<View>(android.R.id.content)
        val macTab =
            MacTabController(
                view,
                onRescueRequested = { sendHeadlessRescueCommand() },
                onSettingsRequested = { settings -> sendMacSettingsCommand(settings) },
                onWakeRequested = { target -> superConnect(target) },
                onSupportRequested = {
                    try {
                        startActivity(
                            Intent(Intent.ACTION_VIEW, android.net.Uri.parse(MacTabController.SUPPORT_URL)),
                        )
                    } catch (_: Exception) {
                        showError("Open ${MacTabController.SUPPORT_URL} in a browser to support Kyi Mal.")
                    }
                },
            )
        macTabController = macTab
        dialog.setOnDismissListener {
            if (macTabController === macTab) macTabController = null
        }
        val showStatsSwitch = view.findViewById<SwitchMaterial>(R.id.showStatsSwitch)
        val autoReconnectSwitch = view.findViewById<SwitchMaterial>(R.id.autoReconnectSwitch)
        val dynamicOrientationSwitch = view.findViewById<SwitchMaterial>(R.id.dynamicOrientationSwitch)
        val hideSettingsSwitch = view.findViewById<SwitchMaterial>(R.id.hideSettingsSwitch)
        val opacitySlider = view.findViewById<Slider>(R.id.opacitySlider)
        val opacityValue = view.findViewById<TextView>(R.id.opacityValue)
        val resetButton = view.findViewById<View>(R.id.resetPositionButton)
        val resetSettingsBtn = view.findViewById<View>(R.id.resetSettingsButton)
        val disconnectButton = view.findViewById<View>(R.id.disconnectSettingsButton)
        val closeButton = view.findViewById<View>(R.id.closeButton)

        // Only show Disconnect when actually streaming. Otherwise the button is
        // a no-op and confuses users into clicking it twice.
        disconnectButton.visibility = if (isStreamingUi) View.VISIBLE else View.GONE
        if (demoActive) (disconnectButton as TextView).text = "Exit demo"

        // Position buttons (8 directions)
        val cornerTopLeft = view.findViewById<MaterialButton>(R.id.cornerTopLeft)
        val cornerTopRight = view.findViewById<MaterialButton>(R.id.cornerTopRight)
        val cornerBottomLeft = view.findViewById<MaterialButton>(R.id.cornerBottomLeft)
        val cornerBottomRight = view.findViewById<MaterialButton>(R.id.cornerBottomRight)
        val positionTopCenter = view.findViewById<MaterialButton>(R.id.positionTopCenter)
        val positionBottomCenter = view.findViewById<MaterialButton>(R.id.positionBottomCenter)
        val positionCenterLeft = view.findViewById<MaterialButton>(R.id.positionCenterLeft)
        val positionCenterRight = view.findViewById<MaterialButton>(R.id.positionCenterRight)

        // Load current settings
        showStatsSwitch.isChecked = prefs.showStatsOverlay
        autoReconnectSwitch.isChecked = prefs.autoReconnect
        dynamicOrientationSwitch.isChecked = prefs.dynamicOrientation
        hideSettingsSwitch.isChecked = prefs.hideSettingsButton
        opacitySlider.value = prefs.overlayOpacity
        opacityValue.text = "${(prefs.overlayOpacity * 100).toInt()}%"

        // Highlight current position selection (8 positions)
        // 0=BottomRight, 1=BottomLeft, 2=TopRight, 3=TopLeft
        // 4=TopCenter, 5=BottomCenter, 6=CenterLeft, 7=CenterRight
        fun updatePositionSelection(selectedPosition: Int) {
            val buttons =
                listOf(
                    cornerBottomRight,
                    cornerBottomLeft,
                    cornerTopRight,
                    cornerTopLeft,
                    positionTopCenter,
                    positionBottomCenter,
                    positionCenterLeft,
                    positionCenterRight,
                )
            buttons.forEachIndexed { index, button ->
                if (index == selectedPosition) {
                    button.backgroundTintList =
                        android.content.res.ColorStateList
                            .valueOf(0x334CAF50)
                } else {
                    button.backgroundTintList = null
                }
            }
        }
        updatePositionSelection(prefs.settingsButtonCorner)

        // Setup listeners
        showStatsSwitch.setOnCheckedChangeListener { _, isChecked ->
            prefs.showStatsOverlay = isChecked
            updateOverlayVisibility(isChecked)
        }

        autoReconnectSwitch.setOnCheckedChangeListener { _, isChecked ->
            prefs.autoReconnect = isChecked
            updateUsbConnectVisibility()
            if (isChecked) {
                startAutoReconnectLoop()
            } else {
                autoConnectJob?.cancel()
                autoConnectInProgress = false
            }
        }

        dynamicOrientationSwitch.setOnCheckedChangeListener { _, isChecked ->
            prefs.dynamicOrientation = isChecked
            if (isChecked) {
                // Apply immediately if a stream is live; otherwise the flag
                // is picked up from the next displayConfig after connecting.
                hostDynamicOrientation = isConnected
                if (isConnected) {
                    applyRotation(displayRotation, displayFlipHorizontal, displayFlipVertical, true)
                    reportCurrentOrientation(delayMs = 200)
                } else {
                    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
                }
            } else {
                hostDynamicOrientation = false
                if (isConnected) {
                    applyRotation(displayRotation, displayFlipHorizontal, displayFlipVertical, false)
                }
            }
        }

        hideSettingsSwitch.setOnCheckedChangeListener { _, isChecked ->
            prefs.hideSettingsButton = isChecked
            if (isStreamingUi) {
                applySettingsButtonVisibility()
            }
            if (isChecked) {
                android.widget.Toast
                    .makeText(
                        this,
                        "Settings icon hidden — use the back gesture to reveal it",
                        android.widget.Toast.LENGTH_LONG,
                    ).show()
            }
        }

        opacitySlider.addOnChangeListener { _, value, _ ->
            prefs.overlayOpacity = value
            updateOverlayOpacity(value)
            updateSettingsButtonOpacity(value)
            opacityValue.text = "${(value * 100).toInt()}%"
        }

        resetButton.setOnClickListener {
            prefs.overlayX = -1f
            prefs.overlayY = -1f
            // Use displayMetrics for reliable positioning
            val dm = resources.displayMetrics
            binding.statusBar
                .animate()
                .x(dm.widthPixels - binding.statusBar.width - 48f)
                .y(48f)
                .setDuration(300)
                .start()
        }

        // Position button listeners (8 directions)
        cornerBottomRight.setOnClickListener {
            prefs.settingsButtonCorner = 0
            updatePositionSelection(0)
            updateSettingsButtonPosition(0)
        }

        cornerBottomLeft.setOnClickListener {
            prefs.settingsButtonCorner = 1
            updatePositionSelection(1)
            updateSettingsButtonPosition(1)
        }

        cornerTopRight.setOnClickListener {
            prefs.settingsButtonCorner = 2
            updatePositionSelection(2)
            updateSettingsButtonPosition(2)
        }

        cornerTopLeft.setOnClickListener {
            prefs.settingsButtonCorner = 3
            updatePositionSelection(3)
            updateSettingsButtonPosition(3)
        }

        positionTopCenter.setOnClickListener {
            prefs.settingsButtonCorner = 4
            updatePositionSelection(4)
            updateSettingsButtonPosition(4)
        }

        positionBottomCenter.setOnClickListener {
            prefs.settingsButtonCorner = 5
            updatePositionSelection(5)
            updateSettingsButtonPosition(5)
        }

        positionCenterLeft.setOnClickListener {
            prefs.settingsButtonCorner = 6
            updatePositionSelection(6)
            updateSettingsButtonPosition(6)
        }

        positionCenterRight.setOnClickListener {
            prefs.settingsButtonCorner = 7
            updatePositionSelection(7)
            updateSettingsButtonPosition(7)
        }

        resetSettingsBtn.setOnClickListener {
            prefs.settingsButtonCorner = 0
            updatePositionSelection(0)
            updateSettingsButtonPosition(0)
        }

        disconnectButton.setOnClickListener {
            dialog.dismiss()
            if (demoActive) stopDemo() else disconnect()
        }

        closeButton.setOnClickListener {
            dialog.dismiss()
        }

        dialog.show()

        // Full width; the height follows the content. Android keeps such a window inside
        // the visible screen and measures it again after a rotation, so the list always
        // scrolls to its end. A height fixed in pixels here went stale on rotation and
        // left the bottom rows off screen on small devices.
        dialog.window?.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT)
    }

    private fun updateSettingsButtonOpacity(opacity: Float) {
        binding.settingsButton.alpha = opacity
    }

    private fun setupSettingsButton() {
        // Simple click to show settings dialog
        // Position can be changed via corner buttons in settings
        binding.settingsButton.setOnClickListener {
            showSettingsDialog()
        }

        // Escape hatch for the hidden icon: the back gesture briefly reveals it
        // instead of leaving the app. Back is not forwarded to the Mac, so this
        // cannot conflict with streamed touch input.
        onBackPressedDispatcher.addCallback(
            this,
            object : androidx.activity.OnBackPressedCallback(true) {
                override fun handleOnBackPressed() {
                    if (::keyboardBridge.isInitialized && keyboardBridge.isTyping) {
                        stopInput()
                        return
                    }
                    if (isStreamingUi && prefs.hideSettingsButton &&
                        binding.settingsButton.visibility != View.VISIBLE
                    ) {
                        revealSettingsButtonTemporarily()
                    } else if (demoActive) {
                        stopDemo()
                    } else {
                        isEnabled = false
                        onBackPressedDispatcher.onBackPressed()
                        isEnabled = true
                    }
                }
            },
        )
    }

    /** Streaming-time visibility of the settings icon, honoring the hide preference. */
    private fun applySettingsButtonVisibility() {
        binding.settingsButton.visibility =
            if (prefs.hideSettingsButton) View.GONE else View.VISIBLE
    }

    private val revealHandler = Handler(Looper.getMainLooper())
    private val hideSettingsButtonRunnable =
        Runnable {
            if (isStreamingUi && prefs.hideSettingsButton) {
                binding.settingsButton.visibility = View.GONE
            }
        }

    private fun revealSettingsButtonTemporarily() {
        binding.settingsButton.visibility = View.VISIBLE
        revealHandler.removeCallbacks(hideSettingsButtonRunnable)
        revealHandler.postDelayed(hideSettingsButtonRunnable, 5_000L)
    }

    private fun restoreSettingsButtonPosition() {
        updateSettingsButtonPosition(prefs.settingsButtonCorner)
    }

    /**
     * Use ConstraintSet to position settings button - most reliable method
     * Works correctly with orientation changes
     * Supports 8 positions: 4 corners + 4 edges
     */
    private fun updateSettingsButtonPosition(position: Int) {
        val constraintLayout = binding.root as ConstraintLayout
        val constraintSet = ConstraintSet()
        constraintSet.clone(constraintLayout)

        val buttonId = binding.settingsButton.id
        val marginDp = (24 * resources.displayMetrics.density).toInt()

        // Clear all constraints first
        constraintSet.clear(buttonId, ConstraintSet.TOP)
        constraintSet.clear(buttonId, ConstraintSet.BOTTOM)
        constraintSet.clear(buttonId, ConstraintSet.START)
        constraintSet.clear(buttonId, ConstraintSet.END)

        when (position) {
            0 -> { // Bottom Right (default)
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.BOTTOM,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.BOTTOM,
                    marginDp,
                )
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, marginDp)
            }

            1 -> { // Bottom Left
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.BOTTOM,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.BOTTOM,
                    marginDp,
                )
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.START,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.START,
                    marginDp,
                )
            }

            2 -> { // Top Right
                constraintSet.connect(buttonId, ConstraintSet.TOP, ConstraintSet.PARENT_ID, ConstraintSet.TOP, marginDp)
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, marginDp)
            }

            3 -> { // Top Left
                constraintSet.connect(buttonId, ConstraintSet.TOP, ConstraintSet.PARENT_ID, ConstraintSet.TOP, marginDp)
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.START,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.START,
                    marginDp,
                )
            }

            4 -> { // Top Center
                constraintSet.connect(buttonId, ConstraintSet.TOP, ConstraintSet.PARENT_ID, ConstraintSet.TOP, marginDp)
                constraintSet.connect(buttonId, ConstraintSet.START, ConstraintSet.PARENT_ID, ConstraintSet.START, 0)
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, 0)
            }

            5 -> { // Bottom Center
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.BOTTOM,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.BOTTOM,
                    marginDp,
                )
                constraintSet.connect(buttonId, ConstraintSet.START, ConstraintSet.PARENT_ID, ConstraintSet.START, 0)
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, 0)
            }

            6 -> { // Center Left
                constraintSet.connect(buttonId, ConstraintSet.TOP, ConstraintSet.PARENT_ID, ConstraintSet.TOP, 0)
                constraintSet.connect(buttonId, ConstraintSet.BOTTOM, ConstraintSet.PARENT_ID, ConstraintSet.BOTTOM, 0)
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.START,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.START,
                    marginDp,
                )
            }

            7 -> { // Center Right
                constraintSet.connect(buttonId, ConstraintSet.TOP, ConstraintSet.PARENT_ID, ConstraintSet.TOP, 0)
                constraintSet.connect(buttonId, ConstraintSet.BOTTOM, ConstraintSet.PARENT_ID, ConstraintSet.BOTTOM, 0)
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, marginDp)
            }

            else -> { // Default to bottom right
                constraintSet.connect(
                    buttonId,
                    ConstraintSet.BOTTOM,
                    ConstraintSet.PARENT_ID,
                    ConstraintSet.BOTTOM,
                    marginDp,
                )
                constraintSet.connect(buttonId, ConstraintSet.END, ConstraintSet.PARENT_ID, ConstraintSet.END, marginDp)
            }
        }

        // Reset any absolute positioning that might have been set
        binding.settingsButton.translationX = 0f
        binding.settingsButton.translationY = 0f

        constraintSet.applyTo(constraintLayout)
    }

    /**
     * Display config from a new Mac always arrives AFTER codecSelected, so a
     * missing negotiation at this point proves the Mac app predates H.264
     * support — surface that instead of a silent black screen.
     */
    private fun warnIfAvcOnlyWithoutNegotiation() {
        if (!CodecCapabilities.hasHevcDecoder && streamClient?.codecNegotiated != true) {
            mainDiag("AVC-only device but Mac did not negotiate codec — Mac app too old")
            runOnUiThread {
                updateStatus("This device has no HEVC decoder. Update the Kyi Mal Mac app to enable H.264 support.")
            }
        }
    }

    /**
     * Recreate the decoder when the negotiated stream codec doesn't match the
     * decoder's mime. Display config and codecSelected can arrive in either
     * order on reconnect; without this, a decoder created with the default
     * HEVC mime keeps consuming the H.264 stream and never outputs a frame —
     * a permanent black screen on AVC-only devices (e.g. Unisoc tablets).
     */
    private fun onStreamCodecSelected(isHevc: Boolean) {
        val expectedMime =
            if (isHevc) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        runOnUiThread {
            val dec = videoDecoder
            when {
                dec == null -> {
                    mainDiag("Codec selected ($expectedMime) — initializing deferred decoder")
                    initializeDecoderForCurrentSurface()
                }
                dec.mime != expectedMime -> {
                    mainDiag("Stream codec is $expectedMime but decoder is ${dec.mime} — recreating")
                    dec.release()
                    videoDecoder = null
                    initializeDecoderForCurrentSurface()
                }
            }
        }
    }

    /**
     * Stream size first, since that is what the decoder and every other stat in this overlay
     * describe. The desktop size is appended only when it differs, so a scaled HiDPI desktop is
     * visible rather than silently standing in for the resolution actually being sent.
     */
    private fun updateResolutionOverlay() {
        if (displayWidth <= 0 || displayHeight <= 0) return
        val stream = "${displayWidth}x$displayHeight"
        val differs = desktopWidth > 0 && (desktopWidth != displayWidth || desktopHeight != displayHeight)
        binding.resolutionText.text =
            if (differs) "$stream (desktop ${desktopWidth}x$desktopHeight)" else stream
    }

    private fun shouldUseTextureView(): Boolean = displayFlipHorizontal || displayFlipVertical

    private fun activeVideoSurface(): Pair<Surface, Boolean>? {
        return if (shouldUseTextureView()) {
            currentTextureSurface?.takeIf { it.isValid }?.let { it to true }
        } else {
            currentSurfaceHolder?.surface?.takeIf { it.isValid }?.let { it to false }
        }
    }

    private fun initializeDecoderForCurrentSurface() {
        if (displayWidth <= 0 || displayHeight <= 0) {
            mainDiag("initializeDecoder skipped — no display config yet")
            return
        }
        // AVC-only device: an HEVC decoder can never decode the H.264 stream
        // the Mac will send — defer until codecSelected arrives, then
        // onStreamCodecSelected initializes with the correct mime.
        if (!demoActive && !CodecCapabilities.hasHevcDecoder && streamClient?.codecNegotiated != true) {
            mainDiag("initializeDecoder deferred — AVC-only device awaiting codec negotiation")
            return
        }

        val (surface, useTextureView) =
            activeVideoSurface() ?: run {
                val kind = if (shouldUseTextureView()) "TextureView" else "SurfaceView"
                mainDiag("initializeDecoder skipped — no valid $kind surface")
                return
            }

        if (videoDecoder != null && decoderUsingTextureView == useTextureView) {
            try {
                videoDecoder?.updateResolution(displayWidth, displayHeight)
                return
            } catch (e: Exception) {
                // Restarting the codec in place failed (crash on 1.0.1): build a fresh
                // decoder below instead, which reports failure in the UI rather than crashing.
                mainDiag("Decoder resize FAILED: ${e.message} — recreating")
            }
        }

        videoDecoder?.release()
        videoDecoder = null
        decoderUsingTextureView = useTextureView

        mainDiag(
            "initializeDecoder called, surface=$surface, valid=${surface.isValid}, " +
                "res=${displayWidth}x$displayHeight, texture=$useTextureView",
        )
        try {
            val displayObj =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                }
            val mime =
                if (demoActive || streamClient?.streamCodecIsHevc == false) {
                    MediaFormat.MIMETYPE_VIDEO_AVC
                } else {
                    MediaFormat.MIMETYPE_VIDEO_HEVC
                }
            videoDecoder = VideoDecoder(surface, displayObj, displayWidth, displayHeight, mime)
            videoDecoder?.onFrameDecoded = { buffer ->
                streamClient?.releaseBuffer(buffer)
            }
            videoDecoder?.onKeyframeRequired = { force, reason ->
                streamClient?.requestKeyframe(force = force, reason = reason)
            }
            videoDecoder?.onDecoderStalled = {
                // Black screen with live stats: tell the user why instead of
                // staying silent (issue #41). Toast renders above the (black)
                // SurfaceView; the settings panel is hidden while streaming.
                // The sustainable size, not the decoder's advertised one — that is typically far
                // above anything it can really output, which made this message actively misleading.
                val panel = PanelGeometry.of(displayObj)
                val cap =
                    panel?.let {
                        CodecCapabilities.maxStreamSize(
                            mime,
                            it.width,
                            it.height,
                            CodecCapabilities.REFERENCE_FPS,
                        )
                    }
                runOnUiThread {
                    val capText = cap?.let { " (max ~${it.first}×${it.second})" } ?: ""
                    android.widget.Toast
                        .makeText(
                            this,
                            "No video output — the stream resolution may exceed " +
                                "this tablet's decoder limit$capText. " +
                                "Lower the resolution or refresh rate, or disable HiDPI, on the Mac.",
                            android.widget.Toast.LENGTH_LONG,
                        ).show()
                }
            }
            streamClient?.requestKeyframe(force = true, reason = "decoder initialized")
            mainDiag("Decoder initialized OK ${displayWidth}x$displayHeight mime=$mime, texture=$useTextureView")
            log("✅ Decoder initialized ${displayWidth}x$displayHeight $mime (${displayObj?.refreshRate ?: 60f}Hz)")
        } catch (e: Exception) {
            decoderUsingTextureView = false
            mainDiag("Decoder init FAILED: ${e.message}")
            log("❌ Failed to initialize decoder: ${e.message}")
            runOnUiThread {
                updateStatus("Video decoder failed: ${e.message}")
                // The status text sits in the settings panel, hidden while streaming —
                // without this the user would just see a black screen.
                if (isStreamingUi) {
                    android.widget.Toast
                        .makeText(
                            this,
                            "Video decoder failed — disconnect and reconnect to retry.",
                            android.widget.Toast.LENGTH_LONG,
                        ).show()
                }
            }
        }
    }

    /**
     * Wire up all StreamClient callbacks. Used by both USB connect() and wireless connectWireless().
     */
    private fun setupKeyboardInput() {
        keyboardBridge =
            KeyboardInputBridge(
                binding.keyboardInput,
                sendText = { deleteBefore, text -> streamClient?.sendKeyboardText(deleteBefore, text) },
                sendKey = { code, modifiers -> streamClient?.sendKeyboardKey(code, modifiers) },
            )
        keyboardBridge.onModifierStateChanged = { modifiers ->
            updateModifierRowState(modifiers)
            binding.macKeyboardView.setModifiers(modifiers)
        }

        // All three chips are visible from the moment the tablet connects.
        // Tapping the one you want selects that keyboard exclusively; the
        // tablet's own IME is opened only for DEVICE mode.
        binding.keyboardButton.onTap = { selectInputMode(InputMode.DEVICE) }
        binding.keyboardButton.onDrop = { x, y ->
            prefs.keyboardButtonX = x
            prefs.keyboardButtonY = y
        }
        binding.modifierToggle.setOnClickListener { selectInputMode(InputMode.MODIFIER) }
        binding.physicalKeyboardShortcut.setOnClickListener { selectInputMode(InputMode.VIRTUAL) }
        binding.modifierRow.onDrop = { x, y ->
            prefs.modifierRowX = x
            prefs.modifierRowY = y
        }

        binding.modifierControl.setOnClickListener {
            keyboardBridge.toggleModifier(MacKeycodes.MODIFIER_CONTROL)
        }
        binding.modifierOption.setOnClickListener {
            keyboardBridge.toggleModifier(MacKeycodes.MODIFIER_OPTION)
        }
        binding.modifierShift.setOnClickListener {
            keyboardBridge.toggleModifier(MacKeycodes.MODIFIER_SHIFT)
        }
        binding.modifierCommand.setOnClickListener {
            keyboardBridge.toggleModifier(MacKeycodes.MODIFIER_COMMAND)
        }
        // Esc and Tab pick up whatever modifier is latched, so ⌘ then Tab is ⌘Tab.
        binding.modifierEscape.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_ESCAPE)
        }
        binding.modifierTab.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_TAB)
        }
        // Arrows carry any latched modifier too: ⇧← selects text, ⌥← jumps a
        // word, ⌘← goes to line start.
        binding.modifierLeft.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_LEFT)
        }
        binding.modifierUp.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_UP)
        }
        binding.modifierDown.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_DOWN)
        }
        binding.modifierRight.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_RIGHT)
        }
        binding.shortcutCopy.setOnClickListener {
            keyboardBridge.sendShortcut(8, MacKeycodes.MODIFIER_COMMAND)
        }
        binding.shortcutPaste.setOnClickListener {
            keyboardBridge.sendShortcut(9, MacKeycodes.MODIFIER_COMMAND)
        }
        binding.shortcutUndo.setOnClickListener {
            keyboardBridge.sendShortcut(6, MacKeycodes.MODIFIER_COMMAND)
        }
        binding.shortcutAll.setOnClickListener {
            keyboardBridge.sendShortcut(0, MacKeycodes.MODIFIER_COMMAND)
        }
        binding.shortcutSwitchApp.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_TAB, MacKeycodes.MODIFIER_COMMAND)
        }
        // Keys that never appear in the shadow text field still need a visible
        // home on the tablet. They go through the same type-28 wire message.
        binding.keyReturn.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_RETURN)
        }
        binding.keySpace.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_SPACE)
        }
        binding.keyBackspace.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_BACKSPACE)
        }
        binding.keyForwardDelete.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_FORWARD_DELETE)
        }
        binding.keyHome.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_HOME)
        }
        binding.keyEnd.setOnClickListener {
            keyboardBridge.sendShortcut(MacKeycodes.KEY_END)
        }
        binding.commandPaletteButton.setOnClickListener { showCommandPalette() }
        binding.physicalKeyboardToggle.setOnClickListener { selectInputMode(InputMode.VIRTUAL) }
        binding.physicalKeyboard.onDrop = { x, y ->
            prefs.physicalKeyboardX = x
            prefs.physicalKeyboardY = y
        }

        // The Mac keyboard is now one custom view: key positions come from
        // MacKeyboardLayout, so no XML tags or per-key listeners are needed.
        binding.macKeyboardView.setScale(prefs.macKeyboardScale)
        binding.macKeyboardView.onKey = { code, modifiers ->
            keyboardBridge.sendKeyWithModifiers(code, modifiers)
        }
        binding.macKeyboardView.onModifierSet = { bit, enabled -> keyboardBridge.setModifier(bit, enabled) }
        binding.macKeyboardView.onHide = { stopInput() }
        binding.macKeyboardView.onCapsLockToggled = { enabled ->
            streamClient?.sendCapsLockState(enabled)
        }
        binding.macKeyboardView.onCardDragFinished = { x, y ->
            prefs.physicalKeyboardX = x
            prefs.physicalKeyboardY = y
        }
        binding.macKeyboardView.onScaleChanged = { scale ->
            prefs.macKeyboardScale = scale
            // The card is wrap_content; after the view remeasures, keep its
            // top-left inside the screen and save the clamped position.
            binding.physicalKeyboard.post { restorePhysicalKeyboardPosition() }
        }

        updateKeyboardButtonState()
        updateModifierRowState(0)
    }

    private fun isPhysicalKeyboardVisible(): Boolean = binding.physicalKeyboard.visibility == View.VISIBLE

    private fun setPhysicalKeyboardVisible(visible: Boolean) {
        val show = visible && inputMode == InputMode.VIRTUAL
        binding.physicalKeyboard.visibility = if (show) View.VISIBLE else View.GONE
        if (show) restorePhysicalKeyboardPosition()
        updateModeHighlights()
    }

    private fun restorePhysicalKeyboardPosition() {
        restoreOverlayPosition(binding.physicalKeyboard, prefs.physicalKeyboardX, prefs.physicalKeyboardY)
    }

    /**
     * Searchable Mac commands. Every row is a real type-28 key press with
     * modifier bits, never a new protocol message, so Spotlight / Settings /
     * window management work in any app that accepts those shortcuts.
     */
    private fun showCommandPalette() {
        if (!keyboardBridge.isTyping) return
        val view = layoutInflater.inflate(R.layout.dialog_command_palette, null)
        val search = view.findViewById<EditText>(R.id.commandSearch)
        val list = view.findViewById<ListView>(R.id.commandList)
        var visible = MacCommandPalette.actions
        val adapter =
            ArrayAdapter(
                this,
                android.R.layout.simple_list_item_1,
                visible.map { "${it.label}   ${it.hint}" },
            )
        list.adapter = adapter
        search.addTextChangedListener(
            object : TextWatcher {
                override fun beforeTextChanged(
                    s: CharSequence?,
                    start: Int,
                    count: Int,
                    after: Int,
                ) = Unit

                override fun onTextChanged(
                    s: CharSequence?,
                    start: Int,
                    before: Int,
                    count: Int,
                ) {
                    visible = MacCommandPalette.search(s?.toString().orEmpty())
                    adapter.clear()
                    adapter.addAll(visible.map { "${it.label}   ${it.hint}" })
                    adapter.notifyDataSetChanged()
                }

                override fun afterTextChanged(s: Editable?) = Unit
            },
        )

        val dialog =
            com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
                .setTitle("Mac commands")
                .setView(view)
                .setNegativeButton("Close", null)
                .create()
        list.setOnItemClickListener { _, _, position, _ ->
            val action = visible.getOrNull(position) ?: return@setOnItemClickListener
            keyboardBridge.sendShortcut(action.keyCode, action.modifiers)
            dialog.dismiss()
        }
        dialog.setOnDismissListener {
            // The search field stole focus from the hidden typing field. Give
            // it back so the tablet keyboard keeps typing into the Mac.
            if (inputMode == InputMode.DEVICE) {
                // The dialog window is still tearing down during onDismiss;
                // asking for focus immediately loses to its search field.
                binding.keyboardInput.postDelayed({
                    if (inputMode == InputMode.DEVICE) showDeviceIme()
                }, 200)
            }
        }
        dialog.show()
        search.post {
            search.requestFocus()
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            imm.showSoftInput(search, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun isModifierRowVisible(): Boolean = binding.modifierRow.visibility == View.VISIBLE

    private fun setModifierRowVisible(visible: Boolean) {
        val show = visible && inputMode == InputMode.MODIFIER
        binding.modifierRow.visibility = if (show) View.VISIBLE else View.GONE
        if (show) {
            restoreModifierRowPosition()
            updateModifierRowState(keyboardBridge.modifiers)
        }
        updateModeHighlights()
    }

    /** Highlight whichever modifiers are currently latched. */
    private fun updateModifierRowState(modifiers: Int) {
        highlightModifier(binding.modifierControl, modifiers and MacKeycodes.MODIFIER_CONTROL != 0)
        highlightModifier(binding.modifierOption, modifiers and MacKeycodes.MODIFIER_OPTION != 0)
        highlightModifier(binding.modifierShift, modifiers and MacKeycodes.MODIFIER_SHIFT != 0)
        highlightModifier(binding.modifierCommand, modifiers and MacKeycodes.MODIFIER_COMMAND != 0)
    }

    private fun highlightModifier(
        view: TextView,
        latched: Boolean,
    ) {
        view.setBackgroundResource(if (latched) R.drawable.bg_key_chip_on else R.drawable.bg_key_chip)
    }

    /** Select one keyboard surface; tapping the active one turns input off. */
    private fun selectInputMode(mode: InputMode) {
        if (inputMode == mode) {
            stopInput()
            return
        }
        inputMode = mode
        when (mode) {
            InputMode.DEVICE -> {
                keyboardBridge.start(showIme = true)
                showDeviceIme()
                setModifierRowVisible(false)
                setPhysicalKeyboardVisible(false)
                updateStatus("Typing to Mac — tap the keyboard icon again to stop")
            }
            InputMode.MODIFIER -> {
                keyboardBridge.start(showIme = false)
                hideDeviceIme()
                setPhysicalKeyboardVisible(false)
                setModifierRowVisible(true)
                updateStatus("Modifier keyboard — tap the ⌘ chip again to stop")
            }
            InputMode.VIRTUAL -> {
                keyboardBridge.start(showIme = false)
                hideDeviceIme()
                binding.macKeyboardView.reset()
                setModifierRowVisible(false)
                setPhysicalKeyboardVisible(true)
                updateStatus("Mac keyboard — tap the ⌨ chip again to stop")
            }
        }
        updateKeyboardButtonState()
    }

    private fun stopInput() {
        inputMode = null
        keyboardBridge.stop()
        binding.macKeyboardView.reset()
        binding.modifierRow.visibility = View.GONE
        binding.physicalKeyboard.visibility = View.GONE
        updateKeyboardButtonState()
        updateStatus("Connected - Streaming active")
    }

    private fun showDeviceIme() {
        binding.keyboardInput.requestFocus()
        binding.keyboardInput.post {
            if (inputMode == InputMode.DEVICE) {
                val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
                imm.showSoftInput(binding.keyboardInput, InputMethodManager.SHOW_IMPLICIT)
            }
        }
    }

    private fun hideDeviceIme() {
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        imm.hideSoftInputFromWindow(binding.keyboardInput.windowToken, 0)
        binding.keyboardInput.clearFocus()
    }

    private fun updateModeHighlights() {
        highlightModifier(binding.modifierToggle, inputMode == InputMode.MODIFIER)
        highlightModifier(binding.physicalKeyboardShortcut, inputMode == InputMode.VIRTUAL)
        highlightModifier(binding.physicalKeyboardToggle, inputMode == InputMode.VIRTUAL)
        binding.keyboardButton.alpha = if (inputMode == null) prefs.overlayOpacity else 1f
    }

    private fun updateKeyboardButtonState() {
        // Every mode is reachable from the start; no chip is hidden behind
        // another one. The icons light up to show which keyboard is active.
        binding.modifierToggle.visibility = View.VISIBLE
        binding.physicalKeyboardShortcut.visibility = View.VISIBLE
        if (inputMode == null) {
            binding.modifierRow.visibility = View.GONE
            binding.physicalKeyboard.visibility = View.GONE
        }
        updateModeHighlights()
    }

    /** Re-apply a saved overlay position, clamped to the room available now. */
    private fun restoreOverlayPosition(
        view: View,
        savedX: Float,
        savedY: Float,
    ) {
        if (savedX < 0f || savedY < 0f) return
        view.doOnLayout { v ->
            val parent = v.parent as? View ?: return@doOnLayout
            v.x = OverlayBounds.clamp(savedX, parent.width, v.width)
            v.y = OverlayBounds.clamp(savedY, parent.height, v.height)
        }
    }

    private fun restoreKeyboardButtonPosition() {
        restoreOverlayPosition(binding.keyboardButton, prefs.keyboardButtonX, prefs.keyboardButtonY)
    }

    private fun restoreModifierRowPosition() {
        restoreOverlayPosition(binding.modifierRow, prefs.modifierRowX, prefs.modifierRowY)
    }

    /** Called from both connection callbacks and manual disconnect. */
    private fun syncKeyboardUi(connected: Boolean) {
        if (!connected) {
            inputMode = null
            keyboardBridge.stop()
        }
        binding.keyboardButton.visibility = if (connected) View.VISIBLE else View.GONE
        if (connected) {
            restoreKeyboardButtonPosition()
            restorePhysicalKeyboardPosition()
        }
        if (!connected) {
            binding.modifierRow.visibility = View.GONE
            binding.physicalKeyboard.visibility = View.GONE
        }
        updateKeyboardButtonState()
    }

    private fun setupStreamClientCallbacks() {
        streamClient?.onFrameReceived = { frameData, frameSize, timestamp, isKeyframe ->
            val dec = videoDecoder
            if (dec != null) {
                dec.decode(frameData, frameSize, timestamp, isKeyframe)
            } else {
                mainDiag("FRAME DROPPED: videoDecoder is null!")
            }
        }

        videoDecoder?.onFrameDecoded = { buffer ->
            streamClient?.releaseBuffer(buffer)
        }

        streamClient?.onLatencyMeasured = { rttMs ->
            runOnUiThread {
                binding.latencyText.text = String.format("%.1f ms", rttMs)
            }
        }

        streamClient?.onConnectionStatus = { connected ->
            runOnUiThread {
                isConnected = connected
                syncKeyboardUi(connected)
                reviewPrompter.onConnectionChanged(connected)
                if (connected) {
                    lastAutoFailureToastMs = 0L
                    updateStatus("Connected - Streaming active")
                } else {
                    updateStatus("Disconnected")
                }
                binding.connectButton.isEnabled = !connected
                binding.disconnectButton.isEnabled = connected
                binding.statusIndicator.setBackgroundResource(
                    if (connected) android.R.color.holo_green_light else android.R.color.holo_red_light,
                )
                if (connected) {
                    startPingTimer()
                    stopChecklistUpdates()
                    enableFullscreenMode()
                    binding.settingsPanel.visibility = View.GONE
                    applySettingsButtonVisibility()
                    restoreSettingsButtonPosition()
                    updateOverlayVisibility(prefs.showStatsOverlay)
                    // For wireless mode, transition controller to CONNECTED here —
                    // not in MainActivity.connectWireless's coroutine after the
                    // receive loop returns (that runs AFTER disconnect, causing
                    // a stale CONNECTED transition that hides the PAIRED_IDLE UI).
                    if (prefs.connectionMode == ConnectionMode.WIRELESS) {
                        val entry = pairedHostStorage.load()
                        wirelessController.onConnectSuccess(
                            entry?.macName ?: "Mac",
                            entry?.host ?: "—",
                        )
                    }
                } else {
                    stopPingTimer()
                    stopAudioPlayback()
                    macTabController?.clear()
                    disableFullscreenMode()
                    resetOrientationToSensor()
                    binding.settingsPanel.visibility = View.VISIBLE
                    binding.settingsButton.visibility = View.GONE
                    binding.statusBar.visibility = View.GONE
                    val mode = prefs.connectionMode
                    val willTransition = mode == ConnectionMode.WIRELESS
                    android.util.Log.i(
                        "MainActivity",
                        "onConnectionStatus(false) — mode=$mode, willTransition=$willTransition",
                    )
                    if (mode == ConnectionMode.WIRELESS) {
                        // Don't restart checklist (it conflicts with wireless on Mac).
                        // Tell wireless controller to show the idle/reconnect UI.
                        wirelessController.onStreamDisconnected()
                    } else {
                        log("📋 Restarting checklist updates")
                        startChecklistUpdates()
                    }
                }
            }
        }

        streamClient?.onDesktopSize = { w, h ->
            desktopWidth = w
            desktopHeight = h
            runOnUiThread { updateResolutionOverlay() }
        }

        streamClient?.onCodecSelected = { isHevc -> onStreamCodecSelected(isHevc) }
        streamClient?.onAudioFrame = { pcm, timestampNs -> handleAudioFrame(pcm, timestampNs) }
        streamClient?.onCapsLockStateChanged = { enabled ->
            runOnUiThread { binding.macKeyboardView.setMacCapsLock(enabled) }
        }
        streamClient?.onMacStatusJson = { json ->
            MacStatusWire.parse(json)?.wake?.let { wake ->
                prefs.wakeToken = wake.token
                prefs.wakePort = wake.port
            }
            macTabController?.update(json)
        }

        streamClient?.onDisplaySize = { width, height, rotation, flipHorizontal, flipVertical, dynamic ->
            mainDiag(
                "onDisplaySize: ${width}x$height @ $rotation°, h=$flipHorizontal, v=$flipVertical, dynamic=$dynamic",
            )
            warnIfAvcOnlyWithoutNegotiation()
            displayWidth = width
            displayHeight = height
            displayRotation = rotation
            displayFlipHorizontal = flipHorizontal
            displayFlipVertical = flipVertical
            hostDynamicOrientation = dynamic && prefs.dynamicOrientation
            runOnUiThread {
                setVideoAspect(width, height)
                updateResolutionOverlay()
                applyRotation(rotation, flipHorizontal, flipVertical, hostDynamicOrientation)
                initializeDecoderForCurrentSurface()
                if (hostDynamicOrientation) reportCurrentOrientation(delayMs = 250)
            }
            log("Display: ${width}x$height @ $rotation°")
        }

        streamClient?.onStats = { fps, mbps ->
            runOnUiThread {
                binding.fpsText.text = String.format("%.1f", fps)
                binding.bitrateText.text = String.format("%.1f Mbps", mbps)
            }
        }
    }

    /**
     * Code pairing (issue #35): manual host/port/code entry for tablets without
     * a camera. On success the Mac issues the real token and we connect through
     * the same path as a QR scan.
     */
    private fun showCodePairingDialog() {
        val view = layoutInflater.inflate(R.layout.dialog_code_pairing, null)
        val hostField = view.findViewById<android.widget.EditText>(R.id.codePairHost)
        val portField = view.findViewById<android.widget.EditText>(R.id.codePairPort)
        val codeField = view.findViewById<android.widget.EditText>(R.id.codePairCode)
        val errorText = view.findViewById<android.widget.TextView>(R.id.codePairError)

        // Re-pair convenience: prefill the last paired Mac so only the fresh
        // code needs typing.
        pairedHostStorage.load()?.let { cached ->
            hostField.setText(cached.host)
            portField.setText(cached.port.toString())
        }

        val dialog =
            com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
                .setTitle("Pair with code")
                .setView(view)
                .setPositiveButton("Pair", null) // listener installed below so it doesn't auto-dismiss
                .setNegativeButton("Cancel", null)
                .create()

        dialog.setOnShowListener {
            val pairButton = dialog.getButton(android.app.AlertDialog.BUTTON_POSITIVE)
            pairButton.setOnClickListener {
                val host = hostField.text.toString().trim()
                val port = portField.text.toString().trim().toIntOrNull()
                val code = codeField.text.toString().filter { it.isDigit() }

                errorText.visibility = View.GONE
                when {
                    host.isEmpty() -> {
                        errorText.text = "Enter the Mac's address (shown as \"Listening\" under the QR)."
                        errorText.visibility = View.VISIBLE
                        return@setOnClickListener
                    }
                    port == null || port !in 1..65535 -> {
                        errorText.text = "Port must be between 1 and 65535."
                        errorText.visibility = View.VISIBLE
                        return@setOnClickListener
                    }
                    code.length != AuthHandshake.PAIR_CODE_LEN -> {
                        errorText.text = "The code is ${AuthHandshake.PAIR_CODE_LEN} digits."
                        errorText.visibility = View.VISIBLE
                        return@setOnClickListener
                    }
                }
                pairButton.isEnabled = false
                pairButton.text = "Pairing…"

                fun showPairError(message: String) {
                    runOnUiThread {
                        pairButton.isEnabled = true
                        pairButton.text = "Pair"
                        errorText.text = message
                        errorText.visibility = View.VISIBLE
                    }
                }

                val deviceName = WirelessTabController.defaultDeviceName(this@MainActivity)
                pairingJob =
                    lifecycleScope.launch(Dispatchers.IO) {
                        try {
                            val client = StreamClient(host, port!!, applicationContext)
                            val result = client.pairWithCode(code, deviceName)
                            // Dialog dismissed mid-flight (Cancel/back): drop the
                            // token instead of silently connecting.
                            ensureActive()
                            runOnUiThread {
                                dialog.dismiss()
                                wirelessController.onCodePairComplete(host, port, result.token, result.macName)
                            }
                        } catch (e: StreamClient.PairingError) {
                            showPairError(
                                when (e) {
                                    is StreamClient.PairingError.CodeRejected ->
                                        "Code not accepted. Codes change after each use — " +
                                            "check the Mac for the current one."
                                    is StreamClient.PairingError.HostTooOld ->
                                        "Update Kyi Mal on the Mac to use code pairing."
                                },
                            )
                        } catch (e: StreamClient.WirelessConnectError) {
                            showPairError(
                                when (e) {
                                    is StreamClient.WirelessConnectError.NetworkUnreachable ->
                                        "No response from $host:$port. Check both devices are " +
                                            "on the same WiFi and the Mac app is running."
                                    else -> "Connection error — try again."
                                },
                            )
                        } catch (e: kotlinx.coroutines.CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            log("Code pairing failed unexpectedly: ${e.message}")
                            showPairError("Pairing failed — try again.")
                        }
                    }
            }
        }
        dialog.setOnDismissListener {
            pairingJob?.cancel()
            pairingJob = null
        }
        dialog.show()
    }

    private fun connectWireless(
        host: String,
        port: Int,
        token: ByteArray,
        deviceName: String,
        macName: String,
    ) {
        stopDemo() // a real connection (incl. wireless auto-reconnect) takes over the decoder
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                log("Connecting wirelessly to $host:$port...")
                streamClient = StreamClient(host, port, applicationContext)
                setupStreamClientCallbacks()
                streamClient?.connectWireless(token, deviceName)
                // NOTE: onConnectSuccess is fired from the onConnectionStatus(true)
                // listener (above) right after handshake OK — not here. This line
                // would otherwise run AFTER the receive loop exits, i.e. AFTER
                // disconnect, incorrectly transitioning back to CONNECTED.
            } catch (e: StreamClient.WirelessConnectError) {
                if (autoConnectInProgress) {
                    notifyAutoConnectFailure()
                } else {
                    runOnUiThread { wirelessController.onConnectError(e) }
                }
            } catch (e: Exception) {
                log("Wireless connect failed: ${e.message}")
                if (autoConnectInProgress) {
                    notifyAutoConnectFailure()
                } else {
                    runOnUiThread {
                        wirelessController.onConnectError(StreamClient.WirelessConnectError.NetworkUnreachable)
                    }
                }
            }
        }
    }

    /** Direct (user-tapped) connect failures keep the existing error dialog. */
    private fun handleConnectFailure(
        e: Exception,
        port: Int,
    ) {
        val errorMessage =
            when {
                e.message?.contains("ECONNREFUSED") == true ->
                    "Mac server is not running.\n\nPlease start KyiMal.app on your Mac first."

                e.message?.contains("Network is unreachable") == true ->
                    "Cannot reach Mac.\n\n" +
                        "Make sure both devices are connected via USB cable and ADB reverse is configured."

                e.message?.contains("timeout") == true ->
                    "Connection timeout.\n\nCheck if Mac firewall is blocking port $port."

                else ->
                    "Connection failed: ${e.message}\n\n" +
                        "Try:\n• Start KyiMal.app on Mac\n" +
                        "• Check USB connection\n• Run: adb reverse tcp:$port tcp:$port"
            }
        updateStatus("Connection failed")
        showError(errorMessage)
    }

    private fun connect(
        host: String,
        port: Int,
    ) {
        stopDemo()
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                log("Connecting to $host:$port...")

                streamClient = StreamClient(host, port, applicationContext)
                streamClient?.onFrameReceived = { frameData, frameSize, timestamp, isKeyframe ->
                    val dec = videoDecoder
                    if (dec != null) {
                        dec.decode(frameData, frameSize, timestamp, isKeyframe)
                    } else {
                        streamClient?.releaseBuffer(frameData)
                    }
                }

                // Wire up buffer release callback for buffer pooling
                // When decode completes, buffer is returned to StreamClient's pool
                videoDecoder?.onFrameDecoded = { buffer ->
                    streamClient?.releaseBuffer(buffer)
                }
                videoDecoder?.onKeyframeRequired = { force, reason ->
                    streamClient?.requestKeyframe(force = force, reason = reason)
                }

                // Latency measurement via ping/pong
                streamClient?.onLatencyMeasured = { rttMs ->
                    runOnUiThread {
                        binding.latencyText.text = String.format("%.1f ms", rttMs)
                    }
                }

                streamClient?.onConnectionStatus = { connected ->
                    runOnUiThread {
                        // Update connection state flag
                        isConnected = connected
                        syncKeyboardUi(connected)
                        reviewPrompter.onConnectionChanged(connected)

                        if (connected) {
                            lastAutoFailureToastMs = 0L
                            updateStatus("Connected - Streaming active")
                        } else {
                            updateStatus("Disconnected")
                        }

                        binding.connectButton.isEnabled = !connected
                        binding.disconnectButton.isEnabled = connected

                        // Update status indicator color
                        binding.statusIndicator.setBackgroundResource(
                            if (connected) {
                                android.R.color.holo_green_light
                            } else {
                                android.R.color.holo_red_light
                            },
                        )

                        if (connected) {
                            // Start periodic ping for latency measurement
                            startPingTimer()

                            // Stop checklist updates when connected (prevents socket conflicts)
                            stopChecklistUpdates()

                            // Enter fullscreen mode when connected
                            enableFullscreenMode()

                            binding.settingsPanel.visibility = View.GONE
                            applySettingsButtonVisibility()
                            restoreSettingsButtonPosition()
                            updateOverlayVisibility(prefs.showStatsOverlay)
                        } else {
                            // Stop ping timer
                            stopPingTimer()
                            stopAudioPlayback()
                            macTabController?.clear()

                            // Exit fullscreen mode when disconnected
                            disableFullscreenMode()

                            // Reset to follow device sensor when disconnected
                            resetOrientationToSensor()

                            binding.settingsPanel.visibility = View.VISIBLE
                            binding.settingsButton.visibility = View.GONE
                            binding.statusBar.visibility = View.GONE

                            // Restart checklist updates immediately
                            log("📋 Restarting checklist updates")
                            startChecklistUpdates()
                        }
                    }
                }

                streamClient?.onCodecSelected = { isHevc -> onStreamCodecSelected(isHevc) }
                streamClient?.onAudioFrame = { pcm, timestampNs -> handleAudioFrame(pcm, timestampNs) }
                streamClient?.onCapsLockStateChanged = { enabled ->
                    runOnUiThread { binding.macKeyboardView.setMacCapsLock(enabled) }
                }
                streamClient?.onMacStatusJson = { json ->
                    MacStatusWire.parse(json)?.wake?.let { wake ->
                        prefs.wakeToken = wake.token
                        prefs.wakePort = wake.port
                    }
                    macTabController?.update(json)
                }
                streamClient?.onConnectionFailed = { e ->
                    if (autoConnectInProgress) {
                        mainDiag("auto-connect retry — ${e.message ?: "connection failed"}")
                        notifyAutoConnectFailure()
                    } else {
                        handleConnectFailure(e, port)
                    }
                }

                streamClient?.onDesktopSize = { w, h ->
                    desktopWidth = w
                    desktopHeight = h
                    runOnUiThread { updateResolutionOverlay() }
                }

                streamClient?.onDisplaySize = { width, height, rotation, flipHorizontal, flipVertical, dynamic ->
                    mainDiag(
                        "onDisplaySize: ${width}x$height @ $rotation°" +
                            ", h=$flipHorizontal, v=$flipVertical, dynamic=$dynamic",
                    )
                    warnIfAvcOnlyWithoutNegotiation()
                    displayWidth = width
                    displayHeight = height
                    displayRotation = rotation
                    displayFlipHorizontal = flipHorizontal
                    displayFlipVertical = flipVertical
                    hostDynamicOrientation = dynamic && prefs.dynamicOrientation

                    runOnUiThread {
                        setVideoAspect(width, height)
                        updateResolutionOverlay()
                        applyRotation(rotation, flipHorizontal, flipVertical, hostDynamicOrientation)
                        initializeDecoderForCurrentSurface()
                        if (hostDynamicOrientation) reportCurrentOrientation(delayMs = 250)
                    }
                    log("Display: ${width}x$height @ $rotation°")
                }

                streamClient?.onStats = { fps, mbps ->
                    runOnUiThread {
                        binding.fpsText.text = String.format("%.1f", fps)
                        binding.bitrateText.text = String.format("%.1f Mbps", mbps)
                    }
                }

                streamClient?.connect()
            } catch (e: Exception) {
                // Defensive: StreamClient normally reports through
                // onConnectionFailed. Keep direct failures visible either way.
                if (autoConnectInProgress) {
                    notifyAutoConnectFailure()
                } else {
                    handleConnectFailure(e, port)
                }
            }
        }
    }

    /** The player is created lazily: a screen-only Mac never sends audio. */
    private fun handleAudioFrame(
        pcm: ByteArray,
        timestampNs: Long,
    ) {
        val player =
            audioPlayer ?: AudioPlayer(lifecycleScope) { message ->
                mainDiag("Audio playback: $message")
            }.also { audioPlayer = it }
        player.start()
        player.enqueue(pcm, timestampNs)
    }

    private fun stopAudioPlayback() {
        audioPlayer?.stop()
        audioPlayer = null
    }

    private fun disconnect() {
        stopPingTimer()
        syncKeyboardUi(false)
        stopAudioPlayback()
        orientationReportJob?.cancel()
        streamClient?.disconnect()
        // Reset display config so next connect defers decoder init until config arrives
        displayWidth = 0
        displayHeight = 0
        desktopWidth = 0
        desktopHeight = 0
        displayFlipHorizontal = false
        displayFlipVertical = false
        runOnUiThread {
            clearVideoAspect()
            binding.textureView.visibility = View.GONE
            applyTextureTransform()
        }
        log("Disconnected")
    }

    private fun startPingTimer() {
        stopPingTimer()
        pingJob =
            lifecycleScope.launch(Dispatchers.IO) {
                while (true) {
                    kotlinx.coroutines.delay(1000) // Ping every 1 second
                    streamClient?.sendPing()
                }
            }
    }

    private fun stopPingTimer() {
        pingJob?.cancel()
        pingJob = null
    }

    private fun cleanup() {
        try {
            stopDemo()
            disconnect()
            videoDecoder?.release()
            videoDecoder = null
            currentTextureSurface?.release()
            currentTextureSurface = null

            // Release wake lock safely
            try {
                if (wakeLock?.isHeld == true) {
                    wakeLock?.release()
                }
            } catch (e: Exception) {
                // Ignore wake lock release errors
            }
            wakeLock = null
            log("🎮 Performance mode DISABLED")
        } catch (e: Exception) {
            log("⚠️ Cleanup error: ${e.message}")
        }
    }

    private fun handleTouch(
        view: View,
        event: MotionEvent,
    ) {
        val rawX = event.x / view.width.toFloat()
        val rawY = event.y / view.height.toFloat()
        val x = if (displayFlipHorizontal) 1f - rawX else rawX
        val y = if (displayFlipVertical) 1f - rawY else rawY
        val pointerCount = event.pointerCount.coerceAtMost(2)

        var x2 = 0f
        var y2 = 0f
        if (pointerCount >= 2) {
            val rawX2 = event.getX(1) / view.width.toFloat()
            val rawY2 = event.getY(1) / view.height.toFloat()
            x2 = if (displayFlipHorizontal) 1f - rawX2 else rawX2
            y2 = if (displayFlipVertical) 1f - rawY2 else rawY2
        }

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                inputPredictor.reset()
                inputPredictor.addSample(x, y)
                streamClient?.sendTouch(x, y, 0, pointerCount, x2, y2)
            }

            MotionEvent.ACTION_POINTER_DOWN -> {
                streamClient?.sendTouch(x, y, 0, pointerCount, x2, y2)
            }

            MotionEvent.ACTION_MOVE -> {
                if (pointerCount == 1) {
                    inputPredictor.addSample(x, y)
                    val (px, py) = inputPredictor.predictPosition(12f)
                    streamClient?.sendTouch(px, py, 1, 1)
                } else {
                    streamClient?.sendTouch(x, y, 1, pointerCount, x2, y2)
                }
            }

            MotionEvent.ACTION_UP -> {
                inputPredictor.reset()
                streamClient?.sendTouch(x, y, 2, 1)
            }

            MotionEvent.ACTION_POINTER_UP -> {
                streamClient?.sendTouch(x, y, 2, pointerCount, x2, y2)
            }

            MotionEvent.ACTION_CANCEL -> {
                inputPredictor.reset()
                streamClient?.sendTouch(x, y, 2, 1)
            }
        }
    }

    private fun applyRotation(
        rotation: Int,
        flipHorizontal: Boolean,
        flipVertical: Boolean,
        dynamic: Boolean = false,
    ) {
        // In dynamic mode the tablet is the sensor source: let the system
        // rotate the activity and report it back (wire type 19). The Mac's
        // rotation still shapes its virtual display but must not lock us here.
        requestedOrientation =
            if (dynamic) {
                ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
            } else {
                when (rotation) {
                    90 -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                    180 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
                    270 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT
                    else -> ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                }
            }

        binding.surfaceView.rotation = 0f
        binding.surfaceView.visibility = View.VISIBLE
        binding.textureView.visibility = if (flipHorizontal || flipVertical) View.VISIBLE else View.GONE
        applyTextureTransform()

        log(
            "🔄 Orientation: ${when (rotation) {
                90 -> "Portrait"
                180 -> "Landscape (flipped)"
                270 -> "Portrait (flipped)"
                else -> "Landscape"
            }}${if (flipHorizontal || flipVertical) " mirrored" else ""}${if (dynamic) " · follows tablet" else ""}",
        )
    }

    private fun applyTextureTransform() {
        val view = binding.textureView
        val matrix = Matrix()
        val centerX = view.width / 2f
        val centerY = view.height / 2f
        matrix.postScale(
            if (displayFlipHorizontal) -1f else 1f,
            if (displayFlipVertical) -1f else 1f,
            centerX,
            centerY,
        )
        view.setTransform(matrix)
    }

    /**
     * The activity keeps configChanges in the manifest, so a physical turn
     * arrives here instead of recreating the stream. In dynamic mode report it
     * to the Mac, debounced, so one turn becomes one server restart.
     */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // The stream re-letterboxes on rotation; keep the floating keyboard
        // button inside the new bounds instead of letting it sit off-screen.
        if (::keyboardBridge.isInitialized) {
            restoreKeyboardButtonPosition()
            restoreModifierRowPosition()
            restorePhysicalKeyboardPosition()
        }
        if (hostDynamicOrientation && isConnected) {
            reportCurrentOrientation(delayMs = 800)
        }
    }

    /** Send the current physical shape to the Mac as 0/1/2/3 × 90°. */
    private fun reportCurrentOrientation(delayMs: Long = 0) {
        orientationReportJob?.cancel()
        orientationReportJob =
            lifecycleScope.launch {
                if (delayMs > 0) delay(delayMs)
                if (!isConnected || !hostDynamicOrientation) return@launch
                val steps = currentMacRotation() / 90
                mainDiag("Reporting physical orientation: ${steps * 90}°")
                streamClient?.sendOrientation(steps)
            }
    }

    /**
     * The Mac only needs to know which side is long: 0/180 keep landscape,
     * 90/270 swap to portrait. Use the live surface aspect, not the panel's
     * reported "natural" size — HyperOS reports the current orientation there,
     * which made a landscape tablet ask the Mac for a portrait display.
     */
    private fun currentMacRotation(): Int {
        val metrics = resources.displayMetrics
        return if (metrics.widthPixels >= metrics.heightPixels) 0 else 90
    }

    /**
     * Reset orientation to follow device sensor (when disconnected)
     */
    private fun resetOrientationToSensor() {
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
    }

    private fun log(message: String) {
        runOnUiThread {
            val current = binding.logText.text.toString()
            val lines = current.split("\n").takeLast(5)
            binding.logText.text = (lines + message).joinToString("\n")
        }
    }

    override fun onResume() {
        super.onResume()
        updateUsbConnectVisibility()
        // Only nudge about updates while idle — never over a live stream or the demo.
        if (!isStreamingUi) appUpdater.checkForUpdate()
    }

    override fun onDestroy() {
        super.onDestroy()
        stopChecklistUpdates()
        autoConnectJob?.cancel()
        autoConnectInProgress = false
        cleanup()
    }

    // ==================== Connection Checklist ====================

    private fun startChecklistUpdates() {
        // Stop any existing runnable first to prevent duplicates
        checklistRunnable?.let {
            checklistHandler.removeCallbacks(it)
        }

        // With auto-reconnect on, the retry loop already knows the server
        // state. A separate socket probe would steal the Mac's single client
        // slot and knock the real session offline every two seconds.
        if (prefs.autoReconnect) {
            checklistRunnable = null
            // Populate the real device checks once, but skip the socket probe
            // inside updateChecklist() (it must never steal the stream slot).
            updateChecklist()
            return
        }

        checklistRunnable =
            object : Runnable {
                override fun run() {
                    updateChecklist()
                    checklistHandler.postDelayed(this, 2000) // Update every 2 seconds
                }
            }
        checklistHandler.post(checklistRunnable!!)
    }

    private fun stopChecklistUpdates() {
        checklistRunnable?.let {
            checklistHandler.removeCallbacks(it)
            checklistRunnable = null
        }
    }

    private fun updateChecklist() {
        // Skip if connected (to prevent socket conflicts)
        if (isConnected) return

        // Check Developer Mode (if we can run this app with USB debugging, dev mode is enabled)
        val isDeveloperModeEnabled =
            Settings.Secure.getInt(
                contentResolver,
                Settings.Global.DEVELOPMENT_SETTINGS_ENABLED,
                0,
            ) == 1
        updateChecklistItem(binding.checkDeveloperMode, isDeveloperModeEnabled)

        // Check USB Debugging (ADB enabled)
        val isAdbEnabled =
            Settings.Secure.getInt(
                contentResolver,
                Settings.Global.ADB_ENABLED,
                0,
            ) == 1
        updateChecklistItem(binding.checkUsbDebugging, isAdbEnabled)

        // Check USB connected (check if any USB device is connected)
        val usbManager = getSystemService(Context.USB_SERVICE) as UsbManager
        val isUsbConnected = usbManager.deviceList.isNotEmpty() || isCharging()
        updateChecklistItem(binding.checkUsbConnected, isUsbConnected)

        // Check Mac Server. With auto-reconnect on, never open a probe socket:
        // adb reverse accepts it locally and it can replace the live stream.
        if (prefs.autoReconnect) {
            updateChecklistItem(binding.checkMacServer, isConnected)
            updateMainStatus(isConnected)
            return
        }

        lifecycleScope.launch(Dispatchers.IO) {
            // Double-check connection state before socket test
            if (isConnected) return@launch

            val port =
                binding.portInput.text
                    .toString()
                    .toIntOrNull() ?: 54321
            val isServerRunning = checkServerRunning("127.0.0.1", port)
            runOnUiThread {
                // Final check before updating UI
                if (isConnected) return@runOnUiThread

                updateChecklistItem(binding.checkMacServer, isServerRunning)

                // Update main status indicator based on all checklist items
                val allReady = isDeveloperModeEnabled && isAdbEnabled && isUsbConnected && isServerRunning
                updateMainStatus(allReady)
            }
        }
    }

    private fun updateMainStatus(allReady: Boolean) {
        binding.statusIndicator.setBackgroundResource(
            if (allReady) {
                R.drawable.status_indicator_green
            } else {
                R.drawable.status_indicator_red
            },
        )
        binding.statusText.text = if (allReady) "Ready to connect" else "Not ready to connect"
    }

    private fun updateChecklistItem(
        indicator: View,
        isOk: Boolean,
    ) {
        indicator.setBackgroundResource(
            if (isOk) {
                R.drawable.status_indicator_green
            } else {
                R.drawable.status_indicator_red
            },
        )
    }

    private fun isCharging(): Boolean {
        val intentFilter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val batteryStatus = registerReceiver(null, intentFilter)
        val status = batteryStatus?.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1) ?: -1
        return status == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
            status == android.os.BatteryManager.BATTERY_STATUS_FULL
    }

    /**
     * Check if Mac server is actually running (not just ADB reverse)
     *
     * Problem: When `adb reverse tcp:8888 tcp:8888` is active, ADB daemon listens on port 8888.
     * A simple socket connect will succeed to ADB daemon, not the actual Mac server.
     *
     * Solution: After connecting, try to read data with a short timeout.
     * Mac server sends display config (type=1) immediately upon connection.
     * ADB daemon doesn't send anything, so read will timeout → false.
     */
    private fun checkServerRunning(
        host: String,
        port: Int,
    ): Boolean {
        var socket: Socket? = null
        return try {
            socket = Socket()
            socket.connect(InetSocketAddress(host, port), 300) // 300ms connect timeout
            socket.soTimeout = 200 // 200ms read timeout

            // Try to read - Mac server sends display config immediately
            // ADB daemon doesn't send anything, so read will timeout
            val input = socket.getInputStream()
            val firstByte = input.read() // Blocks up to soTimeout

            // If we got data (>= 0), it's the real Mac server
            // -1 means EOF (connection closed), anything else is data
            firstByte >= 0
        } catch (e: Exception) {
            // Timeout, connection refused, or other error = server not running
            false
        } finally {
            try {
                socket?.close()
            } catch (e: Exception) {
                // ignore
            }
        }
    }
}
