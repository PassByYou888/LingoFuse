package lingofuse

import lingofuse.ffi.NativeCall
import lingofuse.ffi.NativeMethods
import lingofuse.ffi.NetworkEventRegistration
import lingofuse.ffi.Upcalls
import java.lang.foreign.MemorySegment

/**
 * Process-global connect / disconnect notifications.
 *
 * Both handlers are process-wide: the library has no per-client registration,
 * so there is exactly one pair of slots for the whole process.
 *
 * ## What "connect" actually means
 *
 * It does NOT mean "the TCP handshake finished". It fires the first time a
 * client receives a service API-info broadcast, which is the earliest moment at
 * which a remote call can actually be routed. "Disconnect" fires once per
 * physical link loss; an automatic reconnect does not fire the disconnect
 * callback for the attempt itself.
 *
 * ## Threading
 *
 * Both callbacks run on a background worker thread, and the address argument is
 * only valid during the call. The binding copies it before handing it to Kotlin,
 * so a handler may keep the string.
 */
object NetworkEvents {

    private val lock = Any()

    private var connectRegistration: NetworkEventRegistration? = null
    private var disconnectRegistration: NetworkEventRegistration? = null

    /** True when at least one handler is currently installed. */
    val isInstalled: Boolean
        get() = synchronized(lock) {
            connectRegistration != null || disconnectRegistration != null
        }

    /**
     * Installs or replaces the handlers.
     *
     * This is a REPLACE operation, not a patch: passing null for one side
     * disables that event even if it was previously installed.
     *
     * Install order matters and is enforced here:
     *   1. build the new stubs;
     *   2. hand them to the library (the old ones stay valid until this returns);
     *   3. retire the old stubs with a grace period.
     *
     * If step 2 throws, the old handlers are still installed and still valid; the
     * stubs built in step 1 are released and the module state is unchanged.
     */
    fun set(onConnect: ((String) -> Unit)? = null, onDisconnect: ((String) -> Unit)? = null) {
        synchronized(lock) {
            val oldConnect = connectRegistration
            val oldDisconnect = disconnectRegistration

            val newConnect = onConnect?.let { NetworkEventRegistration("NetworkEvents.connect", it) }
            val newDisconnect = onDisconnect?.let { NetworkEventRegistration("NetworkEvents.disconnect", it) }

            var connectStub: MemorySegment = MemorySegment.NULL
            var disconnectStub: MemorySegment = MemorySegment.NULL

            try {
                if (newConnect != null) connectStub = Upcalls.installNetworkEvent(newConnect)
                if (newDisconnect != null) disconnectStub = Upcalls.installNetworkEvent(newDisconnect)
            } catch (t: Throwable) {
                // Nothing has reached the library yet.
                newConnect?.let { Upcalls.retire(it, graceMs = 0L) }
                newDisconnect?.let { Upcalls.retire(it, graceMs = 0L) }
                throw t
            }

            try {
                NativeCall.callVoid(NativeMethods.LF_Set_Network_Event, connectStub, disconnectStub)
            } catch (t: Throwable) {
                newConnect?.let { Upcalls.retire(it, graceMs = 0L) }
                newDisconnect?.let { Upcalls.retire(it, graceMs = 0L) }
                throw t
            }

            connectRegistration = newConnect
            disconnectRegistration = newDisconnect

            oldConnect?.let { Upcalls.retire(it) }
            oldDisconnect?.let { Upcalls.retire(it) }
        }
    }

    /**
     * Uninstalls both handlers.
     *
     * Safe to call when nothing is installed. `LF_Shutdown` also clears the
     * handlers, but calling this first keeps the teardown order explicit.
     */
    fun clear() {
        synchronized(lock) {
            val oldConnect = connectRegistration
            val oldDisconnect = disconnectRegistration
            if (oldConnect == null && oldDisconnect == null) return

            NativeCall.callVoid(NativeMethods.LF_Set_Network_Event, MemorySegment.NULL, MemorySegment.NULL)
            connectRegistration = null
            disconnectRegistration = null

            oldConnect?.let { Upcalls.retire(it) }
            oldDisconnect?.let { Upcalls.retire(it) }
        }
    }

    /** Diagnostics: which event slots are currently bound. */
    fun installedLabels(): List<String> = synchronized(lock) {
        val out = ArrayList<String>(2)
        if (connectRegistration != null) out.add("connect")
        if (disconnectRegistration != null) out.add("disconnect")
        out
    }
}
