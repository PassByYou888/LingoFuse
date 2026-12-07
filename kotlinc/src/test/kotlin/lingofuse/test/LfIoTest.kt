package lingofuse.test

import lingofuse.DataHandle
import lingofuse.JsonValue
import lingofuse.LfIo
import lingofuse.address.Target

/**
 * Unit tests for [LfIo] (payload framing) and [Target] (addressing values).
 *
 * Both are pure Kotlin layers over [DataHandle]; nothing here touches the
 * network, so the suite is deterministic and fast.
 */
fun lfioSuite(): Suite = Suite("lfio").apply {

    test("writeString frames the payload with exactly one NUL") {
        DataHandle("unit").use { h ->
            LfIo.writeString(h, "abc")
            val raw = h.snapshot()
            assertEquals(4, raw.size, "framed length")
            assertEquals(0, raw[3].toInt(), "terminator")
        }
    }

    test("writeStringBytes keeps embedded NULs and appends one terminator") {
        DataHandle("unit").use { h ->
            LfIo.writeStringBytes(h, byteArrayOf(1, 0, 2))
            val raw = h.snapshot()
            assertEquals(listOf(1, 0, 2, 0), raw.map { it.toInt() and 0xFF }, "frame")
            h.position = 0L
            // The reader stops at the FIRST NUL, which is the documented behaviour:
            // a binary payload must not be sent through the string codec.
            assertEquals(listOf(1), LfIo.readStringBytes(h).map { it.toInt() and 0xFF }, "read stops early")
        }
    }

    test("json payload round-trip") {
        DataHandle("unit").use { h ->
            val value = JsonValue.obj("n" to 1, "s" to "文本")
            LfIo.writeJson(h, value)
            h.position = 0L
            assertEquals(value.toJson(), LfIo.readJson(h)!!.toJson(), "round-trip")
        }
    }

    test("empty buffer reads as null, not as the JSON null literal") {
        DataHandle("unit").use { h ->
            assertEquals(null, LfIo.readJson(h), "no payload")
            assertEquals(null, LfIo.readRawJson(h), "no text")
        }
    }

    test("raw json passthrough keeps the original bytes") {
        val text = "{\"z\":1,  \"a\":2}" // deliberately non-canonical spacing
        DataHandle("unit").use { h ->
            LfIo.writeRawJson(h, text)
            h.position = 0L
            assertEquals(text, LfIo.readRawJson(h), "byte-for-byte passthrough")
        }
    }

    test("tryReadJson reports failure for malformed payloads and advances the cursor") {
        DataHandle("unit").use { h ->
            LfIo.writeString(h, "{oops")
            h.position = 0L
            val outcome = LfIo.tryReadJson(h)
            assertFalse(outcome.isOk, "malformed payload must not be ok")
            assertEquals(h.size, h.position, "cursor advanced past the frame")
        }
    }

    test("readJson parses the JSON null literal as a value") {
        DataHandle("unit").use { h ->
            LfIo.writeRawJson(h, "null")
            h.position = 0L
            assertEquals("null", LfIo.readJson(h)!!.toJson(), "parsed null")
        }
    }

    test("target equality and hex helpers") {
        val hex = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        val a = Target.uidFromHex(hex)
        val b = Target.uidFromHex(hex.replace("-", "").uppercase())
        assertEquals(a, b, "uid values must be equal")
        assertEquals(a.hashCode(), b.hashCode(), "hash must agree")
        assertEquals(hex, a.hex, "hex round-trip")
        assertEquals("uid:$hex", a.display, "display")
    }

    test("target rejects malformed input") {
        assertThrows<IllegalArgumentException>("short uid") { Target.uidFromHex("00112233") }
        assertThrows<IllegalArgumentException>("bad hex") {
            Target.uidFromHex("zz".repeat(32))
        }
        assertThrows<IllegalArgumentException>("empty app name") { Target.App("") }
        assertThrows<IllegalArgumentException>("wrong uid size") { Target.Uid(ByteArray(16)) }
    }

    test("null uid detection") {
        assertTrue(Target.isNullUid(ByteArray(32)), "all zeroes is a null uid")
        val some = ByteArray(32)
        some[31] = 1
        assertFalse(Target.isNullUid(some), "non-zero tail is not null")
    }

    test("uid target copies its input array") {
        val source = ByteArray(32) { 7 }
        val target = Target.Uid(source)
        source[0] = 9
        assertEquals(7.toByte(), target.bytes[0], "mutation of the caller array must not leak in")
    }

    // ------------------------------------------------------------------
    // JSON payloads: framing, empty frames and multiple values per handle
    // ------------------------------------------------------------------

    test("a JSON payload is compact and NUL terminated") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, JsonValue.obj("a" to 1, "b" to listOf(2, 3)))
            val raw = h.snapshot()
            assertEquals(0, raw.last().toInt(), "terminator")
            assertEquals(
                "{\"a\":1,\"b\":[2,3]}",
                String(raw, 0, raw.size - 1, Charsets.UTF_8),
                "compact text without the terminator"
            )
        }
    }

    test("an empty frame is 'no payload', not the JSON null literal") {
        DataHandle("unit").use { h ->
            // A writer that appends only the terminator produces a zero-length frame.
            LfIo.writeStringBytes(h, ByteArray(0))
            h.position = 0L
            assertEquals(null, LfIo.readJson(h), "zero-length frame reads as null")
        }
    }

    test("tryReadJson reports failure on an empty buffer") {
        DataHandle("unit").use { h ->
            val outcome = LfIo.tryReadJson(h)
            assertFalse(outcome.isOk, "no payload is not a parsable value")
        }
    }

    test("several JSON frames read back in order") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, JsonValue.obj("n" to 1))
            LfIo.writeRawJson(h, "{\"raw\":true}")
            LfIo.writeString(h, "not json")
            h.position = 0L
            assertEquals("{\"n\":1}", LfIo.readJson(h)!!.toJson(), "first")
            assertEquals("{\"raw\":true}", LfIo.readRawJson(h), "second, byte for byte")
            assertFalse(LfIo.tryReadJson(h).isOk, "third is not JSON")
            assertEquals(h.size, h.position, "cursor consumed every frame")
        }
    }

    test("non-ASCII JSON text is written as UTF-8, not escaped") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, JsonValue.obj("名字" to "世界"))
            val raw = h.snapshot()
            assertEquals(0, raw.last().toInt(), "terminator")
            // The Chinese characters contribute 3 bytes each; escaping them would
            // balloon the frame to six bytes per character.
            assertEquals(
                "{\"名字\":\"世界\"}".toByteArray(Charsets.UTF_8).size + 1,
                raw.size,
                "literal UTF-8"
            )
            h.position = 0L
            val obj = LfIo.readJson(h)!!.asObjectOrNull()
            assertEquals("世界", obj!!["名字"]!!.asString(), "value")
        }
    }

    test("a JSON null value survives as a value, distinct from no payload") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, null as Any?)
            h.position = 0L
            val parsed = LfIo.readJson(h)
            assertTrue(parsed != null, "the literal must parse to a value")
            assertEquals("null", parsed!!.toJson(), "it is the JSON null")
        }
    }

    test("readRawJson keeps the exact bytes of a forwarded payload") {
        val text = "{ \"b\" : 2,\"a\":1,\"nested\":{ \"z\" : null } }"
        DataHandle("unit").use { h ->
            LfIo.writeRawJson(h, text)
            h.position = 0L
            assertEquals(text, LfIo.readRawJson(h), "spacing preserved")
            // A parse plus re-serialize would collapse that spacing, which is exactly
            // why the raw form exists for proxying and logging.
            assertTrue(
                text != LfIo.loadsJson(text).toJson(),
                "the canonical form differs, so the passthrough is doing real work"
            )
        }
    }

    // ------------------------------------------------------------------
    // Target: every accepted and rejected spelling
    // ------------------------------------------------------------------

    test("uid hex accepts dash and colon separators") {
        val plain = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        val dashed = plain.chunked(8).joinToString("-")
        val coloned = plain.chunked(4).joinToString(":")
        val expected = Target.uidFromHex(plain)
        assertEquals(expected, Target.uidFromHex(dashed), "dashed form")
        assertEquals(expected, Target.uidFromHex(coloned), "coloned form")
        assertEquals(expected, Target.uidFromHex(plain.uppercase()), "upper case")
    }

    test("targets reject empty names and wrong uid widths") {
        assertThrows<IllegalArgumentException>("empty app") { Target.App("") }
        assertThrows<IllegalArgumentException>("empty p2p group") { Target.P2p("") }
        assertThrows<IllegalArgumentException>("empty uid array") { Target.Uid(ByteArray(0)) }
        assertThrows<IllegalArgumentException>("33-byte uid") { Target.Uid(ByteArray(33)) }
    }

    test("target display strings are stable") {
        assertEquals("app:Orders", Target.App("Orders").display, "app")
        assertEquals("p2p:workers", Target.P2p("workers").display, "p2p")
        val uid = Target.Uid(ByteArray(32) { 0xAB.toByte() })
        assertEquals("uid:" + "ab".repeat(32), uid.display, "uid")
        assertEquals(uid.display, uid.toString(), "toString mirrors display")
    }

    test("tryReadJson returns the value on success") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, JsonValue.obj("ok" to true))
            h.position = 0L
            val outcome = LfIo.tryReadJson(h)
            assertTrue(outcome.isOk, "a valid payload must be ok")
            assertEquals("{\"ok\":true}", outcome.value!!.toJson(), "parsed value")
        }
    }

    test("a JSON array payload round-trips") {
        DataHandle("unit").use { h ->
            LfIo.writeJson(h, JsonValue.arr(1, "two", true, JsonValue.Null))
            h.position = 0L
            assertEquals("[1,\"two\",true,null]", LfIo.readJson(h)!!.toJson(), "array")
        }
    }

    test("readRawJson treats an empty frame as no payload") {
        DataHandle("unit").use { h ->
            LfIo.writeStringBytes(h, ByteArray(0))
            h.position = 0L
            assertEquals(null, LfIo.readRawJson(h), "empty frame")
        }
    }

    test("writing an empty raw JSON text still produces a one-byte frame") {
        DataHandle("unit").use { h ->
            LfIo.writeRawJson(h, "")
            assertEquals(1L, h.size, "just the terminator")
            assertEquals(0, h.snapshot()[0].toInt(), "terminator byte")
        }
    }
}
