package com.sidescreen.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch

/**
 * Plays the Mac's streamed system audio on the tablet speaker.
 *
 * PCM arrives at 48 kHz, stereo, interleaved Int16. The writer runs on its own
 * coroutine so a slow AudioTrack.write() can never stall the video receive
 * loop. When the bounded queue fills, the oldest block is dropped: audio that
 * is late is worse than audio that is missing.
 *
 * Release also happens on the writer coroutine. Releasing from the UI thread
 * while write() is in flight produces "Unable to retrieve AudioTrack pointer",
 * which is exactly what a reconnect would otherwise cause.
 */
class AudioPlayer(
    private val scope: CoroutineScope,
    private val onError: ((String) -> Unit)? = null,
) {
    private object StopSignal

    private var track: AudioTrack? = null
    private var writer: Job? = null

    // Mac sends 20 ms PCM blocks. Keeping only three of them bounds queue
    // delay to ~60 ms; a deeper queue just holds audio that is already late.
    private fun newQueue() =
        Channel<Any>(
            capacity = 3,
            onBufferOverflow = BufferOverflow.DROP_OLDEST,
        )

    private var queue = newQueue()

    val isRunning: Boolean get() = track != null

    @Synchronized
    fun start() {
        if (track != null) return
        if (queue.isClosedForSend) queue = newQueue()
        try {
            val bufferSize =
                AudioTrack.getMinBufferSize(
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_OUT_STEREO,
                    AudioFormat.ENCODING_PCM_16BIT,
                )
            if (bufferSize <= 0) throw IllegalStateException("AudioTrack reports an unsupported format")

            val newTrack =
                AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build(),
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .build(),
                    )
                    // ~20 ms instead of the old ~100 ms. getMinBufferSize already
                    // accounts for the device's fast-mixer floor, so never go below it.
                    .setBufferSizeInBytes(maxOf(bufferSize, SAMPLE_RATE / 50 * 4))
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                    .build()

            newTrack.play()
            track = newTrack
            writer =
                scope.launch(Dispatchers.IO) {
                    var bytesWritten = 0L
                    var lastWriteLog = System.currentTimeMillis()
                    try {
                        for (item in queue) {
                            if (item === StopSignal) break
                            val pcm = item as ByteArray
                            try {
                                val written = newTrack.write(pcm, 0, pcm.size)
                                bytesWritten += written
                                val now = System.currentTimeMillis()
                                if (now - lastWriteLog >= 5_000) {
                                    Log.i(TAG, "Audio written $bytesWritten bytes in 5s")
                                    lastWriteLog = now
                                    bytesWritten = 0
                                }
                            } catch (e: Exception) {
                                Log.e(TAG, "AudioTrack write failed", e)
                                onError?.invoke(e.message ?: "Audio playback failed")
                                break
                            }
                        }
                    } finally {
                        try {
                            newTrack.stop()
                        } catch (_: IllegalStateException) {
                        }
                        newTrack.release()
                        if (track === newTrack) track = null
                        queue.close()
                        Log.i(TAG, "Audio writer stopped")
                    }
                }
            Log.i(TAG, "System audio playback started")
        } catch (e: Exception) {
            Log.e(TAG, "Could not start audio playback", e)
            onError?.invoke(e.message ?: "Could not start audio playback")
        }
    }

    /** Non-blocking: the receive loop must never wait for the speaker. */
    fun enqueue(
        pcm: ByteArray,
        _timestampNs: Long,
    ) {
        if (track == null) return
        // The timestamp is kept in the API for future A/V alignment.
        queue.trySend(pcm)
    }

    @Synchronized
    fun stop() {
        if (track == null) return
        track = null
        // The writer drains queued PCM, sees the sentinel, then releases the
        // AudioTrack on its own thread. No cross-thread release, no race.
        queue.trySend(StopSignal)
        Log.i(TAG, "System audio playback stop requested")
    }

    private companion object {
        const val TAG = "KyiMalAudio"
        const val SAMPLE_RATE = 48_000
    }
}
