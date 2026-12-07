package lingofuse

import lingofuse.errors.LingoFuseException
import lingofuse.errors.LingoFuseObjectDisposedException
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
 * A LingoFuse application: a named group of Call / Notify endpoints.
 *
 * ## Ownership and destruction
 *
 * `LF_FreeApp` is only the FIRST stage of destruction: it detaches the app from
 * its clients and stops its sequenced threads, but the underlying object stays
 * in the library's global pool until `LF_Shutdown`. That is why [close] must run
 * before [Framework.shutdown], not after.
 *
 * ## Upcall stubs
 *
 * Each successful registration owns its own trampoline arena. The release order
 * in [close] and [unregister] is not negotiable:
 *
 *   1. tell the native side to forget the stub (`LF_Unregister` / `LF_FreeApp`);
 *   2. then retire the arena, with a grace period.
 *
 * Doing it the other way round leaves the library holding a dangling function
 * pointer for the duration of the native call, and any callback arriving in that
 * window crashes the process.
 */
class AppHandle(
    /** Application name. Must be unique on the wire; matching is case-insensitive. */
    val name: String,
    /** Free-form description shown in mesh listings. */
    val description: String = ""
) : AutoCloseable {

    private val lock = Any()

    @Volatile
    private var handle: MemorySegment

    @Volatile
    private var closed: Boolean = false

    /** Lower-cased API name -> registration. API names are case-insensitive. */
    private val registrations = HashMap<String, UpcallRegistration>()

    init {
        require(name.isNotEmpty()) { "application name must not be empty" }
        handle = Arena.ofConfined().use { arena ->
            NativeCall.callSeg(
                NativeMethods.LF_CreateApp,
                NativeTypes.cString(arena, name),
                NativeTypes.cString(arena, description)
            )
        }
        if (NativeTypes.isNull(handle)) {
            throw LingoFuseException("Failed to create application '$name'")
        }
    }

    /** True while the native app handle is alive. */
    val isValid: Boolean get() = !closed && !NativeTypes.isNull(handle)

    /** API names currently registered through this handle. */
    val registeredApis: Set<String>
        get() = synchronized(lock) { registrations.keys.toSet() }

    /**
     * Runs [block] with the raw app pointer while holding the instance lock, so
     * a concurrent [close] cannot free the handle mid-call.
     */
    fun <T> withHandle(block: (MemorySegment) -> T): T {
        synchronized(lock) {
            ensureOpen()
            return block(handle)
        }
    }

    // ------------------------------------------------------------------
    // Registration
    // ------------------------------------------------------------------

    /**
     * Registers a request-response endpoint.
     *
     * @param apiName case-insensitive API name, unique within this app.
     * @param description shown in mesh listings.
     * @param handler receives the borrowed input and output handles; it must
     *        read the request from `input` and write the response to `output`.
     *        Both handles are released by the framework when the handler
     *        returns, so they must not be stored or freed.
     * @return true when the native side accepted the registration.
     */
    fun registerCall(
        apiName: String,
        description: String = "",
        handler: (DataHandle, DataHandle) -> Unit
    ): Boolean {
        require(apiName.isNotEmpty()) { "apiName must not be empty" }
        synchronized(lock) {
            ensureOpen()
            val registration = CallRegistration(apiName, handler)
            val stub = Upcalls.installCall(registration)
            val accepted = try {
                withNamePair(apiName, description) { nameSeg, descSeg ->
                    NativeCall.callInt(
                        NativeMethods.LF_RegisterCall, handle, nameSeg, descSeg, MemorySegment.NULL, stub
                    )
                }
            } catch (t: Throwable) {
                // The native call blew up before accepting the stub: nothing on
                // the other side references it, so release it right away.
                Upcalls.retire(registration, graceMs = 0L)
                throw t
            }

            if (accepted != 1) {
                // Rejected (most likely a duplicate name). Release the trampoline
                // instead of leaking it until close().
                Upcalls.retire(registration, graceMs = 0L)
                return false
            }
            registrations[apiName.lowercase()] = registration
            return true
        }
    }

    /**
     * Registers a one-way endpoint. The handler owns only the input handle.
     *
     * @return true when the native side accepted the registration.
     */
    fun registerNotify(
        apiName: String,
        description: String = "",
        handler: (DataHandle) -> Unit
    ): Boolean {
        require(apiName.isNotEmpty()) { "apiName must not be empty" }
        synchronized(lock) {
            ensureOpen()
            val registration = NotifyRegistration(apiName, handler)
            val stub = Upcalls.installNotify(registration)
            val accepted = try {
                withNamePair(apiName, description) { nameSeg, descSeg ->
                    NativeCall.callInt(
                        NativeMethods.LF_RegisterNotify, handle, nameSeg, descSeg, MemorySegment.NULL, stub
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
            registrations[apiName.lowercase()] = registration
            return true
        }
    }

    /**
     * Registers a Call endpoint and throws instead of returning false.
     *
     * Convenience for startup code, where a rejected registration means the
     * process cannot do its job.
     */
    fun registerCallOrThrow(
        apiName: String,
        description: String = "",
        handler: (DataHandle, DataHandle) -> Unit
    ) {
        if (!registerCall(apiName, description, handler)) {
            throw LingoFuseRegistrationException(
                "Failed to register Call API '$apiName' on app '$name' " +
                    "(a duplicate name in the same app is the usual cause)",
                apiName,
                LingoFuseRegistrationException.NAMESPACE_APP
            )
        }
    }

    /** Notify counterpart of [registerCallOrThrow]. */
    fun registerNotifyOrThrow(
        apiName: String,
        description: String = "",
        handler: (DataHandle) -> Unit
    ) {
        if (!registerNotify(apiName, description, handler)) {
            throw LingoFuseRegistrationException(
                "Failed to register Notify API '$apiName' on app '$name' " +
                    "(a duplicate name in the same app is the usual cause)",
                apiName,
                LingoFuseRegistrationException.NAMESPACE_APP
            )
        }
    }

    /**
     * Removes a previously registered API.
     *
     * The removal is local and immediate; remote peers stop seeing the API after
     * their next mesh broadcast (about three seconds).
     *
     * @return true when the API was found and removed.
     */
    fun unregister(apiName: String): Boolean {
        synchronized(lock) {
            ensureOpen()
            val removed = withName(apiName) { nameSeg ->
                NativeCall.callInt(NativeMethods.LF_Unregister, handle, nameSeg)
            }
            if (removed != 1) return false

            val registration = registrations.remove(apiName.lowercase())
            if (registration != null) Upcalls.retire(registration)
            return true
        }
    }

    // ------------------------------------------------------------------
    // Local execution
    // ------------------------------------------------------------------

    /**
     * Invokes a registered Call endpoint inside this process, without touching
     * the network.
     *
     * The returned handle is owned by the caller. An empty handle means the API
     * did not exist or the handler produced nothing.
     */
    fun localCall(param: DataHandle): DataHandle {
        synchronized(lock) {
            ensureOpen()
            val raw = param.withHandle { inputHandle ->
                NativeCall.callSeg(NativeMethods.LF_LocalCall, handle, inputHandle)
            }
            if (NativeTypes.isNull(raw)) {
                throw LingoFuseException("LF_LocalCall returned a null handle")
            }
            return DataHandle.fromRaw(raw, owned = true)
        }
    }

    /** Invokes a registered Notify endpoint inside this process. */
    fun localNotify(param: DataHandle) {
        synchronized(lock) {
            ensureOpen()
            param.withHandle { inputHandle ->
                NativeCall.callVoid(NativeMethods.LF_LocalNotify, handle, inputHandle)
            }
        }
    }

    /**
     * Binds this app to every client that is not bound yet.
     *
     * @return the number of clients bound; 0 when the simulated main thread is
     *         not running or no client is free.
     */
    fun bind(): Int {
        synchronized(lock) {
            ensureOpen()
            return NativeCall.callInt(NativeMethods.LF_BindApp, handle)
        }
    }

    // ------------------------------------------------------------------
    // Destruction
    // ------------------------------------------------------------------

    /**
     * Detaches the app and retires every trampoline it owns.
     *
     * The native detach runs FIRST: after it returns the library no longer holds
     * any pointer to the stubs registered through this handle, so the arenas can
     * be retired safely. Idempotent.
     */
    override fun close() {
        if (closed) return
        synchronized(lock) {
            if (closed) return
            closed = true

            val toRetire = ArrayList<UpcallRegistration>(registrations.values)
            registrations.clear()

            val snapshot = handle
            handle = MemorySegment.NULL

            if (!NativeTypes.isNull(snapshot)) {
                try {
                    NativeCall.callVoid(NativeMethods.LF_FreeApp, snapshot)
                } catch (t: Throwable) {
                    // A throwing native call must not prevent us from releasing
                    // the trampolines below.
                    Framework.reportCallbackError("AppHandle.close[$name]", t)
                }
            }

            for (registration in toRetire) {
                Upcalls.retire(registration)
            }
        }
    }

    override fun toString(): String = "AppHandle(name='$name', closed=$closed)"

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    private fun ensureOpen() {
        if (closed || NativeTypes.isNull(handle)) {
            throw LingoFuseObjectDisposedException("AppHandle")
        }
    }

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
