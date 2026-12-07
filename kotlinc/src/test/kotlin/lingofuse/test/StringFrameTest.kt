package lingofuse.test

import lingofuse.DataHandle
import lingofuse.LfIo

/**
 * String framing, probed far beyond the happy path.
 *
 * Every LingoFuse payload that carries text is `[UTF-8][NUL]`. That single rule
 * has a surprising number of consequences, and each one is a real defect when it
 * goes wrong:
 *
 *  - one, two, three and four byte UTF-8 sequences (the last one is where a
 *    length-taken-from-`String.length` bug shows up),
 *  - an embedded NUL, which silently truncates the value,
 *  - a missing terminator, which must still be readable (HTTP bridges),
 *  - invalid UTF-8, which must not throw out of a reader,
 *  - payloads of a megabyte, where an `int`/`long` mix-up overflows.
 *
 * The suite is deliberately separate from `data-handle`: framing bugs are a
 * different family from numeric-accessor bugs, and a failure here should point
 * at one place.
 */
fun stringFrameSuite(): Suite = Suite("string-frame").apply {

    test("ASCII, Latin-1, BMP and astral characters each frame correctly") {
        val samples = listOf(
            "A" to 1,           // 1 byte
            "\u00e9" to 2,      // é
            "\u4e16" to 3,      // 世
            "\uD83D\uDE00" to 4 // 😀
        )
        for ((text, width) in samples) {
            DataHandle("frame").use { h ->
                h.writeString(text)
                assertEquals((width + 1).toLong(), h.size, "frame size for ${text.length} unit(s)")
                h.position = 0L
                assertEquals(text, h.readString(), "round-trip")
            }
        }
    }

    test("a mixed multi-byte string is framed as the sum of its code point widths") {
        val text = "a\u00e9\u4e16\uD83D\uDE00" // 1 + 2 + 3 + 4
        DataHandle("frame").use { h ->
            h.writeString(text)
            assertEquals(11L, h.size, "10 UTF-8 bytes + terminator")
            h.position = 0L
            assertEquals(text, h.readString(), "content")
        }
    }

    test("an emoji ZWJ sequence keeps every code point") {
        // Family emoji: man + ZWJ + woman + ZWJ + girl. Each face is 4 UTF-8 bytes
        // and each zero-width joiner is 3, so the whole sequence is 18 bytes.
        val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67"
        DataHandle("frame").use { h ->
            h.writeString(family)
            assertEquals(19L, h.size, "18 UTF-8 bytes + terminator")
            h.position = 0L
            assertEquals(family, h.readString(), "no code point lost")
        }
    }

    test("an empty string is a single NUL byte, not zero bytes") {
        DataHandle("frame").use { h ->
            h.writeString("")
            assertEquals(1L, h.size, "one terminator")
            assertEquals(
                listOf(0),
                h.snapshot().map { it.toInt() and 0xFF },
                "the frame is exactly 00"
            )
            h.position = 0L
            assertEquals("", h.readString(), "decodes to empty")
            assertEquals(1L, h.position, "cursor consumed the terminator")
        }
    }

    test("an embedded NUL truncates the value at the first NUL") {
        // writeString does not reject an embedded NUL; the reader stops at the first
        // one. This is the documented reason a binary blob must not travel through
        // the string codec.
        DataHandle("frame").use { h ->
            h.writeString("a\u0000b")
            assertEquals(4L, h.size, "3 bytes of text + terminator")
            h.position = 0L
            assertEquals("a", h.readString(), "reader stops at the embedded NUL")
            assertEquals(2L, h.position, "cursor is past the embedded NUL")
            assertEquals("b", h.readString(), "the tail looks like another frame")
        }
    }

    test("a frame without a terminator yields the whole remainder") {
        DataHandle("frame").use { h ->
            h.writeBytes("tail only".toByteArray(Charsets.UTF_8))
            h.position = 0L
            assertEquals("tail only", h.readString(), "fault-tolerant read")
            assertEquals(h.size + 1, h.position, "cursor moves one past the end")
            assertEquals(0L, h.remaining, "nothing remains")
        }
    }

    test("reading at or past the end yields an empty string") {
        DataHandle("frame").use { h ->
            h.writeString("x")
            h.position = h.size
            assertEquals("", h.readString(), "at end")
            h.position = h.size + 5
            assertEquals("", h.readString(), "past end")
        }
    }

    test("invalid UTF-8 decodes with replacement characters instead of throwing") {
        DataHandle("frame").use { h ->
            // 0xFF is never valid in UTF-8. String(bytes, UTF_8) substitutes U+FFFD.
            h.writeBytes(byteArrayOf(0x41, 0xFF.toByte(), 0x42, 0x00))
            h.position = 0L
            val text = h.readString()
            assertEquals('A', text[0], "leading ASCII survives")
            assertEquals('\uFFFD', text[1], "invalid byte becomes U+FFFD")
            assertEquals('B', text[2], "trailing ASCII survives")
        }
    }

    test("writeStringBytes preserves binary NULs and appends its own terminator") {
        DataHandle("frame").use { h ->
            val payload = byteArrayOf(1, 0, 2, 0, 3)
            LfIo.writeStringBytes(h, payload)
            assertEquals(6L, h.size, "payload + terminator")
            assertEquals(
                payload.map { it.toInt() } + 0,
                h.snapshot().map { it.toInt() },
                "bytes preserved verbatim"
            )
            h.position = 0L
            assertEquals(listOf(1), LfIo.readStringBytes(h).map { it.toInt() }, "reader stops at the first NUL")
        }
    }

    test("readStringBytes can return bytes that are not valid UTF-8") {
        DataHandle("frame").use { h ->
            val payload = byteArrayOf(0xC3.toByte(), 0x28, 0x00) // invalid 2-byte sequence
            h.writeBytes(payload)
            h.position = 0L
            assertEquals(
                listOf(0xC3, 0x28),
                LfIo.readStringBytes(h).map { it.toInt() and 0xFF },
                "raw bytes are not decoded"
            )
        }
    }

    test("one hundred consecutive frames read back in order") {
        DataHandle("frame").use { h ->
            for (i in 0 until 100) h.writeString("frame-$i")
            h.position = 0L
            for (i in 0 until 100) {
                assertEquals("frame-$i", h.readString(), "frame $i")
            }
            assertEquals(h.size, h.position, "cursor consumed the buffer")
        }
    }

    test("a 64 KiB CJK payload survives") {
        val text = "汉字".repeat(16_384) // 32768 code points, 98304 UTF-8 bytes
        DataHandle("frame").use { h ->
            h.writeString(text)
            assertEquals(98_305L, h.size, "3 bytes per char + terminator")
            h.position = 0L
            val decoded = h.readString()
            assertEquals(text.length, decoded.length, "length")
            assertEquals(text, decoded, "content")
        }
    }

    test("a megabyte payload written through LfIo matches a direct write") {
        val text = "z".repeat(1 shl 20)
        DataHandle("frame").use { h ->
            LfIo.writeString(h, text)
            assertEquals((1 shl 20) + 1L, h.size, "1 MiB + terminator")
            h.position = 0L
            assertEquals(text, LfIo.readString(h), "round-trip")
        }
    }

    test("binary and text can share one handle when the reader knows the layout") {
        DataHandle("frame").use { h ->
            h.writeInt32(0x01020304)
            h.writeString("name")
            h.writeDouble(2.5)
            h.position = 0L
            assertEquals(0x01020304, h.readInt32(), "binary prefix")
            assertEquals("name", h.readString(), "text field")
            assertEquals(2.5, h.readDouble(), "binary suffix")
            assertEquals(h.size, h.position, "layout consumed exactly")
        }
    }
}
