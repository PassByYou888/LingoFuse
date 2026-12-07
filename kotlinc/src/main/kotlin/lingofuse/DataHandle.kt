package lingofuse

import lingofuse.errors.LingoFuseException
import lingofuse.errors.LingoFuseIoException
import lingofuse.errors.LingoFuseObjectDisposedException
import lingofuse.ffi.NativeCall
import lingofuse.ffi.NativeMethods
import lingofuse.ffi.NativeTypes
import java.lang.foreign.Arena
import java.lang.foreign.MemorySegment
import java.lang.foreign.ValueLayout
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.locks.ReentrantReadWriteLock

/**
 * A LingoFuse data handle: a growable byte buffer with an API name attached.
 *
 * A data handle is both the request and the response carrier of the C ABI. The
 * caller writes the arguments into a handle, hands it to `LF_Call` (or a local
 * or UID variant), and receives a NEW handle that contains the response. The
 * handle returned by a call is owned by the caller and must be released; the
 * handle delivered to a callback is owned by the framework and must not be.
 * This class models exactly that distinction with [isOwning].
 *
 * ## Byte order
 *
 * Every typed accessor is little-endian, matching the wire format used by all
 * LingoFuse bindings. Writing `0x0102` as a UInt16 therefore produces
 * `02 01` on the wire, which is what the Pascal, C++, C#, Go, Rust and Python
 * bindings produce and expect.
 *
 * ## Strings
 *
 * A string on the wire is UTF-8 followed by exactly one `#0` byte. Reading is
 * fault tolerant: when no `#0` exists before the end of the buffer, the whole
 * remaining buffer is returned and the cursor moves one byte past the end -
 * the same behaviour as the Pascal `LF_ReadString`, which is what makes HTTP
 * bridges (that send raw JSON without a terminator) work.
 *
 * ## Thread safety
 *
 * One instance is guarded by an internal read/write lock. Mutating operations
 * take the write lock; pure accessors take the read lock. The lock is what
 * makes `close()` safe against a concurrent write: without it, a thread could
 * hold a raw buffer pointer while another thread frees or reallocates it.
 *
 * Native calls that CONSUME this handle must go through [withHandle]. Reading
 * [rawPointer] and passing it to a call leaves a window in which another thread
 * can close the handle.
 */
