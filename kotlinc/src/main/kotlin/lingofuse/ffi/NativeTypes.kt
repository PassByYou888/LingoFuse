package lingofuse.ffi

import lingofuse.errors.LingoFuseException
import java.lang.foreign.AddressLayout
import java.lang.foreign.Arena
import java.lang.foreign.FunctionDescriptor
import java.lang.foreign.Linker
import java.lang.foreign.MemorySegment
import java.lang.foreign.ValueLayout
import java.lang.foreign.ValueLayout.ADDRESS

/**
 * Type definitions shared by every layer of the Kotlin binding.
 *
 * Everything that the binding knows about the shape of the C ABI lives here:
 * the value layouts, the four callback prototypes, the 32-byte UID handling,
 * and the UTF-8 NUL-terminated string convention.
 *
 * ## Why the JDK Foreign Function & Memory API
 *
 * The binding targets a plain `kotlinc` toolchain with NO third-party
 * dependency. `java.lang.foreign` is part of the JDK since 22 (JEP 454), so
 * the Kotlin side can speak to `LingoFuse64.dll` / `liblingofuse.so` without
 * JNI stubs, without JNA, and without a C compiler in the build pipeline.
 * The only runtime requirement is `--enable-native-access=ALL-UNNAMED`, which
 * the scripts in this directory always pass.
 *
 * ## UID: two roles, two representations, one layout
 *
 * The Pascal-side UID type is `array[0..31] of Byte`. On the C ABI it is used
 * in two completely different positions:
 *
 *  - ARGUMENT role (`LF_UID_Call`, `LF_Check_UID`, ...). In a cdecl call an
 *    array parameter decays to a pointer, so the caller allocates 32 bytes
 *    and passes the address of that buffer. FFM layout: [ADDRESS].
 *
 *  - RETURN role (`LF_Get_P2P_UID` only). The function returns `^TUID`, a
 *    pointer to a framework-owned 32-byte buffer that is released roughly
 *    five seconds later. FFM layout: [ADDRESS] again, but the ownership rule
 *    is the opposite: copy immediately, never free.
 *
 * Both positions are ADDRESS at the FFM level, which makes it very easy to
 * confuse them. The binding therefore never lets a raw ADDRESS escape this
 * package except through the two explicitly named helpers
 * [allocateUidArgument] (argument role) and [readReturnedUid] (return role).
 */
object NativeTypes {

    /**
     * The platform linker. `nativeLinker()` selects the default C calling
     * convention of the host, which is what the library exports (`cdecl` on
     * Windows x86-64, the platform default everywhere else).
     */
    val LINKER: Linker = Linker.nativeLinker()

    /** Layout of every pointer-shaped argument: handles, `char*`, `void*`. */
    val POINTER: AddressLayout = ADDRESS

    /** Layout of a C `int`: used for status codes and boolean results. */
    val C_INT: ValueLayout.OfInt = ValueLayout.JAVA_INT

    /** Layout of a C `int64_t`. */
    val C_INT64: ValueLayout.OfLong = ValueLayout.JAVA_LONG

    /** Layout of a C `uint64_t` (timeouts, millisecond options). */
    val C_UINT64: ValueLayout.OfLong = ValueLayout.JAVA_LONG

    /** Number of bytes in a LingoFuse UID. Fixed by the wire protocol. */
    const val UID_BYTES: Long = 32L

    /**
     * Upper bound applied when the binding reads a NUL-terminated string that
     * the native library owns.
     *
     * The ABI promises NUL termination, but the buffer length is never passed
     * across the boundary, so a runaway read would walk into unmapped memory.
     * 1 MiB is orders of magnitude larger than any legitimate return value
     * (app names, API names, option values, P2P names) and still small enough
     * to bound a mis-read.
     */
    const val MAX_C_STRING_LENGTH: Long = 1024L * 1024L

    /** `void (*)(void* trigger, void* input, void* output)` */
    val LF_CALL_EVENT: FunctionDescriptor =
        FunctionDescriptor.ofVoid(ADDRESS, ADDRESS, ADDRESS)

    /** `void (*)(void* trigger, void* input)` */
    val LF_NOTIFY_EVENT: FunctionDescriptor =
        FunctionDescriptor.ofVoid(ADDRESS, ADDRESS)

    /**
     * `void (*)(void* data, TDataHnd result)`
     *
     * `result` is OWNED BY THE FRAMEWORK and released immediately after the
     * callback returns. The Kotlin dispatch code snapshots the payload inside
     * the callback and never hands the raw pointer to application code.
     */
    val LF_ASYNC_CALL_ON_RESULT: FunctionDescriptor =
        FunctionDescriptor.ofVoid(ADDRESS, ADDRESS)

    /** `void (*)(const char* addr)` - address valid only during the call. */
    val LF_NETWORK_EVENT: FunctionDescriptor =
        FunctionDescriptor.ofVoid(ADDRESS)

