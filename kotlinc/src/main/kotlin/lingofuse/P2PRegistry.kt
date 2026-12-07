package lingofuse

import lingofuse.errors.LingoFuseRegistrationException
import lingofuse.ffi.CallRegistration
import lingofuse.ffi.NativeCall
import lingofuse.ffi.NativeMethods
import lingofuse.ffi.NativeTypes
import lingofuse.ffi.NotifyRegistration
import lingofuse.ffi.UpcallRegistration
import lingofuse.ffi.Upcalls
import java.lang.foreign.Arena
import java.lang.foreign.MemorySegment

/**
 * The process-wide P2P API namespace.
 *
 * ## Why this is a separate namespace
 *
 * `LF_Register_P2P_Call` does not take an [AppHandle]. The endpoint belongs to
 * the PROCESS, not to an application object, and is advertised through the P2P
 * group name of the process ([Options.setP2pName]). A remote peer reaches it by
 * addressing the GROUP (`Target.P2p`), not an app name.
 *
 * Two consequences worth knowing before using it:
 *
 *  1. **Not local-first.** Unlike app-name routing, a P2P-group request is
 *     ALWAYS sent to the server, even when the only member of the group is the
 *     calling process itself. That is what makes a round-robin group usable for
 *     load spreading across processes, and it is why P2P tests cannot be folded
 *     into the purely local path.
 *
 *  2. **Round-robin vs sticky.** The server picks a member per request
 *     (`Cycle_Anchor`) or keeps a short sticky window per client
 *     (`Fixed_Sequenced_Time`, default 5000 ms). For back-to-back calls from one
 *     client the sticky window makes the target look stable; after it expires,
 *     consecutive calls may land on different members.
 *
 * ## Registration lifetime
 *
 * Registrations live until [unregister] or [clear], and are NOT tied to any
 * AppHandle. [clear] must run before `LF_Shutdown`; the shutdown path also
 * cancels P2P endpoints, so retiring the stubs afterwards is too late.
 */
object P2PRegistry {

    private val lock = Any()

    /** Lower-cased API name -> registration. */
    private val registrations = HashMap<String, UpcallRegistration>()

    /** API names currently registered in this process. */
    val registeredApis: Set<String>
        get() = synchronized(lock) { registrations.keys.toSet() }

    /**
     * Registers a request-response endpoint in the process-wide namespace.
     *
     * @return true when the native side accepted it.
     * @throws LingoFuseRegistrationException when [apiName] is already taken.
     */
    fun registerCall(
        apiName: String,
        description: String = "",
        handler: (DataHandle, DataHandle) -> Unit
    ): Boolean {
        require(apiName.isNotEmpty()) { "apiName must not be empty" }
        synchronized(lock) {
            val key = apiName.lowercase()
            if (registrations.containsKey(key)) {
                throw LingoFuseRegistrationException(
                    "P2P API '$apiName' is already registered in this process",
                    apiName,
                    LingoFuseRegistrationException.NAMESPACE_P2P
                )
            }

            val registration = CallRegistration(apiName, handler)
            val stub = Upcalls.installCall(registration)
            val accepted = try {
                withNamePair(apiName, description) { nameSeg, descSeg ->
                    NativeCall.callInt(
                        NativeMethods.LF_Register_P2P_Call, nameSeg, descSeg, MemorySegment.NULL, stub
                    )
                }
            } catch (t: Throwable) {
                Upcalls.retire(registration, graceMs = 0L)
                throw t
            }

            if (accepted != 1) {
                Upcalls.retire(registration, graceMs = 0L)
                return false
            }
            registrations[key] = registration
            return true
        }
    }

    /**
     * Registers a one-way endpoint in the process-wide namespace.
     *
     * @return true when the native side accepted it.
     */
    fun registerNotify(
        apiName: String,
        description: String = "",
        handler: (DataHandle) -> Unit
    ): Boolean {
        require(apiName.isNotEmpty()) { "apiName must not be empty" }
        synchronized(lock) {
            val key = apiName.lowercase()
            if (registrations.containsKey(key)) {
                throw LingoFuseRegistrationException(
                    "P2P API '$apiName' is already registered in this process",
                    apiName,
                    LingoFuseRegistrationException.NAMESPACE_P2P
                )
            }

            val registration = NotifyRegistration(apiName, handler)
            val stub = Upcalls.installNotify(registration)
            val accepted = try {
                withNamePair(apiName, description) { nameSeg, descSeg ->
                    NativeCall.callInt(
                        NativeMethods.LF_Register_P2P_Notify, nameSeg, descSeg, MemorySegment.NULL, stub
                    )
                }
            } catch (t: Throwable) {
                Upcalls.retire(registration, graceMs = 0L)
                throw t
            }

            if (accepted != 1) {
                Upcalls.retire(registration, graceMs = 0L)
                return false
            }
            registrations[key] = registration
            return true
        }
    }

    /** Removes a P2P API. @return true when it was registered here. */
    fun unregister(apiName: String): Boolean {
        synchronized(lock) {
            val removed = withName(apiName) { nameSeg ->
                NativeCall.callInt(NativeMethods.LF_Unregister_P2P, nameSeg)
            }
            if (removed != 1) return false

            val registration = registrations.remove(apiName.lowercase())
            if (registration != null) Upcalls.retire(registration)
            return true
        }
    }

    /**
     * Removes every P2P API registered by this process.
     *
     * Call this before [Framework.shutdown]: after shutdown the library has
     * already dropped the endpoints, and the stubs would be retired with no
     * possibility of a straggling call - which is fine, but the bookkeeping here
     * would otherwise be out of sync with the native state.
     */
    fun clear() {
        synchronized(lock) {
            for ((_, registration) in registrations) {
                Upcalls.retire(registration)
            }
            registrations.clear()
        }
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    private inline fun <T> withName(value: String, block: (MemorySegment) -> T): T =
        Arena.ofConfined().use { arena -> block(NativeTypes.cString(arena, value)) }

    private inline fun <T> withNamePair(
        first: String,
        second: String,
        block: (MemorySegment, MemorySegment) -> T
    ): T = Arena.ofConfined().use { arena ->
        block(NativeTypes.cString(arena, first), NativeTypes.cString(arena, second))
    }
}
