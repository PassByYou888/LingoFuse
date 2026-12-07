package lingofuse.ffi

import lingofuse.DataHandle
import lingofuse.Framework
import java.lang.foreign.Arena
import java.lang.foreign.FunctionDescriptor
import java.lang.foreign.MemorySegment
import java.lang.invoke.MethodHandle
import java.lang.invoke.MethodHandles
import java.lang.invoke.MethodType

/**
 * Common shape of every Kotlin-side registration that owns an upcall stub.
 *
 * [arena] owns the executable trampoline and must outlive every invocation of
 * it. It is released through [ArenaReaper] only AFTER the native side has been
 * told to forget the endpoint - never before, or the library would keep a
 * dangling function pointer.
 */
interface UpcallRegistration {
    var arena: Arena?
    var stub: MemorySegment

    /** Human-readable source label used in callback error reports. */
    val label: String
}

/**
 * Kotlin state for one registered Call endpoint.
 *
 * The instance is the stub's bound first argument: native code sees a plain
 * `void (*)(void*, void*, void*)`, and the shared dispatch function uses this
 * object to find the user handler.
 */
class CallRegistration(
    val apiName: String,
    val handler: (DataHandle, DataHandle) -> Unit
) : UpcallRegistration {
    @Volatile
    override var arena: Arena? = null

    @Volatile
    override var stub: MemorySegment = MemorySegment.NULL

    override val label: String get() = "registerCall[$apiName]"
}

/** Kotlin state for one registered Notify endpoint. See [CallRegistration]. */
class NotifyRegistration(
    val apiName: String,
    val handler: (DataHandle) -> Unit
) : UpcallRegistration {
    @Volatile
    override var arena: Arena? = null

    @Volatile
    override var stub: MemorySegment = MemorySegment.NULL

    override val label: String get() = "registerNotify[$apiName]"
}

/**
 * Kotlin state for one outstanding asynchronous call.
 *
 * [deliver] receives either the payload snapshot or the failure, at most once.
 * It never receives a live native handle: the framework frees the result handle
 * the instant the stub returns, so the payload is copied inside the stub.
 */
class AsyncRegistration(
    override val label: String,
    val deliver: (ByteArray?, Throwable?) -> Unit
) : UpcallRegistration {
    @Volatile
    override var arena: Arena? = null

    @Volatile
    override var stub: MemorySegment = MemorySegment.NULL
}

/** Kotlin state for the process-global connect / disconnect handlers. */
class NetworkEventRegistration(
    override val label: String,
    val handler: (String) -> Unit
) : UpcallRegistration {
    @Volatile
    override var arena: Arena? = null

    @Volatile
    override var stub: MemorySegment = MemorySegment.NULL
}

/**
 * The four static dispatch functions that native code jumps into.
 *
 * They live in a companion object as `@JvmStatic` members so that the JVM
 * exposes them as genuine static methods of [CallbackBridges]. That is what
 * [MethodHandles.Lookup.findStatic] requires in order to build an upcall
 * handle - Kotlin offers no other way to produce a static method with an exact
 * `MethodType`.
 *
 * Every body is wrapped in a catch-all. An exception escaping into native code
 * would unwind through frames that cannot handle it and take the whole process
 * down; instead the failure is reported through [Framework.reportCallbackError]
 * and the stub returns normally, which the library reads as "handler produced
 * no response".
 */
class CallbackBridges private constructor() {

    companion object {

        /** `void (*)(void* trigger, void* input, void* output)` */
        @JvmStatic
        fun dispatchCall(
            registration: CallRegistration,
            trigger: MemorySegment,
            input: MemorySegment,
            output: MemorySegment
        ) {
            try {
                // Both handles are borrowed: the framework owns them and
                // releases them when the callback returns, so the wrappers must
                // never free them.
                registration.handler(
                    DataHandle.fromRaw(input, owned = false),
                    DataHandle.fromRaw(output, owned = false)
                )
            } catch (t: Throwable) {
                Framework.reportCallbackError(registration.label, t)
            }
        }

        /** `void (*)(void* trigger, void* input)` */
        @JvmStatic
        fun dispatchNotify(
            registration: NotifyRegistration,
            trigger: MemorySegment,
            input: MemorySegment
        ) {
            try {
                registration.handler(DataHandle.fromRaw(input, owned = false))
            } catch (t: Throwable) {
                Framework.reportCallbackError(registration.label, t)
            }
        }

        /**
         * `void (*)(void* data, TDataHnd result)`
         *
         * The payload is snapshotted here, while the handle is still valid.
         * Passing the raw pointer to application code would be a
         * use-after-free by construction, because the framework frees the
         * handle immediately after this callback returns.
         */
        @JvmStatic
        fun dispatchAsyncResult(
            registration: AsyncRegistration,
            data: MemorySegment,
            result: MemorySegment
        ) {
            var bytes: ByteArray? = null
            var error: Throwable? = null
            try {
                bytes = if (NativeTypes.isNull(result)) {
                    ByteArray(0)
                } else {
                    DataHandle.fromRaw(result, owned = false).readAllBytes()
                }
            } catch (t: Throwable) {
                error = t
            }
            try {
                registration.deliver(bytes, error)
            } catch (t: Throwable) {
                Framework.reportCallbackError(registration.label, t)
            }
        }

        /** `void (*)(const char* addr)` - the string is valid only inside the call. */
        @JvmStatic
        fun dispatchNetworkEvent(
            registration: NetworkEventRegistration,
            addr: MemorySegment
        ) {
            try {
                registration.handler(NativeTypes.readCString(addr))
            } catch (t: Throwable) {
                Framework.reportCallbackError(registration.label, t)
            }
        }
    }
}

