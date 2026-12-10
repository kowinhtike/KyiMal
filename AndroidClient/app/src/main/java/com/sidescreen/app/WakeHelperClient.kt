package com.sidescreen.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException

/** Sends the one-line wake command to the Mac's loopback launchd helper. */
object WakeHelperClient {
    suspend fun wake(
        port: Int,
        token: String,
    ): Result<Unit> =
        withContext(Dispatchers.IO) {
            runCatching {
                Socket().use { socket ->
                    socket.connect(InetSocketAddress("127.0.0.1", port), 1_500)
                    socket.soTimeout = 1_000
                    val out = socket.getOutputStream()
                    out.write(MacStatusWire.encodeWakeLine(token))
                    out.flush()
                    // Keep the connection open until the helper has consumed the
                    // line. Closing immediately makes adb forward drop this tiny
                    // payload before nc can read it.
                    try {
                        socket.getInputStream().read()
                    } catch (_: SocketTimeoutException) {
                        // The helper never replies; the timeout means it had time
                        // to read the command.
                    }
                }
                Unit
            }
        }
}
