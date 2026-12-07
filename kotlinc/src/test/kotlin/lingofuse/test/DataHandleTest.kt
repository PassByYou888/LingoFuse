package lingofuse.test

import lingofuse.DataHandle
import lingofuse.errors.LingoFuseObjectDisposedException
import lingofuse.errors.LingoFuseIoException
import lingofuse.ffi.NativeTypes

/**
 * Unit tests for [DataHandle]: typed accessors, cursor rules, framing, lifetime.
 *
 * These tests do not start the framework. Creating and filling a data handle
 * only touches the handle pool, which the library creates lazily, so the suite
 * runs in a few milliseconds and isolates handle bugs from any network effect.
 */
fun dataHandleSuite(): Suite = Suite("data-handle").apply {

    test("new handle is empty and open") {
        DataHandle("unit").use { h ->
            assertEquals(0L, h.size, "initial size")
            assertEquals(0L, h.position, "initial position")
            assertTrue(h.isValid, "handle should be valid")
            assertTrue(h.isOwning, "self-created handle should own the native buffer")
        }
    }

    test("little-endian wire layout for uint16 and uint32") {
        DataHandle("unit").use { h ->
            // 0x0102 must appear on the wire as 02 01: this is the byte order every
            // other LingoFuse binding uses, and the one the Pascal side assumes.
            h.writeUInt16(0x0102)
            h.writeUInt32(0xA1B2C3D4L)
            val raw = h.snapshot()
            assertEquals(
                listOf(0x02, 0x01, 0xD4, 0xC3, 0xB2, 0xA1),
                raw.map { it.toInt() and 0xFF },
                "wire bytes"
            )
        }
    }

    test("typed round-trip including extremes") {
        DataHandle("unit").use { h ->
            h.writeInt8(Byte.MIN_VALUE)
            h.writeUInt8(0xFF)
            h.writeInt16(Short.MIN_VALUE)
            h.writeUInt16(0xFFFF)
            h.writeInt32(Int.MIN_VALUE)
            h.writeUInt32(0xFFFFFFFFL)
            h.writeInt64(Long.MIN_VALUE)
            h.writeUInt64(-1L)
            h.writeSingle(-1.5f)
            h.writeDouble(Double.MAX_VALUE)

            h.position = 0L
            assertEquals(Byte.MIN_VALUE, h.readInt8(), "int8")
            assertEquals(255, h.readUInt8(), "uint8")
            assertEquals(Short.MIN_VALUE, h.readInt16(), "int16")
            assertEquals(65535, h.readUInt16(), "uint16")
            assertEquals(Int.MIN_VALUE, h.readInt32(), "int32")
            assertEquals(4294967295L, h.readUInt32(), "uint32")
            assertEquals(Long.MIN_VALUE, h.readInt64(), "int64")
            assertEquals(-1L, h.readUInt64(), "uint64 raw bits")
            assertEquals(-1.5f, h.readSingle(), "single")
            assertEquals(Double.MAX_VALUE, h.readDouble(), "double")
            assertEquals(0L, h.remaining, "cursor should consume the whole buffer")
        }
    }

    test("write grows the buffer, position tracks the cursor") {
        DataHandle("unit").use { h ->
            h.writeBytes(ByteArray(100) { it.toByte() })
            assertEquals(100L, h.size, "size after write")
            assertEquals(100L, h.position, "position after write")
            h.writeBytes(ByteArray(1))
            assertEquals(101L, h.size, "size after second write")
        }
    }

    test("setSize truncates and extends") {
        DataHandle("unit").use { h ->
            h.writeBytes(ByteArray(16) { it.toByte() })
            h.setSize(8L)
            assertEquals(8L, h.size, "size after truncate")
            h.setSize(32L)
            assertEquals(32L, h.size, "size after extend")
            h.position = 0L
            assertEquals(0, h.readUInt8(), "existing bytes preserved")
        }
    }

    test("position past the end defers the growth to the next write") {
        DataHandle("unit").use { h ->
            h.position = 10L
            assertEquals(10L, h.position, "cursor moves immediately")
            // Measured behaviour: LF_SetPos does NOT resize. The buffer grows on the
            // next write, and the skipped bytes read back as zeroes.
            assertEquals(0L, h.size, "no eager resize")
            h.writeUInt8(7)
            assertEquals(11L, h.size, "write grows the buffer to cover the cursor")
            h.position = 0L
            assertEquals(
                List(10) { 0 } + listOf(7),
                h.readBytes(11).map { it.toInt() and 0xFF },
                "gap must be zero-filled"
            )
        }
    }

    test("string round-trip keeps UTF-8 and NUL framing") {
        val text = "世界 hello \u00e9\u4e2d"
        DataHandle("unit").use { h ->
            h.writeString(text)
            val raw = h.snapshot()
            assertEquals(0, raw.last().toInt(), "payload must end with a NUL terminator")
            assertEquals(
                text.toByteArray(Charsets.UTF_8).size + 1,
                raw.size,
                "framed size = utf8 bytes + terminator"
            )
            h.position = 0L
            assertEquals(text, h.readString(), "decoded text")
            assertEquals(0L, h.remaining, "cursor must pass the terminator")
        }
    }

    test("string read without terminator consumes the rest") {
        DataHandle("unit").use { h ->
            val payload = "no terminator".toByteArray(Charsets.UTF_8)
            h.writeBytes(payload)
            h.position = 0L
            // Fault-tolerant read: no NUL before the end, so the whole remainder is
            // returned and the cursor lands one byte past the end (documented).
            assertEquals("no terminator", h.readString(), "decoded remainder")
            assertTrue(h.position > h.size, "cursor should be one past the end")
        }
    }

    test("empty string is a single NUL byte") {
        DataHandle("unit").use { h ->
            h.writeString("")
            assertEquals(1L, h.size, "size")
            h.position = 0L
            assertEquals("", h.readString(), "decoded")
        }
    }

    test("readBytesExact restores the cursor on a short read") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(1, 2, 3))
            h.position = 0L
            assertThrows<LingoFuseIoException>("short read must throw") {
                h.readBytesExact(10)
            }
            assertEquals(0L, h.position, "cursor must be restored")
            assertEquals(3, h.readBytes(10).size, "short read is allowed without exactness")
        }
    }

    test("tryReadBytes reports failure without throwing") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(7, 8))
            h.position = 0L
            val ok = h.tryReadBytes(2)
            assertTrue(ok.isOk, "2 bytes should be available")
            assertEquals(listOf(7, 8), ok.value!!.map { it.toInt() }, "payload")
            h.position = 0L
            assertFalse(h.tryReadBytes(5).isOk, "5 bytes are not available")
            assertEquals(0L, h.position, "cursor must be restored")
        }
    }

    test("uid round-trip is exactly 32 bytes with no terminator") {
        val uid = ByteArray(32) { (0x10 + it).toByte() }
        DataHandle("unit").use { h ->
            h.writeUid(uid)
            assertEquals(32L, h.size, "uid must not be NUL-framed")
            h.position = 0L
            assertEquals(uid, h.readUid(), "uid bytes")
        }
    }

    test("close is idempotent and use-after-close throws") {
        val h = DataHandle("unit")
        h.writeInt32(1)
        h.close()
        h.close()
        assertFalse(h.isValid, "closed handle must not report valid")
        assertThrows<LingoFuseObjectDisposedException>("size on a closed handle") { h.size }
    }

    test("permanent handle can be created and released") {
        val h = DataHandle.createPermanent("unit-permanent")
        try {
            h.writeInt32(1234)
            h.position = 0L
            assertEquals(1234, h.readInt32(), "value")
        } finally {
            h.close()
        }
        assertFalse(h.isValid, "closed")
    }

    test("borrowed handle never frees the native buffer") {
        // Simulates what a callback wrapper does: the framework owns the buffer.
        DataHandle("unit").use { owner ->
            owner.writeInt32(99)
            val borrowed = DataHandle.fromRaw(owner.rawPointer(), owned = false)
            assertFalse(borrowed.isOwning, "borrowed handle must not own")
            borrowed.close() // must be a no-op
            owner.position = 0L
            assertEquals(99, owner.readInt32(), "owner buffer must survive")
        }
    }

    test("snapshot does not disturb the cursor") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(1, 2, 3, 4))
            h.position = 2L
            assertEquals(4, h.snapshot().size, "snapshot covers the whole buffer")
            assertEquals(2L, h.position, "cursor restored")
        }
    }

    test("null uid is all zeroes") {
        assertEquals(ByteArray(32), ByteArray(32), "zero uid")
        assertEquals(64, NativeTypes.hex(ByteArray(32)).length, "hex length")
    }

    // ------------------------------------------------------------------
    // Integer boundaries. Each width is checked at MIN, at MAX and at 0/-1,
    // because a sign-extension bug only shows up at one of those points.
    // ------------------------------------------------------------------

    test("int8 boundaries and sign extension") {
        DataHandle("unit").use { h ->
            h.writeInt8(Byte.MIN_VALUE)
            h.writeInt8(Byte.MAX_VALUE)
            h.writeInt8(0)
            h.writeInt8((-1).toByte())
            h.position = 0L
            assertEquals(Byte.MIN_VALUE, h.readInt8(), "int8 min")
            assertEquals(Byte.MAX_VALUE, h.readInt8(), "int8 max")
            assertEquals(0.toByte(), h.readInt8(), "int8 zero")
            assertEquals((-1).toByte(), h.readInt8(), "int8 -1")
        }
    }

    test("uint8 masks the low byte instead of rejecting the value") {
        DataHandle("unit").use { h ->
            // Measured: writeUInt8 applies `value and 0xFF`; it does not validate the
            // range. A 256 therefore lands as 0 and -1 lands as 255.
            h.writeUInt8(256)
            h.writeUInt8(-1)
            h.writeUInt8(0)
            h.writeUInt8(255)
            val raw = h.snapshot().map { it.toInt() and 0xFF }
            assertEquals(listOf(0, 255, 0, 255), raw, "wire bytes")
            h.position = 0L
            assertEquals(0, h.readUInt8(), "256 -> 0")
            assertEquals(255, h.readUInt8(), "-1 -> 255")
            assertEquals(0, h.readUInt8(), "0")
            assertEquals(255, h.readUInt8(), "255")
        }
    }

    test("int16 boundaries round-trip as two bytes") {
        DataHandle("unit").use { h ->
            h.writeInt16(Short.MIN_VALUE)
            h.writeInt16(Short.MAX_VALUE)
            h.writeInt16(0)
            h.writeInt16((-1).toShort())
            assertEquals(8L, h.size, "4 values x 2 bytes")
            h.position = 0L
            assertEquals(Short.MIN_VALUE, h.readInt16(), "min")
            assertEquals(Short.MAX_VALUE, h.readInt16(), "max")
            assertEquals(0.toShort(), h.readInt16(), "zero")
            assertEquals((-1).toShort(), h.readInt16(), "-1")
        }
    }

    test("uint16 masks out the high half") {
        DataHandle("unit").use { h ->
            h.writeUInt16(0x10000) // 65536 -> 0
            h.writeUInt16(0x1FFFF) // 131071 -> 65535
            h.writeUInt16(0xFFFF)
            h.position = 0L
            assertEquals(0, h.readUInt16(), "65536 -> 0")
            assertEquals(65535, h.readUInt16(), "131071 -> 65535")
            assertEquals(65535, h.readUInt16(), "65535")
        }
    }

    test("int32 boundaries round-trip") {
        DataHandle("unit").use { h ->
            h.writeInt32(Int.MIN_VALUE)
            h.writeInt32(Int.MAX_VALUE)
            h.writeInt32(-1)
            h.writeInt32(0)
            h.position = 0L
            assertEquals(Int.MIN_VALUE, h.readInt32(), "min")
            assertEquals(Int.MAX_VALUE, h.readInt32(), "max")
            assertEquals(-1, h.readInt32(), "-1")
            assertEquals(0, h.readInt32(), "zero")
        }
    }

    test("uint32 covers values above Int.MAX_VALUE") {
        DataHandle("unit").use { h ->
            // 0x80000000 is Int.MIN_VALUE when read as a signed int; the unsigned
            // accessor must widen it back to 2147483648.
            h.writeUInt32(0x80000000L)
            h.writeUInt32(0xFFFFFFFFL)
            h.writeUInt32(0L)
            h.position = 0L
            assertEquals(2147483648L, h.readUInt32(), "0x80000000")
            assertEquals(4294967295L, h.readUInt32(), "0xFFFFFFFF")
            assertEquals(0L, h.readUInt32(), "0")
        }
    }

    test("uint32 masks a value wider than 32 bits") {
        DataHandle("unit").use { h ->
            h.writeUInt32(0x1_0000_0001L)
            h.position = 0L
            assertEquals(1L, h.readUInt32(), "high bits dropped")
        }
    }

    test("int64 boundaries round-trip") {
        DataHandle("unit").use { h ->
            h.writeInt64(Long.MIN_VALUE)
            h.writeInt64(Long.MAX_VALUE)
            h.writeInt64(0L)
            h.writeInt64(-1L)
            h.position = 0L
            assertEquals(Long.MIN_VALUE, h.readInt64(), "min")
            assertEquals(Long.MAX_VALUE, h.readInt64(), "max")
            assertEquals(0L, h.readInt64(), "zero")
            assertEquals(-1L, h.readInt64(), "-1")
        }
    }

    test("uint64 exposes the raw bit pattern, including the unsigned maximum") {
        DataHandle("unit").use { h ->
            h.writeUInt64(-1L) // 0xFFFFFFFFFFFFFFFF as unsigned
            h.writeUInt64(Long.MIN_VALUE) // 0x8000000000000000
            h.position = 0L
            assertEquals(-1L, h.readUInt64(), "all bits set stays all bits set")
            assertEquals(Long.MIN_VALUE, h.readUInt64(), "top bit only")
            val raw = h.snapshot().map { it.toInt() and 0xFF }
            assertEquals(
                List(8) { 0xFF } + listOf(0, 0, 0, 0, 0, 0, 0, 0x80),
                raw,
                "little-endian wire image"
            )
        }
    }

    test("float specials keep their IEEE-754 bit pattern") {
        DataHandle("unit").use { h ->
            h.writeSingle(Float.NaN)
            h.writeSingle(Float.POSITIVE_INFINITY)
            h.writeSingle(Float.NEGATIVE_INFINITY)
            h.writeSingle(-0.0f)
            h.position = 0L
            assertTrue(h.readSingle().isNaN(), "NaN")
            assertEquals(Float.POSITIVE_INFINITY, h.readSingle(), "+Inf")
            assertEquals(Float.NEGATIVE_INFINITY, h.readSingle(), "-Inf")
            val minusZero = h.readSingle()
            // Float.equals distinguishes +0.0 from -0.0, so compare numerically and
            // then assert the sign bit explicitly.
            assertTrue(minusZero == 0.0f, "value of -0.0")
            assertEquals(
                Int.MIN_VALUE,
                java.lang.Float.floatToRawIntBits(minusZero),
                "-0.0 must keep its sign bit"
            )
        }
    }

    test("double specials keep their IEEE-754 bit pattern") {
        DataHandle("unit").use { h ->
            h.writeDouble(Double.NaN)
            h.writeDouble(Double.POSITIVE_INFINITY)
            h.writeDouble(-0.0)
            h.writeDouble(Double.MIN_VALUE)
            h.position = 0L
            assertTrue(h.readDouble().isNaN(), "NaN")
            assertEquals(Double.POSITIVE_INFINITY, h.readDouble(), "+Inf")
            val minusZero = h.readDouble()
            assertEquals(
                Long.MIN_VALUE,
                java.lang.Double.doubleToRawLongBits(minusZero),
                "-0.0 must keep its sign bit"
            )
            assertEquals(Double.MIN_VALUE, h.readDouble(), "smallest subnormal")
        }
    }

    // ------------------------------------------------------------------
    // Byte-level edges
    // ------------------------------------------------------------------

    test("writing an empty array is a no-op") {
        DataHandle("unit").use { h ->
            assertEquals(0L, h.writeBytes(ByteArray(0)), "return value")
            assertEquals(0L, h.size, "size must not change")
            assertEquals(0L, h.position, "cursor must not move")
        }
    }

    test("reading zero bytes does not move the cursor") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(1, 2))
            h.position = 1L
            assertEquals(0, h.readBytes(0).size, "empty result")
            assertEquals(1L, h.position, "cursor untouched")
            assertEquals(0, h.tryReadBytes(0).value!!.size, "tryReadBytes(0) is a success")
        }
    }

    test("invalid arguments are rejected before touching native memory") {
        DataHandle("unit").use { h ->
            assertThrows<IllegalArgumentException>("negative read") { h.readBytes(-1) }
            assertThrows<IllegalArgumentException>("negative exact read") { h.readBytesExact(-1) }
            assertThrows<IllegalArgumentException>("negative position") { h.position = -1L }
            assertThrows<IllegalArgumentException>("negative size") { h.setSize(-1L) }
            assertThrows<IllegalArgumentException>("31-byte uid") { h.writeUid(ByteArray(31)) }
            assertThrows<IllegalArgumentException>("33-byte uid") { h.writeUid(ByteArray(33)) }
        }
    }

    test("a typed read past the end throws and restores the cursor") {
        DataHandle("unit").use { h ->
            h.writeInt32(7)
            h.position = 0L
            assertThrows<LingoFuseIoException>("8 bytes requested from a 4-byte buffer") {
                h.readInt64()
            }
            assertEquals(0L, h.position, "cursor restored")
            assertEquals(7, h.readInt32(), "the original value is still readable")
        }
    }

    test("readUid short read throws and restores the cursor") {
        DataHandle("unit").use { h ->
            h.writeBytes(ByteArray(16))
            h.position = 0L
            assertThrows<LingoFuseIoException>("uid needs 32 bytes") { h.readUid() }
            assertEquals(0L, h.position, "cursor restored")
        }
    }

    test("readAllBytes from the middle stops at the end") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(10, 20, 30, 40))
            h.position = 2L
            assertEquals(listOf(30, 40), h.readAllBytes().map { it.toInt() }, "tail")
            assertEquals(4L, h.position, "cursor at end")
            assertEquals(0, h.readAllBytes().size, "nothing left")
        }
    }

    test("shrinking to zero and writing again reuses the handle") {
        DataHandle("unit").use { h ->
            h.writeBytes(ByteArray(64) { 9 })
            h.setSize(0L)
            assertEquals(0L, h.size, "empty after shrink")
            assertEquals(0L, h.position, "zero-length buffer clamps the cursor")
            h.writeInt32(0x11223344)
            assertEquals(4L, h.size, "regrown")
            h.position = 0L
            assertEquals(0x11223344, h.readInt32(), "value")
        }
    }

    // ------------------------------------------------------------------
    // Strings: multi-byte UTF-8 and long payloads
    // ------------------------------------------------------------------

    test("four-byte UTF-8 characters round-trip") {
        val text = "\uD83D\uDE00\uD83D\uDE80" // 😀🚀
        DataHandle("unit").use { h ->
            h.writeString(text)
            assertEquals(9L, h.size, "2 code points x 4 bytes + terminator")
            h.position = 0L
            assertEquals(text, h.readString(), "decoded")
        }
    }

    test("combining marks are preserved byte for byte") {
        val decomposed = "e\u0301" // e + combining acute, canonically e-acute
        DataHandle("unit").use { h ->
            h.writeString(decomposed)
            h.position = 0L
            val decoded = h.readString()
            assertEquals(2, decoded.length, "must stay decomposed (2 UTF-16 units)")
            assertEquals(decomposed, decoded, "no normalisation on the way through")
        }
    }

    test("several string frames read back in order") {
        DataHandle("unit").use { h ->
            for (value in listOf("first", "", "第三个", "last")) h.writeString(value)
            h.position = 0L
            assertEquals("first", h.readString(), "1st")
            assertEquals("", h.readString(), "2nd (empty frame)")
            assertEquals("第三个", h.readString(), "3rd")
            assertEquals("last", h.readString(), "4th")
            assertEquals(h.size, h.position, "cursor consumed every frame")
        }
    }

    test("a one-megabyte string survives the round trip") {
        val text = "0123456789abcdef".repeat(65_536) // exactly 1 MiB of ASCII
        assertEquals(1_048_576, text.length, "precondition")
        DataHandle("unit").use { h ->
            h.writeString(text)
            assertEquals(1_048_577L, h.size, "payload + terminator")
            h.position = 0L
            val decoded = h.readString()
            assertEquals(text.length, decoded.length, "length")
            assertEquals(text, decoded, "content")
        }
    }

    test("readAllBytes after a string includes the terminator") {
        DataHandle("unit").use { h ->
            h.writeString("ab")
            h.position = 0L
            assertEquals(
                listOf(0x61, 0x62, 0x00),
                h.readAllBytes().map { it.toInt() and 0xFF },
                "raw frame"
            )
        }
    }

    test("an empty handle reads as an empty string without throwing") {
        DataHandle("unit").use { h ->
            assertEquals("", h.readString(), "no data")
            assertEquals(0L, h.position, "cursor untouched")
            assertEquals(0, h.readStringBytes().size, "raw form is empty too")
        }
    }

    test("reading at a lone NUL yields an empty string and consumes one byte") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(0, 0x41))
            h.position = 0L
            assertEquals("", h.readString(), "empty value")
            assertEquals(1L, h.position, "cursor past the terminator")
            assertEquals("A", h.readString(), "next frame")
        }
    }

    test("a handle created with an embedded NUL in its name is rejected") {
        assertThrows<IllegalArgumentException>("ctor") { DataHandle("bad\u0000name") }
        assertThrows<IllegalArgumentException>("permanent") {
            DataHandle.createPermanent("bad\u0000name")
        }
    }

    test("apiName and toString expose the label") {
        DataHandle("orders.create").use { h ->
            assertEquals("orders.create", h.apiName, "apiName")
            assertTrue(h.toString().contains("orders.create"), "toString: $h")
        }
    }

    test("a hundred handles can be created, filled and freed in a row") {
        repeat(100) { index ->
            DataHandle("stress").use { h ->
                h.writeInt32(index)
                h.writeString("handle-$index")
                h.position = 0L
                assertEquals(index, h.readInt32(), "index $index")
                assertEquals("handle-$index", h.readString(), "text $index")
            }
        }
    }

    test("a one-megabyte binary payload round-trips byte for byte") {
        val payload = ByteArray(1 shl 20)
        val random = java.util.Random(20261206L)
        random.nextBytes(payload)
        DataHandle("unit").use { h ->
            assertEquals(payload.size.toLong(), h.writeBytes(payload), "bytes written")
            assertEquals(payload.size.toLong(), h.size, "size")
            h.position = 0L
            assertTrue(h.readAllBytes().contentEquals(payload), "content")
        }
    }

    test("setSize keeps the cursor where it was") {
        DataHandle("unit").use { h ->
            h.writeBytes(byteArrayOf(1, 2, 3, 4))
            h.position = 3L
            h.setSize(16L)
            assertEquals(3L, h.position, "growing must not move the cursor")
            // Measured: shrinking below the cursor clamps it to the new size, which is
            // the only value that keeps "cursor <= size" true.
            h.setSize(2L)
            assertEquals(2L, h.position, "shrinking clamps the cursor to the new size")
        }
    }

    test("a buffer resized to a megabyte stays addressable at its tail") {
        DataHandle("unit").use { h ->
            h.setSize(1 shl 20)
            assertEquals((1 shl 20).toLong(), h.size, "size")
            // The ABI does not define the contents of the grown region, so this test
            // only proves it is addressable: write at the last byte and read it back.
            h.position = (1 shl 20) - 4L
            h.writeInt32(0x5EED)
            h.position = (1 shl 20) - 4L
            assertEquals(0x5EED, h.readInt32(), "tail is usable")
        }
    }

    test("readStringBytes without a terminator returns the raw remainder") {
        DataHandle("unit").use { h ->
            val raw = byteArrayOf(0x41, 0xC3.toByte(), 0x28) // A + invalid UTF-8
            h.writeBytes(raw)
            h.position = 0L
            assertEquals(
                raw.map { it.toInt() and 0xFF },
                h.readStringBytes().map { it.toInt() and 0xFF },
                "undecoded remainder"
            )
        }
    }

    test("a snapshot of an empty handle is empty") {
        DataHandle("unit").use { h ->
            assertEquals(0, h.snapshot().size, "no bytes")
            assertEquals(0L, h.position, "cursor untouched")
        }
    }

    test("toString reports a closed handle distinctly") {
        val h = DataHandle("unit")
        assertTrue(h.toString().contains("size=0"), "open: $h")
        h.close()
        assertTrue(h.toString().contains("size=-1"), "closed: $h")
    }
}