/**
 * Factory for upcall stubs.
 *
 * Every install allocates its OWN shared arena. That is deliberate: a rejected
 * registration, a single [lingofuse.AppHandle.unregister] call, or replacing
 * the network handlers can then retire exactly the memory that belongs to the
 * affected endpoint and leave every other trampoline untouched.
 */
object Upcalls {

    private val LOOKUP: MethodHandles.Lookup = MethodHandles.lookup()

    private val CALL_BRIDGE: MethodHandle = LOOKUP.findStatic(
        CallbackBridges::class.java,
        "dispatchCall",
        MethodType.methodType(
            Void.TYPE,
            CallRegistration::class.java,
            MemorySegment::class.java,
            MemorySegment::class.java,
            MemorySegment::class.java
        )
    )

    private val NOTIFY_BRIDGE: MethodHandle = LOOKUP.findStatic(
        CallbackBridges::class.java,
        "dispatchNotify",
        MethodType.methodType(
            Void.TYPE,
            NotifyRegistration::class.java,
            MemorySegment::class.java,
            MemorySegment::class.java
        )
    )

    private val ASYNC_BRIDGE: MethodHandle = LOOKUP.findStatic(
        CallbackBridges::class.java,
        "dispatchAsyncResult",
        MethodType.methodType(
            Void.TYPE,
            AsyncRegistration::class.java,
            MemorySegment::class.java,
            MemorySegment::class.java
        )
    )

    private val NETWORK_EVENT_BRIDGE: MethodHandle = LOOKUP.findStatic(
        CallbackBridges::class.java,
        "dispatchNetworkEvent",
        MethodType.methodType(
            Void.TYPE,
            NetworkEventRegistration::class.java,
            MemorySegment::class.java
        )
    )

    /** Builds the trampoline for a Call registration and returns its pointer. */
    fun installCall(registration: CallRegistration): MemorySegment =
        install(registration, CALL_BRIDGE, NativeTypes.LF_CALL_EVENT)

    /** Notify counterpart of [installCall]. */
    fun installNotify(registration: NotifyRegistration): MemorySegment =
        install(registration, NOTIFY_BRIDGE, NativeTypes.LF_NOTIFY_EVENT)

    /** Async-result counterpart of [installCall]. */
    fun installAsyncResult(registration: AsyncRegistration): MemorySegment =
        install(registration, ASYNC_BRIDGE, NativeTypes.LF_ASYNC_CALL_ON_RESULT)

    /** Network-event counterpart of [installCall]. */
    fun installNetworkEvent(registration: NetworkEventRegistration): MemorySegment =
        install(registration, NETWORK_EVENT_BRIDGE, NativeTypes.LF_NETWORK_EVENT)

    /**
     * Allocates the stub arena, binds [registration] as argument 0, and stores
     * the result back into the registration.
     *
     * A failure here means nothing has reached the native side yet, so the
     * freshly created arena is released immediately.
     */
    private fun install(
        registration: UpcallRegistration,
        bridge: MethodHandle,
        descriptor: FunctionDescriptor
    ): MemorySegment {
        val arena = Arena.ofShared()
        try {
            val bound = MethodHandles.insertArguments(bridge, 0, registration)
            val stub = NativeTypes.LINKER.upcallStub(bound, descriptor, arena)
            registration.arena = arena
            registration.stub = stub
            return stub
        } catch (t: Throwable) {
            ArenaReaper.retireNow(arena)
            throw t
        }
    }

    /**
     * Retires the arena of [registration] after the grace period.
     *
     * Call this ONLY after the native side has been told to forget the stub
     * (`LF_Unregister`, `LF_FreeApp`, `LF_Set_Network_Event` with NULL).
     *
     * @param graceMs how long the trampoline stays mapped; use a positive value
     *        whenever the library might still be holding an in-flight request.
     */
    fun retire(registration: UpcallRegistration, graceMs: Long = ArenaReaper.DEFAULT_GRACE_MS) {
        val arena = registration.arena
        registration.arena = null
        registration.stub = MemorySegment.NULL
        ArenaReaper.retire(arena, graceMs)
    }
}
