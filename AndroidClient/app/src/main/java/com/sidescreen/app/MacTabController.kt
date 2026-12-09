package com.sidescreen.app

import android.view.View
import android.widget.ArrayAdapter
import android.widget.Spinner
import android.widget.TextView
import com.google.android.material.button.MaterialButton
import com.google.android.material.button.MaterialButtonToggleGroup
import com.google.android.material.switchmaterial.SwitchMaterial

/**
 * The "Mac" page of the tablet settings panel: live health, one rescue
 * command, and a full remote editor for the settings that are safe to change
 * over the streaming connection. Port and pairing tokens are intentionally
 * excluded — changing them would drop the session carrying the command.
 */
class MacTabController(
    private val view: View,
    private val onRescueRequested: () -> Unit,
    private val onSettingsRequested: (MacStatusWire.MacSettings) -> Unit,
) {
    private val pageToggle: MaterialButtonToggleGroup = view.findViewById(R.id.macPageToggle)
    private val thisDeviceContent: View = view.findViewById(R.id.thisDeviceContent)
    private val macContent: View = view.findViewById(R.id.macContent)
    private val summary: TextView = view.findViewById(R.id.macStatusSummary)
    private val details: TextView = view.findViewById(R.id.macStatusDetails)
    private val refreshButton: MaterialButton = view.findViewById(R.id.macRefreshButton)
    private val rescueButton: MaterialButton = view.findViewById(R.id.macRescueButton)

    private val presetSpinner: Spinner = view.findViewById(R.id.macPresetSpinner)
    private val resolutionSpinner: Spinner = view.findViewById(R.id.macResolutionSpinner)
    private val rotationSpinner: Spinner = view.findViewById(R.id.macRotationSpinner)
    private val refreshSpinner: Spinner = view.findViewById(R.id.macRefreshSpinner)
    private val bitrateSpinner: Spinner = view.findViewById(R.id.macBitrateSpinner)
    private val qualitySpinner: Spinner = view.findViewById(R.id.macQualitySpinner)
    private val audioSpinner: Spinner = view.findViewById(R.id.macAudioSpinner)
    private val startupSpinner: Spinner = view.findViewById(R.id.macStartupSpinner)

    private val autoStartSwitch: SwitchMaterial = view.findViewById(R.id.macAutoStartSwitch)
    private val dynamicSwitch: SwitchMaterial = view.findViewById(R.id.macDynamicSwitch)
    private val touchSwitch: SwitchMaterial = view.findViewById(R.id.macTouchSwitch)
    private val tabletMainSwitch: SwitchMaterial = view.findViewById(R.id.macTabletMainSwitch)
    private val mirrorSwitch: SwitchMaterial = view.findViewById(R.id.macMirrorSwitch)
    private val hiDpiSwitch: SwitchMaterial = view.findViewById(R.id.macHiDpiSwitch)
    private val gamingSwitch: SwitchMaterial = view.findViewById(R.id.macGamingSwitch)
    private val flipHSwitch: SwitchMaterial = view.findViewById(R.id.macFlipHSwitch)
    private val flipVSwitch: SwitchMaterial = view.findViewById(R.id.macFlipVSwitch)
    private val rememberSwitch: SwitchMaterial = view.findViewById(R.id.macRememberSwitch)

    private val settingsStatus: TextView = view.findViewById(R.id.macSettingsStatus)
    private val applySettingsButton: MaterialButton = view.findViewById(R.id.macApplySettingsButton)
    private val revertSettingsButton: MaterialButton = view.findViewById(R.id.macRevertSettingsButton)

    private val presetLabels = arrayOf("Sharp text", "Light", "Gaming", "Customize")
    private val presetValues = arrayOf("sharpText", "light", "gaming", "custom")
    private val rotationValues = arrayOf(0, 90, 180, 270)
    private val refreshValues = arrayOf(30, 60, 90, 120)
    private val bitrateValues = arrayOf(100, 300, 600, 1000, 2000, 5000)
    private val qualityValues = arrayOf("ultralow", "low", "medium", "high")
    private val qualityLabels = arrayOf("Ultra Low", "Low", "Medium", "High")
    private val audioValues = arrayOf("tabletOnly", "macOnly", "both")
    private val audioLabels = arrayOf("Tablet only", "Mac only", "Both")
    private val startupValues = arrayOf("usb", "wireless")
    private val startupLabels = arrayOf("USB", "Wireless")

    private val resolutionValues =
        mutableListOf(
            "1280x720", "1280x800", "1440x900", "1600x900",
            "1920x1080", "1920x1200", "2048x1536", "2560x1440",
            "2560x1600", "2732x2048",
        )

    private var snapshot: MacStatusWire.Snapshot? = null
    private var isBinding = false
    private var userEdited = false
    private var awaitingAck = false

    private val resolutionAdapter =
        ArrayAdapter(view.context, android.R.layout.simple_spinner_item, resolutionValues).apply {
            setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        }

    init {
        presetSpinner.adapter = simpleAdapter(presetLabels)
        resolutionSpinner.adapter = resolutionAdapter
        rotationSpinner.adapter = simpleAdapter(arrayOf("0°", "90°", "180°", "270°"))
        refreshSpinner.adapter = simpleAdapter(arrayOf("30 Hz", "60 Hz", "90 Hz", "120 Hz"))
        bitrateSpinner.adapter = simpleAdapter(bitrateValues.map { "$it Mbps" }.toTypedArray())
        qualitySpinner.adapter = simpleAdapter(qualityLabels)
        audioSpinner.adapter = simpleAdapter(audioLabels)
        startupSpinner.adapter = simpleAdapter(startupLabels)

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
        applySettingsButton.setOnClickListener { applySettings() }
        revertSettingsButton.setOnClickListener { snapshot?.settings?.let { bindEditor(it) } }

        listOf(
            presetSpinner,
            resolutionSpinner,
            rotationSpinner,
            refreshSpinner,
            bitrateSpinner,
            qualitySpinner,
            audioSpinner,
            startupSpinner,
        ).forEach { spinner ->
            spinner.setOnItemSelectedListener(object : android.widget.AdapterView.OnItemSelectedListener {
                override fun onItemSelected(
                    parent: android.widget.AdapterView<*>?,
                    itemView: View?,
                    position: Int,
                    id: Long,
                ) {
                    if (isBinding) return
                    userEdited = true
                    settingsStatus.text = "Unsaved changes on this tablet."
                    if (spinner === presetSpinner) applyPresetDefaults(position)
                }

                override fun onNothingSelected(parent: android.widget.AdapterView<*>?) = Unit
            })
        }
        listOf(
            autoStartSwitch, dynamicSwitch, touchSwitch, tabletMainSwitch, mirrorSwitch,
            hiDpiSwitch, gamingSwitch, flipHSwitch, flipVSwitch, rememberSwitch,
        ).forEach { switch ->
            switch.setOnCheckedChangeListener { _, _ ->
                if (isBinding) return@setOnCheckedChangeListener
                userEdited = true
                settingsStatus.text = "Unsaved changes on this tablet."
            }
        }

        bindEditor(null)
        render()
    }

    /** Called from the stream receive loop; always marshal onto the UI thread. */
    fun update(json: String) {
        val parsed = MacStatusWire.parse(json) ?: return
        view.post {
            snapshot = parsed
            if (!userEdited) {
                bindEditor(parsed.settings)
                awaitingAck = false
            } else if (awaitingAck) {
                // Keep the tablet's edits; the next apply will reconcile them.
                awaitingAck = false
            }
            render()
        }
    }

    fun clear() {
        view.post {
            snapshot = null
            bindEditor(null)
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
            applySettingsButton.isEnabled = false
            return
        }

        rescueButton.isEnabled = true
        applySettingsButton.isEnabled = value.settings != null && value.clientConnected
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
        if (!value.lastError.isNullOrEmpty()) lines += "Last error: ${value.lastError}"
        if (value.updatedAt.isNotEmpty()) lines += "Updated: ${value.updatedAt}"
        details.text = lines.joinToString("\n")
    }

    private fun bindEditor(settings: MacStatusWire.MacSettings?) {
        isBinding = true
        if (settings == null) {
            presetSpinner.setSelection(0)
            rotationSpinner.setSelection(0)
            refreshSpinner.setSelection(1)
            bitrateSpinner.setSelection(3)
            qualitySpinner.setSelection(2)
            audioSpinner.setSelection(0)
            startupSpinner.setSelection(0)
            listOf(autoStartSwitch, dynamicSwitch, touchSwitch, tabletMainSwitch, mirrorSwitch,
                hiDpiSwitch, gamingSwitch, flipHSwitch, flipVSwitch, rememberSwitch)
                .forEach { it.isChecked = false }
            settingsStatus.text = "Waiting for Mac settings…"
            isBinding = false
            return
        }

        ensureResolution(settings.resolution)
        presetSpinner.setSelection(indexOf(presetValues, settings.preset, 0))
        resolutionSpinner.setSelection(resolutionValues.indexOf(settings.resolution).coerceAtLeast(0))
        rotationSpinner.setSelection(indexOf(rotationValues, settings.rotation, 0))
        refreshSpinner.setSelection(indexOf(refreshValues, settings.refreshRate, 1))
        bitrateSpinner.setSelection(indexOf(bitrateValues, settings.bitrate, 3))
        qualitySpinner.setSelection(indexOf(qualityValues, settings.quality, 2))
        audioSpinner.setSelection(indexOf(audioValues, settings.audioMode, 0))
        startupSpinner.setSelection(indexOf(startupValues, settings.startupMode, 0))

        autoStartSwitch.isChecked = settings.autoStart
        dynamicSwitch.isChecked = settings.dynamicOrientation
        touchSwitch.isChecked = settings.touchEnabled
        tabletMainSwitch.isChecked = settings.tabletAsMain
        mirrorSwitch.isChecked = settings.mirrorMode
        hiDpiSwitch.isChecked = settings.hiDPI
        gamingSwitch.isChecked = settings.gamingBoost
        flipHSwitch.isChecked = settings.flipHorizontal
        flipVSwitch.isChecked = settings.flipVertical
        rememberSwitch.isChecked = settings.rememberLayout

        settingsStatus.text = "Values follow the Mac until you edit them."
        isBinding = false
    }

    private fun applyPresetDefaults(position: Int) {
        when (position) {
            0 -> { // Sharp text
                refreshSpinner.setSelection(indexOf(refreshValues, 60, 1))
                bitrateSpinner.setSelection(indexOf(bitrateValues, 1000, 3))
                qualitySpinner.setSelection(indexOf(qualityValues, "medium", 2))
                gamingSwitch.isChecked = false
            }
            1 -> { // Light
                refreshSpinner.setSelection(indexOf(refreshValues, 60, 1))
                bitrateSpinner.setSelection(indexOf(bitrateValues, 300, 1))
                qualitySpinner.setSelection(indexOf(qualityValues, "ultralow", 0))
                gamingSwitch.isChecked = false
            }
            2 -> { // Gaming
                refreshSpinner.setSelection(indexOf(refreshValues, 120, 3))
                bitrateSpinner.setSelection(indexOf(bitrateValues, 1000, 3))
                qualitySpinner.setSelection(indexOf(qualityValues, "ultralow", 0))
                gamingSwitch.isChecked = true
            }
        }
    }

    private fun applySettings() {
        val base = snapshot?.settings
        if (base == null) {
            settingsStatus.text = "No Mac settings received yet."
            return
        }
        val edited =
            base.copy(
                preset = presetValues.getOrNull(presetSpinner.selectedItemPosition) ?: base.preset,
                resolution = resolutionValues.getOrNull(resolutionSpinner.selectedItemPosition) ?: base.resolution,
                rotation = rotationValues.getOrNull(rotationSpinner.selectedItemPosition) ?: base.rotation,
                refreshRate = refreshValues.getOrNull(refreshSpinner.selectedItemPosition) ?: base.refreshRate,
                bitrate = bitrateValues.getOrNull(bitrateSpinner.selectedItemPosition) ?: base.bitrate,
                quality = qualityValues.getOrNull(qualitySpinner.selectedItemPosition) ?: base.quality,
                audioMode = audioValues.getOrNull(audioSpinner.selectedItemPosition) ?: base.audioMode,
                startupMode = startupValues.getOrNull(startupSpinner.selectedItemPosition) ?: base.startupMode,
                autoStart = autoStartSwitch.isChecked,
                dynamicOrientation = dynamicSwitch.isChecked,
                touchEnabled = touchSwitch.isChecked,
                tabletAsMain = tabletMainSwitch.isChecked,
                mirrorMode = mirrorSwitch.isChecked,
                hiDPI = hiDpiSwitch.isChecked,
                gamingBoost = gamingSwitch.isChecked,
                flipHorizontal = flipHSwitch.isChecked,
                flipVertical = flipVSwitch.isChecked,
                rememberLayout = rememberSwitch.isChecked,
            )
        onSettingsRequested(edited)
        userEdited = false
        awaitingAck = true
        settingsStatus.text = "Sent to Mac — waiting for confirmation…"
    }

    private fun ensureResolution(value: String) {
        if (value !in resolutionValues) {
            resolutionValues.add(0, value)
            resolutionAdapter.notifyDataSetChanged()
        }
    }

    private fun simpleAdapter(items: Array<String>) =
        ArrayAdapter(view.context, android.R.layout.simple_spinner_item, items).apply {
            setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        }

    private fun indexOf(values: Array<String>, value: String, fallback: Int) =
        values.indexOf(value).takeIf { it >= 0 } ?: fallback

    private fun indexOf(values: Array<Int>, value: Int, fallback: Int) =
        values.indexOf(value).takeIf { it >= 0 } ?: fallback

    private fun yesNo(value: Boolean) = if (value) "yes" else "no"

    private fun ready(value: Boolean) = if (value) "ready" else "missing"
}