    /**
     * Returns true when [segment] is null, empty, or carries address 0.
     *
     * FFM distinguishes "no segment at all" (`null`) from "the NULL pointer"
     * (`MemorySegment.NULL`), and the native library can produce either
     * depending on the call path. Application code should never have to care,
     * so every null test in the binding goes through this helper.
     */
    fun isNull(segment: MemorySegment?): Boolean =
        segment == null || segment.address() == 0L

    /**
     * Copies [input] into a fresh 32-byte segment owned by [arena] - the
     * ARGUMENT role of a UID.
     *
     * The caller is expected to zero the segment after the native call (see
     * [zeroUid]); doing so keeps UID octets out of freed heap blocks, which
     * matters when a crash dump is collected.
     */
    fun allocateUidArgument(arena: Arena, input: ByteArray): MemorySegment {
        require(input.size.toLong() == UID_BYTES) {
            "uid must be exactly $UID_BYTES bytes, got ${input.size}"
        }
        val segment = arena.allocate(UID_BYTES)
        MemorySegment.copy(input, 0, segment, ValueLayout.JAVA_BYTE, 0L, input.size)
        return segment
    }

    /**
     * Overwrites a UID argument buffer with zeros. Safe to call on a null or
     * already-released segment.
     */
    fun zeroUid(segment: MemorySegment?) {
        if (isNull(segment)) return
        segment!!.fill(0.toByte())
    }

    /**
     * Reads the RETURN role of a UID: a framework-owned 32-byte buffer that is
     * released about five seconds after the call returned.
     *
     * The bytes are copied out immediately, which is the only contract the C
     * ABI allows. A null pointer yields an all-zero UID ("null UID"), matching
     * the documented behaviour for a missing library.
     */
    fun readReturnedUid(pointer: MemorySegment?): ByteArray {
        if (isNull(pointer)) return ByteArray(UID_BYTES.toInt())
        val bounded = pointer!!.reinterpret(UID_BYTES)
        val out = ByteArray(UID_BYTES.toInt())
        MemorySegment.copy(bounded, ValueLayout.JAVA_BYTE, 0L, out, 0, out.size)
        return out
    }

    /**
     * Encodes [value] as a UTF-8, NUL-terminated C string inside [arena].
     *
     * The encoding is written by hand instead of relying on
     * `Arena.allocateFrom(String)` so that the wire bytes are unambiguous:
     * LingoFuse requires UTF-8 on every string parameter and explicitly
     * forbids the platform ANSI code page.
     *
     * A string containing an embedded NUL is rejected: the native side would
     * silently truncate it, and a truncated API name or network address is a
     * bug that is very hard to see later.
     */
    fun cString(arena: Arena, value: String): MemorySegment {
        require(value.indexOf('\u0000') < 0) {
            "C string arguments must not contain an embedded NUL character"
        }
        val bytes = value.toByteArray(Charsets.UTF_8)
        val segment = arena.allocate(bytes.size + 1L)
        if (bytes.isNotEmpty()) {
            MemorySegment.copy(bytes, 0, segment, ValueLayout.JAVA_BYTE, 0L, bytes.size)
        }
        segment.set(ValueLayout.JAVA_BYTE, bytes.size.toLong(), 0.toByte())
        return segment
    }

    /**
     * Decodes a NUL-terminated UTF-8 string owned by the native library.
     *
     * The scan is bounded by [MAX_C_STRING_LENGTH]. When the terminator is
     * missing the whole bound is copied rather than reading past it - the
     * caller gets a usable string instead of a segmentation fault.
     */
    fun readCString(pointer: MemorySegment?): String {
        if (isNull(pointer)) return ""
        val bounded = pointer!!.reinterpret(MAX_C_STRING_LENGTH)
        var length = 0L
        while (length < MAX_C_STRING_LENGTH &&
            bounded.get(ValueLayout.JAVA_BYTE, length) != 0.toByte()
        ) {
            length++
        }
        if (length == 0L) return ""
        val bytes = ByteArray(length.toInt())
        MemorySegment.copy(bounded, ValueLayout.JAVA_BYTE, 0L, bytes, 0, bytes.size)
        return String(bytes, Charsets.UTF_8)
    }

    /**
     * Renders [bytes] as lowercase hex, for diagnostics and for the assertion
     * messages of the UID round-trip tests.
     */
    fun hex(bytes: ByteArray?): String {
        if (bytes == null || bytes.isEmpty()) return ""
        val digits = "0123456789abcdef"
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xFF
            sb.append(digits[v ushr 4]).append(digits[v and 0x0F])
        }
        return sb.toString()
    }

    /** Convenience wrapper that turns a missing symbol into a clear error. */
    internal fun missingSymbol(name: String): Nothing =
        throw LingoFuseException(
            "LingoFuse symbol not found: $name " +
                "(library: ${LibraryLoader.platformFileName()})"
        )
}
