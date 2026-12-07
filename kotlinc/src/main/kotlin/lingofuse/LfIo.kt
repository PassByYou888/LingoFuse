package lingofuse

import lingofuse.errors.LingoFuseException

/**
 * The single place where Kotlin values become LingoFuse payload bytes.
 *
 * ## Framing
 *
 * Every textual payload on a data handle is
 *
 * ```
 * [UTF-8 bytes][one NUL byte]
 * ```
 *
 * The terminator is what makes a payload self-delimiting when several values
 * share one buffer, and what the Pascal reader scans for. Reading is
 * fault-tolerant: when no NUL exists before the end of the buffer the whole
 * remainder is returned, which is what keeps HTTP bridges (that forward raw JSON
 * without a terminator) working.
 *
 * ## Atomicity
 *
 * [writeStringBytes] performs the data write and the terminator write under one
 * acquisition of the handle's write lock. Without that, two encoding threads
 * could interleave and produce `[dataA][dataB][NUL_A][NUL_B]`.
 *
 * ## JSON
 *
 * [writeJson] and [readJson] go through [JsonValue], so the compact,
 * non-ASCII-literal policy documented there applies to every JSON payload the
 * binding produces.
 */
object LfIo {

    /** The terminator byte used by every textual payload. */
    const val NUL_BYTE: Byte = 0

    // ------------------------------------------------------------------
    // String I/O
    // ------------------------------------------------------------------

    /** Writes [value] as UTF-8 plus a NUL terminator. */
    fun writeString(handle: DataHandle, value: String) = handle.writeString(value)

    /** Reads a NUL-terminated UTF-8 string; `""` at end-of-buffer. */
    fun readString(handle: DataHandle): String = handle.readString()

    /**
     * Writes raw bytes plus a NUL terminator.
     *
     * Embedded NUL bytes inside [data] are preserved: the frame ends at the
     * appended terminator, not at the first NUL of the payload.
     */
    fun writeStringBytes(handle: DataHandle, data: ByteArray) {
        val framed = ByteArray(data.size + 1)
        System.arraycopy(data, 0, framed, 0, data.size)
        framed[data.size] = NUL_BYTE
        // A single write keeps the payload and its terminator adjacent on the wire.
        handle.writeBytes(framed)
    }

    /** Reads bytes up to the first NUL, undecoded. */
    fun readStringBytes(handle: DataHandle): ByteArray = handle.readStringBytes()

    /** Reads every remaining byte, without terminator handling. */
    fun readAllBytes(handle: DataHandle): ByteArray = handle.readAllBytes()

    // ------------------------------------------------------------------
    // JSON text
    // ------------------------------------------------------------------

    /** Serializes [value] to compact JSON text (no terminator, no newline). */
    fun dumpsJson(value: JsonValue): String = value.toJson()

    /** Serializes any supported Kotlin value to compact JSON text. */
    fun dumpsJson(value: Any?): String = JsonValue.of(value).toJson()

    /** Parses JSON text; throws [LingoFuseException] on malformed input. */
    fun loadsJson(text: String): JsonValue = JsonValue.parse(text)

    // ------------------------------------------------------------------
    // JSON payloads
    // ------------------------------------------------------------------

    /** Writes [value] as compact UTF-8 JSON plus a NUL terminator. */
    fun writeJson(handle: DataHandle, value: JsonValue) {
        writeStringBytes(handle, value.toJson().toByteArray(Charsets.UTF_8))
    }

    /** Converts [value] with [JsonValue.of] and writes it as a JSON payload. */
    fun writeJson(handle: DataHandle, value: Any?) {
        writeJson(handle, JsonValue.of(value))
    }

    /**
     * Writes already-serialized JSON text without re-parsing it.
     *
     * Use this when forwarding a payload from one peer to another: a parse plus
     * re-serialize would rewrite number formatting and key order for no reason.
     */
    fun writeRawJson(handle: DataHandle, jsonText: String) {
        writeStringBytes(handle, jsonText.toByteArray(Charsets.UTF_8))
    }

    /**
     * Reads a JSON payload.
     *
     * @return null when the buffer holds no bytes at all ("no result" in every
     *         LingoFuse binding), otherwise the parsed value. Note that the JSON
     *         literal `null` parses to [JsonValue.Null], which is NOT the same
     *         as this method returning null.
     */
    fun readJson(handle: DataHandle): JsonValue? {
        val raw = readStringBytes(handle)
        if (raw.isEmpty()) return null
        return loadsJson(String(raw, Charsets.UTF_8))
    }

    /**
     * Reads a JSON payload as text, or null when the buffer is empty.
     *
     * Keeps the exact bytes the peer sent, which is what a proxy or a logging
     * layer wants.
     */
    fun readRawJson(handle: DataHandle): String? {
        val raw = readStringBytes(handle)
        if (raw.isEmpty()) return null
        return String(raw, Charsets.UTF_8)
    }

    /**
     * Non-throwing [readJson].
     *
     * The cursor advances either way, which is the only sensible behaviour for a
     * probe: leaving the cursor parked on a payload that failed to parse would
     * make the next read return the same garbage.
     */
    fun tryReadJson(handle: DataHandle): ReadResult<JsonValue> {
        val raw = readStringBytes(handle)
        if (raw.isEmpty()) return ReadResult.failure()
        return try {
            ReadResult.success(loadsJson(String(raw, Charsets.UTF_8)))
        } catch (_: LingoFuseException) {
            ReadResult.failure()
        }
    }
}