class DataHandle private constructor(
    /** The API name the handle was created with; empty for a foreign handle. */
    private val name: String,
    handle: MemorySegment,
    /** True when this instance is responsible for calling `LF_FreeData`. */
    private val owning: Boolean
) : AutoCloseable {

    private val ioLock = ReentrantReadWriteLock()

    @Volatile
    private var handle: MemorySegment = handle

    @Volatile
    private var closed: Boolean = false

    /**
     * Creates an AUTO-RECYCLED data handle.
     *
     * The handle joins the library's idle pool: if it is never freed, the pool
     * reclaims it after ten idle minutes. Use [createPermanent] instead for
     * handles that must live for the whole process.
     */
    constructor(apiName: String) : this(apiName, createNativeHandle(apiName), true)

    /** The API name this handle was created with, or `""` for a borrowed handle. */
    val apiName: String get() = name

    /** True while the handle still refers to a live native buffer. */
    val isValid: Boolean get() = !closed && !NativeTypes.isNull(handle)

    /** True when this instance owns the native handle and frees it on [close]. */
    val isOwning: Boolean get() = owning

    /** Total buffer size in bytes. */
    val size: Long
        get() {
            ioLock.readLock().lock()
            try {
                ensureOpen()
                return NativeCall.callLong(NativeMethods.LF_GetSize, handle)
            } finally {
                ioLock.readLock().unlock()
            }
        }

    /**
     * Current read/write cursor.
     *
     * ## Setting the cursor past the end
     *
     * The C header states that a position beyond the current size "implicitly
     * expands" the buffer. Measured behaviour of LingoFuse v5.05 is LAZIER than
     * that: [position] moves the cursor immediately but leaves [size] untouched,
     * and the buffer is only grown - with the gap zero-filled - by the NEXT write.
     *
     * Both readings agree on the end result (a write at that cursor produces a
     * zero-filled gap), but they differ on the intermediate state, so the binding
     * documents what the library actually does instead of what the comment says.
     * Tests assert the zero-fill, not an eager resize.
     */
    var position: Long
        get() {
            ioLock.readLock().lock()
            try {
                ensureOpen()
                return NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            } finally {
                ioLock.readLock().unlock()
            }
        }
        set(value) {
            require(value >= 0L) { "position must be non-negative: $value" }
            ioLock.writeLock().lock()
            try {
                ensureOpen()
                NativeCall.callVoid(NativeMethods.LF_SetPos, handle, value)
            } finally {
                ioLock.writeLock().unlock()
            }
        }

    /** Bytes between the cursor and the end of the buffer. */
    val remaining: Long get() = (size - position).coerceAtLeast(0L)

    /**
     * Creates a PERMANENT data handle.
     *
     * Unlike a normal handle it never enters the idle pool, so the automatic
     * reclaimer will not touch it, and [close] releases it synchronously
     * instead of merely marking it deleted.
     */
    companion object {

        /** Creates a permanent (never idle-reclaimed) data handle. */
        fun createPermanent(apiName: String): DataHandle {
            require(apiName.indexOf('\u0000') < 0) {
                "apiName must not contain an embedded NUL character"
            }
            val raw = Arena.ofConfined().use { arena ->
                NativeCall.callSeg(NativeMethods.LF_CreateData_Permanent, NativeTypes.cString(arena, apiName))
            }
            if (NativeTypes.isNull(raw)) {
                throw LingoFuseException("Failed to create a permanent data handle for API '$apiName'")
            }
            return DataHandle(apiName, raw, true)
        }

        /**
         * Wraps a raw handle that the framework owns.
         *
         * The returned instance frees nothing; passing it to application code
         * from a callback is exactly what this is for.
         */
        fun fromRaw(raw: MemorySegment, owned: Boolean): DataHandle =
            DataHandle("", raw, owned)
    }

    /**
     * Runs [block] with the raw pointer while holding the write lock.
     *
     * The write lock (not the read lock) is used because a native call may both
     * read and write the buffer - `LF_Call` advances the cursor and bumps an
     * internal usage counter. The block must not retain the pointer.
     */
    fun <T> withHandle(block: (MemorySegment) -> T): T {
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            return block(handle)
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /**
     * Releases the native handle when this instance owns it.
     *
     * For an auto-recycled handle this only marks it deleted: the pool performs
     * the actual release on its next scan. For a permanent handle the release
     * is immediate. Idempotent, and a no-op for borrowed handles.
     */
    override fun close() {
        ioLock.writeLock().lock()
        try {
            if (closed) return
            if (!owning) {
                closed = true
                return
            }
            closed = true
            val snapshot = handle
            handle = MemorySegment.NULL
            if (!NativeTypes.isNull(snapshot)) {
                NativeCall.callVoid(NativeMethods.LF_FreeData, snapshot)
            }
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /**
     * Resizes the buffer.
     *
     * The ABI does not define the contents of a newly added region, so callers
     * must overwrite it before publishing the payload. Shrinking discards the
     * tail; the cursor is untouched by the native call.
     */
    fun setSize(newSize: Long) {
        require(newSize >= 0L) { "size must be non-negative: $newSize" }
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            NativeCall.callVoid(NativeMethods.LF_SetSize, handle, newSize)
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /**
     * Returns the native buffer pointer.
     *
     * Valid only while the caller holds the handle exclusively. Any write, any
     * [setSize], or an implicit growth reallocates the buffer and leaves the
     * pointer dangling, so this is a diagnostics / advanced escape hatch -
     * prefer [readAllBytes] or [withHandle].
     */
    fun rawPointer(): MemorySegment {
        ioLock.readLock().lock()
        try {
            ensureOpen()
            return NativeCall.callSeg(NativeMethods.LF_GetBuffer, handle)
        } finally {
            ioLock.readLock().unlock()
        }
    }

    // ------------------------------------------------------------------
    // Byte-level I/O
    // ------------------------------------------------------------------

    /** Appends [data] at the cursor and returns the number of bytes written. */
    fun writeBytes(data: ByteArray): Long {
        if (data.isEmpty()) return 0L
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            return writeBytesLocked(data)
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /** Reads up to [count] bytes; a short read at end-of-buffer is not an error. */
    fun readBytes(count: Int): ByteArray {
        require(count >= 0) { "count must be non-negative: $count" }
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            return readBytesLocked(count)
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /**
     * Reads exactly [count] bytes.
     *
     * On a short read the cursor is restored and [LingoFuseIoException] is
     * thrown, so a malformed payload cannot desynchronise a decoder silently.
     */
    fun readBytesExact(count: Int): ByteArray {
        require(count >= 0) { "count must be non-negative: $count" }
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            if (count == 0) return ByteArray(0)
            val saved = NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            val buffer = readBytesLocked(count)
            if (buffer.size != count) {
                NativeCall.callVoid(NativeMethods.LF_SetPos, handle, saved)
                throw LingoFuseIoException(
                    "readBytesExact requested $count bytes but only ${buffer.size} were available",
                    "readBytesExact"
                )
            }
            return buffer
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /** Non-throwing variant of [readBytesExact]; restores the cursor on failure. */
    fun tryReadBytes(count: Int): ReadResult<ByteArray> {
        require(count >= 0) { "count must be non-negative: $count" }
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            if (count == 0) return ReadResult.success(ByteArray(0))
            val saved = NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            val buffer = readBytesLocked(count)
            if (buffer.size != count) {
                NativeCall.callVoid(NativeMethods.LF_SetPos, handle, saved)
                return ReadResult.failure()
            }
            return ReadResult.success(buffer)
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    /** Reads every byte between the cursor and the end, and advances to the end. */
    fun readAllBytes(): ByteArray {
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            val current = NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            val total = NativeCall.callLong(NativeMethods.LF_GetSize, handle)
            if (current >= total) return ByteArray(0)
            return readBytesLocked((total - current).toInt())
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    // ------------------------------------------------------------------
    // Typed writes (little-endian)
    // ------------------------------------------------------------------

    fun writeInt8(value: Byte) {
        writeBytes(byteArrayOf(value))
    }

    fun writeUInt8(value: Int) {
        writeBytes(byteArrayOf((value and 0xFF).toByte()))
    }

    fun writeInt16(value: Short) {
        writeBytes(ByteBuffer.allocate(2).order(LITTLE_ENDIAN).putShort(value).array())
    }

    fun writeUInt16(value: Int) {
        writeBytes(ByteBuffer.allocate(2).order(LITTLE_ENDIAN).putShort((value and 0xFFFF).toShort()).array())
    }

    fun writeInt32(value: Int) {
        writeBytes(ByteBuffer.allocate(4).order(LITTLE_ENDIAN).putInt(value).array())
    }

    fun writeUInt32(value: Long) {
        writeBytes(ByteBuffer.allocate(4).order(LITTLE_ENDIAN).putInt((value and 0xFFFFFFFFL).toInt()).array())
    }

    fun writeInt64(value: Long) {
        writeBytes(ByteBuffer.allocate(8).order(LITTLE_ENDIAN).putLong(value).array())
    }

    fun writeUInt64(value: Long) {
        writeBytes(ByteBuffer.allocate(8).order(LITTLE_ENDIAN).putLong(value).array())
    }

    fun writeSingle(value: Float) {
        writeBytes(ByteBuffer.allocate(4).order(LITTLE_ENDIAN).putFloat(value).array())
    }

    fun writeDouble(value: Double) {
        writeBytes(ByteBuffer.allocate(8).order(LITTLE_ENDIAN).putDouble(value).array())
    }

    /** Writes a 32-byte UID verbatim, with no terminator (symmetric with [readUid]). */
    fun writeUid(uid: ByteArray) {
        require(uid.size.toLong() == NativeTypes.UID_BYTES) {
            "uid must be exactly ${NativeTypes.UID_BYTES} bytes, got ${uid.size}"
        }
        writeBytes(uid)
    }

    // ------------------------------------------------------------------
    // Typed reads (little-endian, exact)
    // ------------------------------------------------------------------

    fun readInt8(): Byte = readBytesExact(1)[0]

    fun readUInt8(): Int = readBytesExact(1)[0].toInt() and 0xFF

    fun readInt16(): Short =
        ByteBuffer.wrap(readBytesExact(2)).order(LITTLE_ENDIAN).short

    fun readUInt16(): Int = readInt16().toInt() and 0xFFFF

    fun readInt32(): Int =
        ByteBuffer.wrap(readBytesExact(4)).order(LITTLE_ENDIAN).int

    fun readUInt32(): Long = readInt32().toLong() and 0xFFFFFFFFL

    fun readInt64(): Long =
        ByteBuffer.wrap(readBytesExact(8)).order(LITTLE_ENDIAN).long

    /** `uint64_t` does not fit a signed Long; the raw bits are returned as-is. */
    fun readUInt64(): Long = readInt64()

    fun readSingle(): Float =
        ByteBuffer.wrap(readBytesExact(4)).order(LITTLE_ENDIAN).float

    fun readDouble(): Double =
        ByteBuffer.wrap(readBytesExact(8)).order(LITTLE_ENDIAN).double

    /** Reads a fixed 32-byte UID, with no terminator handling. */
    fun readUid(): ByteArray = readBytesExact(NativeTypes.UID_BYTES.toInt())

    // ------------------------------------------------------------------
    // NUL-framed strings
    // ------------------------------------------------------------------

    /**
     * Writes [value] as UTF-8 plus one `#0` byte, in a SINGLE native write.
     *
     * Doing it in one call matters: two separate writes would let another
     * thread interleave its own payload between the text and the terminator,
     * producing a corrupt frame even though each write was well behaved.
     */
    fun writeString(value: String) {
        val utf8 = value.toByteArray(Charsets.UTF_8)
        val framed = ByteArray(utf8.size + 1)
        System.arraycopy(utf8, 0, framed, 0, utf8.size)
        framed[utf8.size] = 0
        writeBytes(framed)
    }

    /**
     * Reads a NUL-terminated UTF-8 string from the cursor.
     *
     * See the class comment for the fault-tolerant case (no terminator before
     * the end of the buffer).
     */
    fun readString(): String {
        val bytes = readStringBytes()
        return if (bytes.isEmpty()) "" else String(bytes, Charsets.UTF_8)
    }

    /**
     * Reads raw bytes up to the first `#0`, without decoding them.
     *
     * The whole operation - cursor query, buffer pointer, scan, copy, cursor
     * advance - runs under the write lock, so the pointer cannot be invalidated
     * by a concurrent writer halfway through the scan.
     */
    fun readStringBytes(): ByteArray {
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            val start = NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            val total = NativeCall.callLong(NativeMethods.LF_GetSize, handle)
            if (start >= total) return ByteArray(0)

            val buffer = NativeCall.callSeg(NativeMethods.LF_GetBuffer, handle)
            if (NativeTypes.isNull(buffer)) return ByteArray(0)

            val bounded = buffer.reinterpret(total)
            var scan = start
            while (scan < total && bounded.get(ValueLayout.JAVA_BYTE, scan) != 0.toByte()) {
                scan++
            }

            val length = (scan - start).toInt()
            val result = ByteArray(length)
            if (length > 0) {
                MemorySegment.copy(bounded, ValueLayout.JAVA_BYTE, start, result, 0, length)
            }

            // Advance past the terminator when one was found; otherwise one
            // byte past the end, mirroring the native fault-tolerant read.
            NativeCall.callVoid(
                NativeMethods.LF_SetPos,
                handle,
                if (scan < total) scan + 1 else total + 1
            )
            return result
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    // ------------------------------------------------------------------
    // Sender identity (side data injected by the transport)
    // ------------------------------------------------------------------

    /**
     * Returns the sender UID that the transport wrote into this payload.
     *
     * This is SIDE DATA, not a property of the handle: it is only meaningful on
     * the INPUT handle of a callback (or of a local call). On an output handle
     * or a self-created handle the native side returns a zero UID, which is
     * exactly what the caller gets back here.
     *
     * The 32 bytes are copied immediately; the framework releases the source
     * buffer about five seconds after the call.
     */
    fun p2pUid(): ByteArray {
        ioLock.readLock().lock()
        try {
            ensureOpen()
            val pointer = NativeCall.callSeg(NativeMethods.LF_Get_P2P_UID, handle)
            return NativeTypes.readReturnedUid(pointer)
        } finally {
            ioLock.readLock().unlock()
        }
    }

    /** Returns the sender P2P group name; same side-data rules as [p2pUid]. */
    fun p2pName(): String {
        ioLock.readLock().lock()
        try {
            ensureOpen()
            val pointer = NativeCall.callSeg(NativeMethods.LF_Get_P2P_Name, handle)
            return NativeTypes.readCString(pointer)
        } finally {
            ioLock.readLock().unlock()
        }
    }

    /**
     * Copies the whole payload into a detached ByteArray.
     *
     * The cursor is restored, so a snapshot never disturbs a partially consumed
     * handle. This is the accessor used by the async layer, which must capture
     * the payload before the framework frees the result handle.
     */
    fun snapshot(): ByteArray {
        ioLock.writeLock().lock()
        try {
            ensureOpen()
            val saved = NativeCall.callLong(NativeMethods.LF_GetPos, handle)
            try {
                NativeCall.callVoid(NativeMethods.LF_SetPos, handle, 0L)
                return readBytesLocked(NativeCall.callLong(NativeMethods.LF_GetSize, handle).toInt())
            } finally {
                NativeCall.callVoid(NativeMethods.LF_SetPos, handle, saved)
            }
        } finally {
            ioLock.writeLock().unlock()
        }
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    private fun writeBytesLocked(data: ByteArray): Long {
        Arena.ofConfined().use { arena ->
            val buffer = arena.allocate(data.size.toLong())
            MemorySegment.copy(data, 0, buffer, ValueLayout.JAVA_BYTE, 0L, data.size)
            val written = NativeCall.callLong(
                NativeMethods.LF_WriteBuffer, handle, buffer, data.size.toLong()
            )
            if (written != data.size.toLong()) {
                throw LingoFuseIoException(
                    "writeBytes requested ${data.size} bytes but only $written were written",
                    "writeBytes"
                )
            }
            return written
        }
    }

    private fun readBytesLocked(count: Int): ByteArray {
        if (count == 0) return ByteArray(0)
        Arena.ofConfined().use { arena ->
            val buffer = arena.allocate(count.toLong())
            val read = NativeCall.callLong(
                NativeMethods.LF_ReadBuffer, handle, buffer, count.toLong()
            )
            if (read <= 0L) return ByteArray(0)
            val out = ByteArray(read.toInt())
            MemorySegment.copy(buffer, ValueLayout.JAVA_BYTE, 0L, out, 0, out.size)
            return out
        }
    }

    private fun ensureOpen() {
        if (closed || NativeTypes.isNull(handle)) {
            throw LingoFuseObjectDisposedException("DataHandle")
        }
    }

    override fun toString(): String =
        "DataHandle(api='$name', size=${if (closed) -1 else size}, owning=$owning)"
}

/**
 * Result of a non-throwing read.
 *
 * Recovery-style APIs in this binding ([DataHandle.tryReadBytes],
 * [LfIo.tryReadJson]) return this instead of throwing, because "the peer sent
 * fewer bytes than the schema wanted" is a normal, expected condition for a
 * probe - not a programming error.
 */
class ReadResult<T> private constructor(
    val isOk: Boolean,
    val value: T?
) {
    companion object {
        fun <T> success(value: T): ReadResult<T> = ReadResult(true, value)
        fun <T> failure(): ReadResult<T> = ReadResult(false, null)
    }
}

/** Creates the native handle behind the public [DataHandle] constructor. */
private fun createNativeHandle(apiName: String): MemorySegment {
    require(apiName.indexOf('\u0000') < 0) {
        "apiName must not contain an embedded NUL character"
    }
    val raw = Arena.ofConfined().use { arena ->
        NativeCall.callSeg(NativeMethods.LF_CreateData, NativeTypes.cString(arena, apiName))
    }
    if (NativeTypes.isNull(raw)) {
        throw LingoFuseException("Failed to create a data handle for API '$apiName'")
    }
    return raw
}

/** Little-endian byte order, used by every typed accessor. */
private val LITTLE_ENDIAN: ByteOrder = ByteOrder.LITTLE_ENDIAN
