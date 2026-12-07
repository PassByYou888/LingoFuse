package lingofuse.ffi

import lingofuse.errors.LingoFuseException
import java.lang.foreign.MemorySegment
import java.lang.invoke.MethodHandle

/**
 * Thin invocation layer over the [MethodHandle]s in [NativeMethods].
 *
 * ## Why `invokeWithArguments` and not `invokeExact`
 *
 * `invokeExact` demands that the static argument types at the call site match
 * the descriptor exactly. Inside generic Kotlin helpers the arguments arrive as
 * `Any?`, so every call site would need its own cast dance. `invokeWithArguments`
 * performs the required adaptations automatically and costs a few nanoseconds
 * more per call, which is irrelevant next to the round-trip the call performs.
 *
 * ## What is turned into an exception
 *
 * `invokeWithArguments` declares `throws Throwable`. A signature mismatch or a
 * disposed scope would land here. The native functions themselves never throw,
 * so anything caught below means the binding is broken - it is reported as a
 * [LingoFuseException] carrying the original cause instead of being swallowed.
 */
object NativeCall {

    /** Invokes a descriptor that returns a pointer; returns the segment. */
    fun callSeg(handle: MethodHandle, vararg args: Any?): MemorySegment {
        try {
            @Suppress("UNCHECKED_CAST")
            return handle.invokeWithArguments(*args) as MemorySegment
        } catch (t: Throwable) {
            throw LingoFuseException("Native call failed: ${t.message}", t)
        }
    }

    /** Invokes a descriptor that returns a C `int`. */
    fun callInt(handle: MethodHandle, vararg args: Any?): Int {
        try {
            return handle.invokeWithArguments(*args) as Int
        } catch (t: Throwable) {
            throw LingoFuseException("Native call failed: ${t.message}", t)
        }
    }

    /** Invokes a descriptor that returns `int64_t` / `uint64_t`. */
    fun callLong(handle: MethodHandle, vararg args: Any?): Long {
        try {
            return handle.invokeWithArguments(*args) as Long
        } catch (t: Throwable) {
            throw LingoFuseException("Native call failed: ${t.message}", t)
        }
    }

    /** Invokes a `void` descriptor. */
    fun callVoid(handle: MethodHandle, vararg args: Any?) {
        try {
            handle.invokeWithArguments(*args)
        } catch (t: Throwable) {
            throw LingoFuseException("Native call failed: ${t.message}", t)
        }
    }
}
