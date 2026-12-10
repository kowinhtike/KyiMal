package com.sidescreen.app

import android.content.Context
import android.media.MediaFormat
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Process
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.io.IOException
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class StreamClient(
    private val host: String,
    private val port: Int,
    private val context: Context,
) {
    private var socket: Socket? = null
    private var inputStream: DataInputStream? = null
    private var outputStream: java.io.DataOutputStream? = null
    private var isConnected = false

    // Callback includes actual frame size (may differ from buffer.size due to pooling),
    // receive timestamp, and whether the frame can restart HEVC decoding.
    var onFrameReceived: ((ByteArray, Int, Long, Boolean) -> Unit)? = null
    var onConnectionStatus: ((Boolean) -> Unit)? = null

    /** width, height, rotation, flipH, flipV, dynamicOrientation. */
    var onDisplaySize: ((Int, Int, Int, Boolean, Boolean, Boolean) -> Unit)? = null

    /** Logical desktop size behind the stream. Display only; never size the decoder from it. */
    var onDesktopSize: ((Int, Int) -> Unit)? = null
    var onStats: ((Double, Double) -> Unit)? = null

    // / Fired when a connection attempt fails before it ever reaches the
    // / streaming state. Kept separate from [onConnectionStatus] so an
    // / auto-reconnect retry cannot trigger the full "disconnected" UI teardown
    // / (fullscreen exit, orientation reset, settings panel rebuild) every 3 s.
    var onConnectionFailed: ((Exception) -> Unit)? = null

    // / True once the Mac sent displayConfig (type 1). Before that, a socket
    // / close is just a failed attempt — often adb reverse accepting the local
    // / connection while the Mac server is not running at all.
    private var displayConfigReceived = false
    private var connectionReported = false
    private var streamingReported = false

    /** Interleaved Int16 stereo PCM at 48 kHz plus a nanosecond timestamp. */
    var onAudioFrame: ((ByteArray, Long) -> Unit)? = null

    /** Invoked when the server confirms the stream codec (true = HEVC). */
    var onCodecSelected: ((Boolean) -> Unit)? = null

    /** Raw type-23 JSON health snapshot, parsed by the Mac settings page. */
    var onMacStatusJson: ((String) -> Unit)? = null

    /** Type-30 mirror of the effective Caps Lock flag (Mac XOR virtual). */
    var onCapsLockStateChanged: ((Boolean) -> Unit)? = null

    /** Stream codec for sync-frame parsing. HEVC unless the server says otherwise. */
    @Volatile var streamCodecIsHevc = true
        private set

    /** True once a MESSAGE_CODEC_SELECTED arrived — distinguishes new Macs from old. */
    @Volatile var codecNegotiated = false
        private set

    private var bytesReceived = 0L
    private var framesReceived = 0L
    private var diagFrameCount = 0L
    private var lastStatsTime = System.currentTimeMillis()
    private val keyframeRequestLock = Any()

    /** All client→server frames share one socket; writes must not interleave. */
    private val outputLock = Any()
    private var lastKeyframeRequestNs = 0L
    private var lastKeyframeReceivedNs = 0L

    // Buffer pooling to reduce GC pressure from per-frame allocations
    // At 60fps with ~100KB frames, this prevents ~6MB/s of allocations
    private val bufferPool = ArrayDeque<ByteArray>(8)
    private val poolLock = Any()

    /**
     * Acquire a buffer from pool or allocate new one if needed
     * @param minSize Minimum size required for the buffer
     */
    private fun acquireBuffer(minSize: Int): ByteArray {
        synchronized(poolLock) {
            val iterator = bufferPool.iterator()
            while (iterator.hasNext()) {
                val buffer = iterator.next()
                if (buffer.size >= minSize) {
                    iterator.remove()
                    return buffer
                }
            }
        }
        // No suitable buffer found, allocate new one
        return ByteArray(minSize)
    }

    /**
     * Release a buffer back to the pool for reuse
     * Called after decode completes via onFrameDecoded callback
     */
    fun releaseBuffer(buffer: ByteArray) {
        synchronized(poolLock) {
            // Keep pool size limited to prevent memory bloat
            if (bufferPool.size < 8) {
                bufferPool.addLast(buffer)
            }
            // If pool is full, let buffer be GC'd
        }
    }

    // High-priority thread for touch events to minimize latency
    // Use THREAD_PRIORITY_DISPLAY instead of URGENT_DISPLAY to avoid starving system processes
    private val touchExecutor =
        Executors.newSingleThreadExecutor { runnable ->
            Thread(
                {
                    // Use DISPLAY priority (less aggressive than URGENT_DISPLAY).
                    // ThreadFactory runs on the caller thread, so set Linux priority
                    // from inside the worker thread before processing touch writes.
                    try {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY)
                    } catch (_: Exception) {
                    }
                    runnable.run()
                },
                "TouchThread",
            ).apply {
                priority = Thread.MAX_PRIORITY
            }
        }
    private val touchDispatcher = touchExecutor.asCoroutineDispatcher()
    private val touchScope = CoroutineScope(touchDispatcher)

    suspend fun connect() =
        withContext(Dispatchers.IO) {
            resetConnectionState()
            try {
                socket =
                    Socket(host, port).apply {
                        tcpNoDelay = true
                    }
                inputStream = DataInputStream(java.io.BufferedInputStream(socket?.getInputStream(), 65536))
                outputStream = java.io.DataOutputStream(socket?.getOutputStream())
                streamCodecIsHevc = true
                codecNegotiated = false
                prepareAdvertisements()
                advertiseAvcOnlyIfNeeded() // MUST precede type 8: type 8 can trigger the server's early protocol finish
                advertiseDecoderLimits() // Also before type 8, for the same reason
                advertiseDesktopGeometrySupport() // Likewise
                advertiseIdentity() // Likewise: the Mac picks this tablet's profile when type 8 lands
                advertiseFrameMetadataSupport()
                advertiseAudioSupport()
                advertiseMacStatusSupport()
                advertiseModifierSyncSupport()
                isConnected = true
                lastKeyframeReceivedNs = 0L
                synchronized(keyframeRequestLock) {
                    lastKeyframeRequestNs = 0L
                }

                diagLog("Connected to $host:$port — waiting for display config")
                receiveData()
            } catch (e: Exception) {
                Log.e(TAG, "❌ Connection error", e)
                // A failed *attempt* is not a dropped stream. Let the owner show
                // a lightweight toast instead of tearing the UI down each retry.
                if (onConnectionFailed != null) {
                    onConnectionFailed?.invoke(e)
                } else {
                    onConnectionStatus?.invoke(false)
                }
                cleanup()
            }
        }

    sealed class WirelessConnectError(msg: String) : Exception(msg) {
        object NetworkUnreachable : WirelessConnectError("Mac unreachable — check both on same WiFi")

        object TokenRejected : WirelessConnectError("Token rejected — re-pair required")

        object ProtocolError : WirelessConnectError("Connection error, please rescan QR")
    }

    /**
     * Code-pairing failures (issue #35). Kept OUT of [WirelessConnectError] on
     * purpose: these can only be thrown by [pairWithCode] and are handled in
     * the pairing dialog, so putting them in the shared sealed class would just
     * grow dead branches in every exhaustive `when` over connect errors.
     */
    sealed class PairingError(msg: String) : Exception(msg) {
        /** The Mac rejected the typed one-time code. */
        object CodeRejected : PairingError("Pairing code not accepted")

        /** The Mac runs a version that predates code pairing. */
        object HostTooOld : PairingError("Update Kyi Mal on the Mac to use code pairing")
    }

    data class PairingSuccess(val token: ByteArray, val macName: String)

    /**
     * Opens a TCP socket to host:port, bound to the active WiFi network. On some
     * Android setups (especially LG/Android 12), an app's default outbound socket
     * may take a route that silently drops LAN traffic; binding to the WIFI
     * Network explicitly avoids that.
     */
    private fun openWirelessSocket(): Socket {
        try {
            val sock = Socket()
            sock.tcpNoDelay = true
            val cm = context.getSystemService(ConnectivityManager::class.java)
            val wifiNetwork =
                cm.allNetworks.firstOrNull { net ->
                    val caps = cm.getNetworkCapabilities(net)
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true &&
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                }
            if (wifiNetwork != null) {
                Log.i(TAG, "openWirelessSocket: binding socket to WiFi network $wifiNetwork")
                wifiNetwork.bindSocket(sock)
            } else {
                Log.w(TAG, "openWirelessSocket: no WiFi network found, using default routing")
            }
            sock.connect(java.net.InetSocketAddress(host, port), 5000)
            return sock
        } catch (e: java.net.SocketTimeoutException) {
            Log.e(TAG, "openWirelessSocket: TCP connect timeout to $host:$port (5s)")
            throw WirelessConnectError.NetworkUnreachable
        } catch (e: IOException) {
            Log.e(TAG, "openWirelessSocket: TCP connect failed to $host:$port: ${e.javaClass.simpleName}: ${e.message}")
            throw WirelessConnectError.NetworkUnreachable
        }
    }

    private fun readFully(
        s: Socket,
        buf: ByteArray,
    ): Boolean {
        var read = 0
        try {
            while (read < buf.size) {
                val r = s.getInputStream().read(buf, read, buf.size - read)
                if (r <= 0) break
                read += r
            }
        } catch (e: IOException) {
            return false
        }
        return read == buf.size
    }

    /**
     * Code pairing (issue #35): send the typed one-time code, receive the real
     * 32-byte token + Mac name, then close. The caller stores the result and
     * reconnects through the normal [connectWireless] handshake.
     * Throws [WirelessConnectError] or [PairingError] on failure. `use {}`
     * guarantees the socket closes on every path, including coroutine
     * cancellation and unexpected exceptions.
     */
    suspend fun pairWithCode(
        code: String,
        deviceName: String,
    ): PairingSuccess =
        withContext(Dispatchers.IO) {
            Log.i(TAG, "pairWithCode: trying $host:$port (device=$deviceName)")
            openWirelessSocket().use { s ->
                // A silent listener (user typed the wrong port) must not hang
                // the dialog forever: bound every blocking read.
                s.soTimeout = PAIRING_READ_TIMEOUT_MS

                try {
                    s.getOutputStream().write(AuthHandshake.encodePairingRequest(code, deviceName))
                    s.getOutputStream().flush()
                } catch (e: IOException) {
                    throw WirelessConnectError.NetworkUnreachable
                }

                val header = ByteArray(5)
                if (!readFully(s, header)) {
                    throw WirelessConnectError.ProtocolError
                }
                val parsed =
                    AuthHandshake.parsePairingResponseHeader(header)
                        ?: throw WirelessConnectError.ProtocolError
                when (parsed) {
                    is AuthHandshake.PairingHeader.LegacyHost -> throw PairingError.HostTooOld
                    is AuthHandshake.PairingHeader.Pairing -> {
                        if (parsed.status != AuthHandshake.PairingStatus.OK) {
                            throw PairingError.CodeRejected
                        }
                    }
                }

                val token = ByteArray(32)
                val nameLenBuf = ByteArray(1)
                if (!readFully(s, token) || !readFully(s, nameLenBuf)) {
                    throw WirelessConnectError.ProtocolError
                }
                val nameLen = nameLenBuf[0].toInt() and 0xFF
                if (nameLen !in 1..64) {
                    throw WirelessConnectError.ProtocolError
                }
                val nameBuf = ByteArray(nameLen)
                if (!readFully(s, nameBuf)) {
                    throw WirelessConnectError.ProtocolError
                }
                val macName = String(nameBuf, Charsets.UTF_8)
                Log.i(TAG, "pairWithCode: token issued by $macName")
                PairingSuccess(token, macName)
            }
        }

    /**
     * Wireless connect: opens TCP, performs auth handshake, then resumes the existing receive loop on success.
     * Throws WirelessConnectError on any failure.
     */
    suspend fun connectWireless(
        token: ByteArray,
        deviceName: String,
    ) = withContext(Dispatchers.IO) {
        resetConnectionState()
        Log.i(TAG, "connectWireless: trying $host:$port (device=$deviceName, token bytes=${token.size})")

        val s = openWirelessSocket()
        Log.i(
            TAG,
            "connectWireless: TCP connected, sending handshake (${37 + deviceName.toByteArray().size} bytes)",
        )

        val request = AuthHandshake.encodeRequest(token, deviceName)
        try {
            s.getOutputStream().write(request)
            s.getOutputStream().flush()
        } catch (e: IOException) {
            try {
                s.close()
            } catch (_: IOException) {
            }
            throw WirelessConnectError.NetworkUnreachable
        }

        val responseBuf = ByteArray(5)
        var read = 0
        try {
            while (read < 5) {
                val r = s.getInputStream().read(responseBuf, read, 5 - read)
                if (r <= 0) break
                read += r
            }
        } catch (e: IOException) {
            try {
                s.close()
            } catch (_: IOException) {
            }
            throw WirelessConnectError.NetworkUnreachable
        }
        if (read != 5) {
            try {
                s.close()
            } catch (_: IOException) {
            }
            throw WirelessConnectError.ProtocolError
        }

        val status =
            AuthHandshake.parseResponse(responseBuf) ?: run {
                try {
                    s.close()
                } catch (_: IOException) {
                }
                throw WirelessConnectError.ProtocolError
            }
        Log.i(TAG, "connectWireless: handshake response status=$status")
        when (status) {
            AuthHandshake.ResponseStatus.OK -> {
                socket = s
                inputStream = DataInputStream(java.io.BufferedInputStream(s.getInputStream(), 65536))
                outputStream = java.io.DataOutputStream(s.getOutputStream())
                streamCodecIsHevc = true
                codecNegotiated = false
                prepareAdvertisements()
                advertiseAvcOnlyIfNeeded() // MUST precede type 8: type 8 can trigger the server's early protocol finish
                advertiseDecoderLimits() // Also before type 8, for the same reason
                advertiseDesktopGeometrySupport() // Likewise
                advertiseIdentity() // Likewise: the Mac picks this tablet's profile when type 8 lands
                advertiseFrameMetadataSupport()
                advertiseAudioSupport()
                advertiseMacStatusSupport()
                advertiseModifierSyncSupport()
                isConnected = true
                diagLog("Wireless connected to $host:$port — waiting for display config")
                receiveData()
            }
            AuthHandshake.ResponseStatus.INVALID_TOKEN -> {
                try {
                    s.close()
                } catch (_: IOException) {
                }
                throw WirelessConnectError.TokenRejected
            }
            else -> {
                try {
                    s.close()
                } catch (_: IOException) {
                }
                throw WirelessConnectError.ProtocolError
            }
        }
    }

    private fun advertiseDesktopGeometrySupport() {
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_SUPPORTS_DESKTOP_GEOMETRY)
            out.flush()
            diagLog("Advertised desktop-geometry support")
        }
    }

    private fun advertiseFrameMetadataSupport() {
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_SUPPORTS_FRAME_METADATA)
            out.flush()
            diagLog("Advertised frame metadata support")
        }
    }

    /** Payload-free opt-in. Old hosts log-and-ignore unknown type 20. */
    private fun advertiseAudioSupport() {
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_SUPPORTS_AUDIO)
            out.flush()
            diagLog("Advertised system-audio playback support")
        }
    }

    /** Payload-free opt-in for Mac health snapshots (type 22). */
    private fun advertiseMacStatusSupport() {
        outputStream?.let { out ->
            out.writeByte(MacStatusWire.CLIENT_SUPPORTS_MAC_STATUS)
            out.flush()
            diagLog("Advertised Mac health status support")
        }
    }

    /** Payload-free opt-in for the Mac's modifier flag mirror (type 29). */
    private fun advertiseModifierSyncSupport() {
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_SUPPORTS_MODIFIER_SYNC)
            out.flush()
            diagLog("Advertised Mac modifier sync support")
        }
    }

    /** Type 31: absolute Caps Lock state requested by the tablet, high-bit encoded. */
    fun sendCapsLockState(enabled: Boolean) {
        if (!isConnected || !displayConfigReceived) return
        // The payload is one high-bit byte, so even an old host that does not
        // know type 31 skips it harmlessly like type 19. No capability gate.
        // Use the writer queue: this is called from the UI thread, and writing
        // directly to the socket would throw NetworkOnMainThreadException.
        val packet =
            byteArrayOf(
                MESSAGE_CAPS_LOCK_STATE.toByte(),
                (0x80 or if (enabled) 1 else 0).toByte(),
            )
        sendKeyboardFrame(packet)
        diagLog("Requested Mac Caps Lock: $enabled")
    }

    /**
     * Type 18: who this tablet is, so the Mac can apply this tablet's own settings profile.
     * Before type 8, like every other capability message. Macs that predate the type skip it.
     */
    private fun advertiseIdentity() {
        val id = PreferencesManager(context).deviceId
        val name = WirelessTabController.defaultDeviceName(context)
        val payload = DeviceIdentityWire.encode(id, name) ?: return
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_IDENTITY)
            out.write(payload)
            out.flush()
            diagLog("Advertised identity $id ($name)")
        }
    }

    /** Panel and codec the current connection advertises; fixed once per connect so every message agrees. */
    private var panel: PanelGeometry? = null
    private var negotiationMime: String = MediaFormat.MIMETYPE_VIDEO_HEVC

    private fun prepareAdvertisements() {
        panel = PanelGeometry.ofDefaultDisplay(context)
        val fallback =
            if (CodecCapabilities.hasHevcDecoder) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        negotiationMime = panel?.let { CodecCapabilities.preferredStreamMime(it.width, it.height) } ?: fallback
    }

    private fun advertiseAvcOnlyIfNeeded() {
        if (negotiationMime != MediaFormat.MIMETYPE_VIDEO_AVC) return
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_AVC_ONLY)
            out.flush()
            val why =
                if (CodecCapabilities.hasHevcDecoder) {
                    "H.264 sustains a larger picture than HEVC on this device"
                } else {
                    "no HEVC decoder on this device"
                }
            diagLog("Advertised AVC-only ($why)")
        }
    }

    private fun advertiseDecoderLimits() {
        val mime = negotiationMime
        // Nominal limit only as a fallback: it ignores blocks-per-second, so on most devices it is
        // far too high to protect anything.
        val limit =
            panel?.let { CodecCapabilities.maxStreamSize(mime, it.width, it.height, CodecCapabilities.REFERENCE_FPS) }
                ?: CodecCapabilities.nominalMaxDecodeSize(mime)
                ?: return
        val (maxW, maxH) = limit
        if (maxW < 256 || maxH < 256) return
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_DECODER_LIMITS)
            out.write(DecoderLimitWire.encodeSize(maxW, maxH))
            out.flush()
            val fps = CodecCapabilities.REFERENCE_FPS
            diagLog("Advertised stream limit ${maxW}x$maxH at $fps fps for $mime (panel=$panel)")
        }
        advertiseDecoderLimitTable(mime)
    }

    /**
     * Type 14: the sustainable size at each CodecCapabilities.TABLE_FPS rate, so the Mac can use
     * the figure for the rate it actually streams at instead of scaling the 60 fps one (issue
     * #78). Sent after type 11, which stays for Macs that predate this message and skip it.
     */
    private fun advertiseDecoderLimitTable(mime: String) {
        val p = panel ?: return
        val table = CodecCapabilities.streamLimitTable(mime, p.width, p.height) ?: return
        if (table.any { (w, h) -> w < 256 || h < 256 }) return
        outputStream?.let { out ->
            out.writeByte(MESSAGE_CLIENT_DECODER_LIMIT_TABLE)
            out.write(DecoderLimitWire.encodeTable(table))
            out.flush()
            val desc =
                CodecCapabilities.TABLE_FPS.zip(table).joinToString {
                        (fps, size) ->
                    "${fps}fps=${size.first}x${size.second}"
                }
            diagLog("Advertised stream limit table $desc for $mime")
        }
    }

    private suspend fun receiveData() =
        withContext(Dispatchers.IO) {
            val input = inputStream ?: return@withContext

            try {
                while (isConnected) {
                    val type = input.readByte()

                    when (type.toInt()) {
                        MESSAGE_VIDEO_FRAME -> {
                            receiveVideoFrame(input, hasMetadata = false)
                        }

                        MESSAGE_VIDEO_FRAME_WITH_METADATA -> {
                            receiveVideoFrame(input, hasMetadata = true)
                        }

                        1 -> {
                            val width = input.readInt()
                            val height = input.readInt()
                            val transform = input.readInt()
                            val rotation = transform % 1000
                            val flags = transform / 1000
                            val flipHorizontal = flags and 1 == 1
                            val flipVertical = flags and 2 == 2
                            val dynamicOrientation = flags and 4 == 4
                            diagLog(
                                "Display config: ${width}x$height @ $rotation°" +
                                    ", h=$flipHorizontal, v=$flipVertical, dynamic=$dynamicOrientation",
                            )
                            displayConfigReceived = true
                            onDisplaySize?.invoke(
                                width,
                                height,
                                rotation,
                                flipHorizontal,
                                flipVertical,
                                dynamicOrientation,
                            )
                            if (!streamingReported) {
                                streamingReported = true
                                // Only now is there a usable stream. A bare TCP
                                // accept (adb reverse can do that with no Mac
                                // server) must not switch the app to fullscreen.
                                onConnectionStatus?.invoke(true)
                            }
                        }

                        5 -> { // Pong response — measure round-trip latency
                            val buf = ByteArray(8)
                            input.readFully(buf)
                            val sentTime = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN).long
                            val rtt = (System.nanoTime() - sentTime) / 1_000_000.0 // ms
                            onLatencyMeasured?.invoke(rtt)
                        }

                        MESSAGE_DESKTOP_GEOMETRY -> {
                            val dw = input.readInt()
                            val dh = input.readInt()
                            diagLog("Desktop geometry: ${dw}x$dh")
                            onDesktopSize?.invoke(dw, dh)
                        }

                        MESSAGE_CODEC_SELECTED -> {
                            val codecId = input.readByte().toInt()
                            streamCodecIsHevc = codecId == 0
                            codecNegotiated = true
                            diagLog("Server selected codec: ${if (streamCodecIsHevc) "HEVC" else "H.264"}")
                            onCodecSelected?.invoke(streamCodecIsHevc)
                        }

                        MESSAGE_AUDIO_FRAME -> {
                            val size = input.readInt()
                            if (size <= 0 || size > 1_000_000) {
                                Log.e(TAG, "Bad audio frame size: $size — disconnecting")
                                break
                            }
                            val timestampNs = input.readLong()
                            val pcm = ByteArray(size)
                            input.readFully(pcm)
                            onAudioFrame?.invoke(pcm, timestampNs)
                        }

                        MacStatusWire.MAC_STATUS_SNAPSHOT -> {
                            val size = input.readInt()
                            if (size <= 0 || size > 1_000_000) {
                                Log.e(TAG, "Bad Mac status size: $size — disconnecting")
                                break
                            }
                            val jsonBytes = ByteArray(size)
                            input.readFully(jsonBytes)
                            onMacStatusJson?.invoke(String(jsonBytes, Charsets.UTF_8))
                        }

                        MESSAGE_MODIFIER_STATE -> {
                            val capsOn = input.readByte().toInt() != 0
                            onCapsLockStateChanged?.invoke(capsOn)
                        }

                        else -> {
                            Log.e(
                                TAG,
                                "Unknown message type: ${type.toInt()}, stream may be misaligned — disconnecting",
                            )
                            break
                        }
                    }
                }
            } catch (e: IOException) {
                if (isConnected) {
                    Log.e(TAG, "❌ Read error", e)
                }
            } finally {
                cleanup()
                reportConnectionEnd(natural = true)
            }
        }

    fun sendTouch(
        x: Float,
        y: Float,
        action: Int,
        pointerCount: Int = 1,
        x2: Float = 0f,
        y2: Float = 0f,
    ) {
        if (!isConnected) return

        touchScope.launch {
            try {
                synchronized(outputLock) {
                    socket?.getOutputStream()?.let { out ->
                        val count = pointerCount.coerceIn(1, 2)
                        val size = 6 + count * 8 // 1 type + 1 count + N*(4x+4y) + 4 action
                        val buffer = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
                        buffer.put(2.toByte())
                        buffer.put(count.toByte())
                        buffer.putFloat(x)
                        buffer.putFloat(y)
                        if (count == 2) {
                            buffer.putFloat(x2)
                            buffer.putFloat(y2)
                        }
                        buffer.putInt(action)
                        out.write(buffer.array())
                        out.flush()
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    // Callback for latency measurement (round-trip ping/pong)
    var onLatencyMeasured: ((Double) -> Unit)? = null

    /**
     * Ask the host to send an IDR/sync frame.
     *
     * Non-forced requests are rate-limited here so all callers share the same
     * backpressure guard. Forced requests are reserved for startup and hard
     * decoder recovery paths where waiting for the throttle would leave the
     * client black or unsynchronized.
     */
    fun requestKeyframe(
        force: Boolean = false,
        reason: String = "client request",
    ) {
        if (!isConnected) return
        val now = System.nanoTime()
        val shouldSend =
            synchronized(keyframeRequestLock) {
                if (!force &&
                    lastKeyframeRequestNs > 0L &&
                    now - lastKeyframeRequestNs < KEYFRAME_REQUEST_INTERVAL_NS
                ) {
                    false
                } else {
                    lastKeyframeRequestNs = now
                    true
                }
            }
        if (!shouldSend) return

        val flags = if (force) KEYFRAME_REQUEST_FLAG_FORCE else 0
        diagLog("Requesting keyframe: reason=$reason, force=$force")
        touchScope.launch {
            try {
                synchronized(outputLock) {
                    outputStream?.let { out ->
                        out.write(byteArrayOf(MESSAGE_KEYFRAME_REQUEST.toByte(), flags.toByte()))
                        out.flush()
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Type 19: tell the Mac the tablet was physically turned. [steps] is the
     * rotation in 90° steps (0..3). The payload's high bit lets older hosts
     * skip it byte-by-byte, like types 11/14/18.
     */
    fun sendOrientation(steps: Int) {
        if (!isConnected) return
        val payload = (0x80 or (steps and 0x03)).toByte()
        touchScope.launch {
            try {
                synchronized(outputLock) {
                    outputStream?.let { out ->
                        out.write(byteArrayOf(MESSAGE_CLIENT_ORIENTATION_CHANGED.toByte(), payload))
                        out.flush()
                    }
                }
                diagLog("Reported tablet orientation: ${(steps and 0x03) * 90}°")
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Type 24: ask the Mac to install the one-command headless rescue setup.
     * Only sent on a live, display-configured stream, so it cannot hit an old
     * listener or a half-open `adb reverse` socket.
     */
    fun sendHeadlessRescueCommand() {
        if (!isConnected || !displayConfigReceived) return
        val packet = MacStatusWire.encodeHeadlessRescueCommand()
        touchScope.launch {
            try {
                outputStream?.let { out ->
                    out.write(packet)
                    out.flush()
                }
                diagLog("Sent headless rescue command")
            } catch (e: Exception) {
                Log.e(TAG, "Could not send headless rescue command", e)
            }
        }
    }

    /** Type 25: send the edited Mac settings back to the host. */
    fun sendMacSettings(settings: MacStatusWire.MacSettings) {
        if (!isConnected || !displayConfigReceived) return
        val packet = MacStatusWire.encodeMacSettingsCommand(settings)
        touchScope.launch {
            try {
                outputStream?.let { out ->
                    out.write(packet)
                    out.flush()
                }
                diagLog("Sent Mac settings command")
            } catch (e: Exception) {
                Log.e(TAG, "Could not send Mac settings command", e)
            }
        }
    }

    /** Type 26: ask the already-running Mac app to start its server. */
    fun sendStartServerCommand() {
        if (!isConnected || !displayConfigReceived) return
        val packet = MacStatusWire.encodeStartServerCommand()
        touchScope.launch {
            try {
                outputStream?.let { out ->
                    out.write(packet)
                    out.flush()
                }
                diagLog("Sent start-server command")
            } catch (e: Exception) {
                Log.e(TAG, "Could not send start-server command", e)
            }
        }
    }

    /**
     * Send a ping to measure round-trip latency through the USB connection
     */
    fun sendPing() {
        if (!isConnected) return
        touchScope.launch {
            try {
                synchronized(outputLock) {
                    socket?.getOutputStream()?.let { out ->
                        val buffer = ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN)
                        buffer.put(4.toByte()) // Type 4: ping
                        buffer.putLong(System.nanoTime())
                        out.write(buffer.array())
                        out.flush()
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Type 27: replace [deleteBefore] graphemes before the Mac cursor with
     * [text]. Text is never logged — password fields can be the target.
     */
    fun sendKeyboardText(
        deleteBefore: Int,
        text: String,
    ) {
        if (!isConnected || !displayConfigReceived) return
        val packet = KeyboardInputWire.encodeText(deleteBefore, text) ?: return
        sendKeyboardFrame(packet)
    }

    /** Type 28: control key with optional modifier bitmask. */
    fun sendKeyboardKey(
        keyCode: Int,
        modifiers: Int = 0,
    ) {
        if (!isConnected || !displayConfigReceived) return
        val packet = KeyboardInputWire.encodeKey(keyCode, modifiers) ?: return
        sendKeyboardFrame(packet)
    }

    private fun sendKeyboardFrame(packet: ByteArray) {
        touchScope.launch {
            try {
                synchronized(outputLock) {
                    outputStream?.let { out ->
                        out.write(packet)
                        out.flush()
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun updateStats(bytes: Int) {
        bytesReceived += bytes
        framesReceived++

        val now = System.currentTimeMillis()
        val elapsed = now - lastStatsTime

        if (elapsed >= 1000) {
            val mbps = (bytesReceived * 8.0) / (elapsed / 1000.0) / 1_000_000
            val fps = (framesReceived * 1000.0) / elapsed
            onStats?.invoke(fps, mbps)

            bytesReceived = 0
            framesReceived = 0
            lastStatsTime = now
        }
    }

    private fun receiveVideoFrame(
        input: DataInputStream,
        hasMetadata: Boolean,
    ) {
        val frameSize = input.readInt()

        if (frameSize <= 0 || frameSize > MAX_FRAME_SIZE) {
            throw IOException("Invalid frame size: $frameSize")
        }

        var isKeyframe = false
        if (hasMetadata) {
            val flags = input.readUnsignedByte()
            input.readLong() // Host capture timestamp; clocks are not comparable with Android.
            isKeyframe = (flags and FRAME_FLAG_KEYFRAME) != 0
        }

        val frameData = acquireBuffer(frameSize)
        input.readFully(frameData, 0, frameSize)

        if (!hasMetadata && !isKeyframe) {
            isKeyframe = isSyncFrame(frameData, frameSize, streamCodecIsHevc)
        }

        // Capture timestamp after full frame received for accurate age tracking.
        val receiveTimestamp = System.nanoTime()
        checkKeyframeFreshness(receiveTimestamp, isKeyframe)
        diagFrameCount++
        if (diagFrameCount == 1L) {
            diagLog(
                "First video frame: size=$frameSize, keyframe=$isKeyframe, " +
                    "metadata=$hasMetadata, callback=${onFrameReceived != null}",
            )
        }
        if (diagFrameCount % 60L == 0L) {
            diagLog("Frames received: $diagFrameCount")
        }

        val callback = onFrameReceived
        if (callback != null) {
            callback.invoke(frameData, frameSize, receiveTimestamp, isKeyframe)
        } else {
            releaseBuffer(frameData)
        }
        updateStats(frameSize)
    }

    private fun checkKeyframeFreshness(
        receiveTimestamp: Long,
        isKeyframe: Boolean,
    ) {
        if (isKeyframe) {
            lastKeyframeReceivedNs = receiveTimestamp
            return
        }

        val lastKeyframeNs = lastKeyframeReceivedNs
        if (lastKeyframeNs <= 0L) return

        val keyframeAgeNs = receiveTimestamp - lastKeyframeNs
        if (keyframeAgeNs > KEYFRAME_STALE_INTERVAL_NS) {
            requestKeyframe(
                reason = "last keyframe ${keyframeAgeNs / 1_000_000L}ms ago",
            )
        }
    }

    fun disconnect() {
        isConnected = false
        cleanup()
        // Explicit user disconnect is always a real state change, even if the
        // Mac never sent displayConfig.
        reportConnectionEnd(natural = false)
        Log.d(TAG, "Disconnected")
    }

    private fun resetConnectionState() {
        displayConfigReceived = false
        connectionReported = false
        streamingReported = false
    }

    /**
     * A socket that closes before displayConfig never became a usable stream.
     * Report it as a failed attempt so the owner can show a toast and keep the
     * home UI intact; only a real streaming session reports disconnected.
     */
    private fun reportConnectionEnd(
        natural: Boolean,
        error: Exception? = null,
    ) {
        if (connectionReported) return
        connectionReported = true
        isConnected = false
        if (!natural || displayConfigReceived) {
            onConnectionStatus?.invoke(false)
        } else {
            onConnectionFailed?.invoke(
                error ?: IOException("Connection closed before display config arrived"),
            )
        }
    }

    private fun cleanup() {
        try {
            outputStream?.close()
            inputStream?.close()
            socket?.close()

            // Properly shutdown executor with timeout to prevent orphaned threads
            touchExecutor.shutdown()
            try {
                if (!touchExecutor.awaitTermination(500, TimeUnit.MILLISECONDS)) {
                    touchExecutor.shutdownNow()
                    // Wait a bit more for forced shutdown
                    touchExecutor.awaitTermination(200, TimeUnit.MILLISECONDS)
                }
            } catch (e: InterruptedException) {
                touchExecutor.shutdownNow()
                Thread.currentThread().interrupt()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error during cleanup", e)
        }
        outputStream = null
        inputStream = null
        socket = null
    }

    private fun diagLog(msg: String) = DiagLog.log("SC", msg)

    companion object {
        private const val TAG = "StreamClient"

        // Only a desync guard — acquireBuffer allocates the real frame size, so a generous bound
        // costs nothing. Must clear a keyframe at panel resolution and the highest offered bitrate.
        private const val MAX_FRAME_SIZE = 32 * 1024 * 1024 // 32MB
        private const val PAIRING_READ_TIMEOUT_MS = 10_000
        private const val KEYFRAME_REQUEST_INTERVAL_NS = 500_000_000L
        private const val KEYFRAME_STALE_INTERVAL_NS = 1_500_000_000L
        private const val MESSAGE_VIDEO_FRAME = 0
        private const val MESSAGE_VIDEO_FRAME_WITH_METADATA = 6
        private const val MESSAGE_KEYFRAME_REQUEST = 7
        private const val MESSAGE_CLIENT_SUPPORTS_FRAME_METADATA = 8
        private const val MESSAGE_CLIENT_AVC_ONLY = 9
        private const val MESSAGE_CODEC_SELECTED = 10
        private const val MESSAGE_CLIENT_DECODER_LIMITS = 11
        private const val MESSAGE_CLIENT_SUPPORTS_DESKTOP_GEOMETRY = 12
        private const val MESSAGE_DESKTOP_GEOMETRY = 13
        private const val MESSAGE_CLIENT_DECODER_LIMIT_TABLE = 14
        private const val MESSAGE_CLIENT_IDENTITY = 18 // 15–17 reserved
        private const val MESSAGE_CLIENT_ORIENTATION_CHANGED = 19
        private const val MESSAGE_CLIENT_SUPPORTS_AUDIO = 20
        private const val MESSAGE_AUDIO_FRAME = 21

        // 22–28 are the Mac status, settings, wake and keyboard messages.
        private const val MESSAGE_CLIENT_SUPPORTS_MODIFIER_SYNC = 29
        private const val MESSAGE_MODIFIER_STATE = 30
        private const val MESSAGE_CAPS_LOCK_STATE = 31
        private const val FRAME_FLAG_KEYFRAME = 1
        private const val KEYFRAME_REQUEST_FLAG_FORCE = 1

        /**
         * Codec-aware sync-frame (keyframe) detection on the legacy
         * MESSAGE_VIDEO_FRAME path. HEVC: IRAP NAL types 16..21 from
         * (header and 0x7E) shr 1. H.264: IDR slice, (header and 0x1F) == 5.
         * Internal (not private) so unit tests can exercise both branches.
         */
        internal fun isSyncFrame(
            data: ByteArray,
            size: Int,
            isHevc: Boolean,
        ): Boolean {
            var i = 0
            while (i + 5 < size) {
                var start = -1
                var startCodeLength = 0

                while (i + 3 < size) {
                    if (data[i] == 0.toByte() && data[i + 1] == 0.toByte()) {
                        if (data[i + 2] == 1.toByte()) {
                            start = i
                            startCodeLength = 3
                            break
                        }
                        if (i + 3 < size && data[i + 2] == 0.toByte() && data[i + 3] == 1.toByte()) {
                            start = i
                            startCodeLength = 4
                            break
                        }
                    }
                    i++
                }

                if (start < 0) return false

                val nalStart = start + startCodeLength
                if (nalStart + 1 >= size) return false

                val header = data[nalStart].toInt()
                val isSync =
                    if (isHevc) {
                        ((header and 0x7E) shr 1) in 16..21
                    } else {
                        (header and 0x1F) == 5
                    }
                if (isSync) {
                    return true
                }

                i = nalStart + 2
            }
            return false
        }
    }
}
