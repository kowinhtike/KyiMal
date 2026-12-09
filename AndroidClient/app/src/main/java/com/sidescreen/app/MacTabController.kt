package com.sidescreen.app

import android.view.View
import android.widget.TextView
import com.google.android.material.button.MaterialButton
import com.google.android.material.button.MaterialButtonToggleGroup

/**
 * The "Mac" page of the tablet settings panel. It is read-only health plus
 * one rescue command: everything remains driven from the Mac side so a
 * screenless Mac only has to launch the app.
 */
class MacTabController(
    private val view: View,
    private val onRescueRequested: () -> Unit,
) {
    private val pageToggle: MaterialButtonToggleGroup = view.findViewById(R.id.macPageToggle)
    private val thisDeviceContent: View = view.findViewById(R.id.thisDeviceContent)
    private val macContent: View = view.findViewById(R.id.macContent)
    private val summary: TextView = view.findViewById(R.id.macStatusSummary)
    private val details: TextView = view.findViewById(R.id.macStatusDetails)
    private val refreshButton: MaterialButton = view.findViewById(R.id.macRefreshButton)
    private val rescueButton: MaterialButton = view.findViewById(R.id.macRescueButton)

    private var snapshot: MacStatusWire.Snapshot? = null

    init {
        pageToggle.check(R.id.macTabThisDevice)
        pageToggle.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val macPage = checkedId == R.id.macTabMac
            thisDeviceContent.visibility = if (macPage) View.GONE else View.VISIBLE
            macContent.visibility = if (macPage) View.VISIBLE else View.GONE
            if (macPage) render()
        }
        refreshButton.setOnClickListener { render() }
        rescueButton.setOnClickListener { onRescueRequested() }
        render()
    }

    /** Called from the stream receive loop; always marshal onto the UI thread. */
    fun update(json: String) {
        val parsed = MacStatusWire.parse(json) ?: return
        view.post {
            snapshot = parsed
            render()
        }
    }

    fun clear() {
        view.post {
            snapshot = null
            render()
        }
    }

    private fun render() {
        val value = snapshot
        if (value == null) {
            summary.text = "Waiting for Mac health…"
            details.text =
                "Connect to the Mac, then open this page. Health updates every 3 seconds while connected."
            rescueButton.isEnabled = false
            return
        }

        rescueButton.isEnabled = true
        summary.text =
            when {
                !value.appRunning -> "Mac app is not running"
                !value.serverRunning -> "Mac app running · streaming stopped"
                !value.clientConnected -> "Streaming on port ${value.port} · waiting for tablet"
                else ->
                    "Connected · ${String.format("%.1f", value.fps)} fps · " +
                        "${String.format("%.0f", value.bitrateMbps)} Mbps"
            }

        val lines =
            listOf(
                "App: Kyi Mal running · launch at login ${yesNo(value.launchAtLogin)}",
                "Permissions: screen recording ${ready(value.screenRecording)} · accessibility ${ready(value.accessibility)}",
                "Server: ${if (value.serverRunning) "running" else "stopped"} · listening ${yesNo(value.listening)} · ${value.mode} port ${value.port}",
                "USB bridge: adb ${ready(value.adbInstalled)} · device ${ready(value.usbDeviceConnected)} · reverse ${ready(value.adbReverseConfigured)}",
                "Tablet: ${if (value.clientConnected) "connected" else "not connected"}${value.clientName?.let { " ($it)" } ?: ""} · status ${yesNo(value.statusCapable)} · audio ${yesNo(value.audioCapable)}",
                "Display: ${value.width}x${value.height} @ ${value.rotation}° · follows tablet ${yesNo(value.dynamicOrientation)} · ${value.preset}",
                "Layout: tablet as main ${yesNo(value.tabletAsMain)}",
                "Pipeline: ${value.captureMethod} · ${String.format("%.1f", value.fps)} fps · ${String.format("%.0f", value.bitrateMbps)} Mbps · dropped ${value.droppedFrames}",
                "Audio: ${value.audioMode} · capture ${if (value.capturing) "on" else "off"} · Mac speakers ${if (value.outputMuted) "muted" else "audible"}",
            ).toMutableList()
        if (!value.lastError.isNullOrEmpty()) {
            lines += "Last error: ${value.lastError}"
        }
        if (value.updatedAt.isNotEmpty()) {
            lines += "Updated: ${value.updatedAt}"
        }
        details.text = lines.joinToString("\n")
    }

    private fun yesNo(value: Boolean) = if (value) "yes" else "no"

    private fun ready(value: Boolean) = if (value) "ready" else "missing"
}
