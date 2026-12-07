package lingofuse

import lingofuse.ffi.NativeCall
import lingofuse.ffi.NativeMethods
import lingofuse.ffi.NativeTypes
import java.lang.foreign.Arena

/**
 * Status queue, mesh queries and readiness helpers.
 *
 * ## What the queries can and cannot tell you
 *
 * `LF_CheckApp` / `LF_CheckApi` / `LF_Check_UID*` / `LF_Check_P2PNAME*` read a
 * LOCALLY CACHED view of the mesh, refreshed by periodic broadcasts with a
 * propagation delay of roughly three seconds. Right after a registration they
 * can return a false negative; right after an unregistration, a false positive.
 *
 * Treat them as probes, not as authoritative existence tests. For a decision
 * that matters, call the target and handle the timeout - which is why
 * [waitForApi] exists: it turns "probably visible soon" into a bounded poll.
 */
object LingoFuseStatus {

    /** Maximum number of messages [drainStatus] returns by default. */
    const val DEFAULT_DRAIN_LIMIT: Int = 64

    // ------------------------------------------------------------------
    // Status queue
    // ------------------------------------------------------------------

    /** Number of log messages waiting in the status queue (capped at 1000). */
    fun statusCount(): Int = NativeCall.callInt(NativeMethods.LF_GetStatusCount)

    /**
     * Pops the next log message, or `""` when the queue is empty.
     *
     * The native side returns a static buffer that the next call overwrites, so
     * the string is copied out immediately.
     */
    fun status(): String =
        NativeTypes.readCString(NativeCall.callSeg(NativeMethods.LF_GetStatus))

    /** Drains up to [maxMessages] messages. */
    fun drainStatus(maxMessages: Int = DEFAULT_DRAIN_LIMIT): List<String> {
        require(maxMessages >= 0) { "maxMessages must be non-negative: $maxMessages" }
        if (maxMessages == 0) return emptyList()

        val pending = statusCount()
        if (pending <= 0) return emptyList()

        val out = ArrayList<String>(minOf(pending, maxMessages))
        for (i in 0 until minOf(pending, maxMessages)) {
            val message = status()
            if (message.isEmpty()) break
            out.add(message)
        }
        return out
    }

    /** Injects a custom message into the status queue. */
    fun postStatus(message: String) {
        Arena.ofConfined().use { arena ->
            NativeCall.callVoid(NativeMethods.LF_PostStatus, NativeTypes.cString(arena, message))
        }
    }

    // ------------------------------------------------------------------
    // Mesh queries
    // ------------------------------------------------------------------

    /** True while the simulated main thread is running. */
    fun checkMainThread(): Boolean = NativeCall.callInt(NativeMethods.LF_CheckMainThread) != 0

    /** True when an app with [appName] is visible on the mesh (cached view). */
    fun checkApp(appName: String): Boolean =
        Arena.ofConfined().use { arena ->
            NativeCall.callInt(NativeMethods.LF_CheckApp, NativeTypes.cString(arena, appName)) != 0
        }

    /** True when [apiName] of [appName] is visible on the mesh (cached view). */
    fun checkApi(appName: String, apiName: String): Boolean =
        Arena.ofConfined().use { arena ->
            NativeCall.callInt(
                NativeMethods.LF_CheckApi,
                NativeTypes.cString(arena, appName),
                NativeTypes.cString(arena, apiName)
            ) != 0
        }

    /** True when a client with the given UID is visible (cached view). */
    fun checkUid(uid: ByteArray): Boolean =
        Arena.ofConfined().use { arena ->
            val segment = NativeTypes.allocateUidArgument(arena, uid)
            try {
                NativeCall.callInt(NativeMethods.LF_Check_UID, segment) != 0
            } finally {
                NativeTypes.zeroUid(segment)
            }
        }

    /** True when the client with [uid] exposes [apiName] (cached view). */
    fun checkUidApi(uid: ByteArray, apiName: String): Boolean =
        Arena.ofConfined().use { arena ->
            val segment = NativeTypes.allocateUidArgument(arena, uid)
            try {
                NativeCall.callInt(
                    NativeMethods.LF_Check_UID_Api, segment, NativeTypes.cString(arena, apiName)
                ) != 0
            } finally {
                NativeTypes.zeroUid(segment)
            }
        }

    /** True when a member of the P2P group [p2pName] is visible (cached view). */
    fun checkP2pName(p2pName: String): Boolean =
        Arena.ofConfined().use { arena ->
            NativeCall.callInt(NativeMethods.LF_Check_P2PNAME, NativeTypes.cString(arena, p2pName)) != 0
        }

    /** True when a member of [p2pName] exposes [apiName] (cached view). */
    fun checkP2pNameApi(p2pName: String, apiName: String): Boolean =
        Arena.ofConfined().use { arena ->
            NativeCall.callInt(
                NativeMethods.LF_Check_P2PNAME_Api,
                NativeTypes.cString(arena, p2pName),
                NativeTypes.cString(arena, apiName)
            ) != 0
        }

    // ------------------------------------------------------------------
    // Readiness helpers
    // ------------------------------------------------------------------

    /**
     * Polls [checkApi] until it becomes true or [timeoutMs] expires.
     *
     * Polling is the only correct way to use the cached queries: a single look
     * right after a registration is expected to be a false negative.
     *
     * @return true when the API became visible in time.
     */
    fun waitForApi(
        appName: String,
        apiName: String,
        timeoutMs: Long = 15_000L,
        pollIntervalMs: Long = 200L
    ): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (checkApi(appName, apiName)) return true
            try {
                Thread.sleep(pollIntervalMs)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        return checkApi(appName, apiName)
    }

    /** Polls [checkApp] until the app becomes visible or [timeoutMs] expires. */
    fun waitForApp(appName: String, timeoutMs: Long = 15_000L, pollIntervalMs: Long = 200L): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (checkApp(appName)) return true
            try {
                Thread.sleep(pollIntervalMs)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        return checkApp(appName)
    }

    /**
     * Polls [checkP2pNameApi] until the group member exposes [apiName].
     *
     * P2P endpoints are advertised per client, so this becomes true only after the
     * member's API info has been broadcast to the server and forwarded back -
     * usually a few seconds after registration.
     */
    fun waitForP2pApi(
        p2pName: String,
        apiName: String,
        timeoutMs: Long = 15_000L,
        pollIntervalMs: Long = 200L
    ): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (checkP2pNameApi(p2pName, apiName)) return true
            try {
                Thread.sleep(pollIntervalMs)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        return checkP2pNameApi(p2pName, apiName)
    }
}
