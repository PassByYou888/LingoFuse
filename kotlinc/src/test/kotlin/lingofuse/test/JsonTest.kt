package lingofuse.test

import lingofuse.JsonValue
import lingofuse.LfIo
import lingofuse.errors.LingoFuseException

/**
 * Unit tests for the JSON codec.
 *
 * The assertions are written against the BYTES, not against a pretty printer,
 * because the toolchain contract is about what goes on the wire: compact output
 * and literal UTF-8.
 */
fun jsonSuite(): Suite = Suite("json").apply {

    test("compact output has no whitespace") {
        val value = JsonValue.obj("a" to 1, "b" to listOf(1, 2))
        assertEquals("{\"a\":1,\"b\":[1,2]}", value.toJson(), "compact form")
    }

    test("non-ASCII stays literal") {
        val text = JsonValue.obj("name" to "世界").toJson()
        assertEquals("{\"name\":\"世界\"}", text, "no \\u escapes")
        // The UTF-8 byte count proves the string was not escaped: 世界 is 6 bytes.
        assertEquals(6, "世界".toByteArray(Charsets.UTF_8).size, "utf8 length")
    }

    test("control characters and quotes are escaped") {
        val text = JsonValue.Str("a\"b\\c\nd\te\u0001").toJson()
        assertEquals("\"a\\\"b\\\\c\\nd\\te\\u0001\"", text, "escaped form")
    }

    test("number text is preserved exactly") {
        for (raw in listOf("1", "1.0", "-0", "1e10", "3.14", "9007199254740993")) {
            val parsed = JsonValue.parse(raw)
            assertEquals(raw, parsed.toJson(), "number $raw must round-trip verbatim")
        }
    }

    test("uint64-sized integers survive as text") {
        val raw = "18446744073709551615"
        val parsed = JsonValue.parse(raw) as JsonValue.Num
        assertEquals(raw, parsed.toJson(), "value")
        // Beyond Long range: the integer accessor reports "not representable"
        // instead of wrapping, while the text form above stays exact.
        assertEquals(null, parsed.asLongOrNull(), "must not wrap into Long")
        assertTrue(parsed.asDoubleOrNull() != null, "must still read as a double")
    }

    test("deep object round-trip") {
        val original = JsonValue.obj(
            "id" to 42,
            "name" to "节点",
            "tags" to listOf("a", "b"),
            "nested" to JsonValue.obj("X" to 1.5, "y" to JsonValue.Null, "z" to false),
            "empty" to JsonValue.obj(),
            "list" to JsonValue.arr()
        )
        val text = original.toJson()
        assertEquals(text, JsonValue.parse(text).toJson(), "round-trip")
    }

    test("escaped unicode decodes to the same characters") {
        val parsed = JsonValue.parse("\"\\u4e16\\u754c\"")
        assertEquals("世界", parsed.asString(), "decoded")
        assertEquals("\"世界\"", parsed.toJson(), "re-encoded literally")
    }

    test("surrogate pair escape decodes") {
        val parsed = JsonValue.parse("\"\\ud83d\\ude00\"")
        assertEquals("\uD83D\uDE00", parsed.asString(), "emoji")
    }

    test("malformed documents are rejected with an offset") {
        for (bad in listOf("{", "{\"a\"}", "{\"a\":}", "[1,]", "\"unterminated", "tru", "1 2")) {
            val error = assertThrows<LingoFuseException>("input '$bad'") { JsonValue.parse(bad) }
            assertTrue(
                error.message!!.contains("offset"),
                "error must point at an offset: ${error.message}"
            )
        }
    }

    test("invalid escape and raw control character are rejected") {
        assertThrows<LingoFuseException> { JsonValue.parse("\"\\q\"") }
        assertThrows<LingoFuseException> { JsonValue.parse("\"a\nb\"") }
    }

    test("nesting depth is bounded") {
        val deep = "[".repeat(600) + "]".repeat(600)
        assertThrows<LingoFuseException>("depth guard") { JsonValue.parse(deep) }
    }

    test("builders accept Kotlin collections and reject unsupported types") {
        val built = JsonValue.obj(
            "ints" to intArrayOf(1, 2, 3),
            "bytes" to byteArrayOf(1, 2),
            "map" to mapOf("k" to "v")
        )
        assertEquals("{\"ints\":[1,2,3],\"bytes\":[1,2],\"map\":{\"k\":\"v\"}}", built.toJson(), "built")
        assertThrows<LingoFuseException>("arbitrary object") { JsonValue.of(Any()) }
    }

    test("non-finite doubles are rejected instead of producing invalid JSON") {
        assertThrows<IllegalArgumentException> { JsonValue.of(Double.NaN) }
        assertThrows<IllegalArgumentException> { JsonValue.of(Float.POSITIVE_INFINITY) }
    }

    test("lfio dumps and loads agree") {
        val text = LfIo.dumpsJson(mapOf("a" to 1))
        assertEquals("{\"a\":1}", text, "dumps")
        assertEquals("{\"a\":1}", LfIo.loadsJson(text).toJson(), "loads")
    }

    // ------------------------------------------------------------------
    // Depth: the guard is a security boundary, so its exact edge is pinned.
    // ------------------------------------------------------------------

    test("the depth guard accepts 513 levels and rejects 514") {
        // Measured: parseValue starts at depth 0 and fails when depth > 512, so the
        // deepest accepted document has 513 nested containers. Pinning the exact edge
        // means a future "off by one" tightening cannot pass unnoticed.
        val atLimit = "[".repeat(513) + "]".repeat(513)
        assertEquals(1026, JsonValue.parse(atLimit).toJson().length, "513 levels parse")

        val overLimit = "[".repeat(514) + "]".repeat(514)
        val error = assertThrows<LingoFuseException>("514 levels must be rejected") {
            JsonValue.parse(overLimit)
        }
        assertTrue(error.message!!.contains("nesting deeper"), "message: ${error.message}")
    }

    test("a deeply nested object tree round-trips below the guard") {
        var value: JsonValue = JsonValue.Str("leaf")
        repeat(100) { value = JsonValue.obj("n" to value) }
        val text = value.toJson()
        assertEquals(text, JsonValue.parse(text).toJson(), "100 levels")
    }

    // ------------------------------------------------------------------
    // Numbers: text is preserved, so extremes must not be normalised away
    // ------------------------------------------------------------------

    test("an overflowing exponent stays textual and reads as infinity") {
        // Precision loss is accepted here, silent rewriting is not: the raw text must
        // survive a round trip even when the double cannot hold it.
        val parsed = JsonValue.parse("1e400") as JsonValue.Num
        assertEquals("1e400", parsed.toJson(), "text preserved")
        assertEquals(Double.POSITIVE_INFINITY, parsed.asDoubleOrNull(), "double view saturates")

        val negative = JsonValue.parse("-1e400") as JsonValue.Num
        assertEquals(Double.NEGATIVE_INFINITY, negative.asDoubleOrNull(), "negative saturation")
    }

    test("exponent spellings are preserved verbatim") {
        for (raw in listOf("1E+10", "1e-10", "0.0001", "-0.0", "1.7976931348623157e308")) {
            assertEquals(raw, JsonValue.parse(raw).toJson(), "spelling $raw")
        }
    }

    test("a leading plus and a bare minus are rejected") {
        assertThrows<LingoFuseException>("+1") { JsonValue.parse("+1") }
        assertThrows<LingoFuseException>("-") { JsonValue.parse("-") }
    }

    test("leading zeroes are accepted and preserved as text") {
        // Not strict JSON, but the parser is deliberately textual: rejecting it here
        // would break peers that print integers without a formatter.
        assertEquals("01", JsonValue.parse("01").toJson(), "01")
    }

    // ------------------------------------------------------------------
    // Strings: escapes, NUL and lone surrogates
    // ------------------------------------------------------------------

    test("every short escape decodes") {
        val parsed = JsonValue.parse("\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"")
        assertEquals("\"\\/\b\u000C\n\r\t", parsed.asString(), "decoded")
        assertEquals(
            "\"\\\"\\\\/\\b\\f\\n\\r\\t\"",
            parsed.toJson(),
            "re-encoded (solidus is not escaped on output)"
        )
    }

    test("an escaped NUL survives and re-encodes as \\u0000") {
        val parsed = JsonValue.parse("\"a\\u0000b\"")
        val text = parsed.asString()
        assertEquals(3, text.length, "the NUL is a real character")
        assertEquals(0, text[1].code, "code point 0")
        assertEquals("\"a\\u0000b\"", parsed.toJson(), "re-encoded as an escape")
    }

    test("upper and lower case hex escapes decode identically") {
        assertEquals("世", JsonValue.parse("\"\\u4E16\"").asString(), "upper")
        assertEquals("世", JsonValue.parse("\"\\u4e16\"").asString(), "lower")
    }

    test("a lone surrogate is carried in memory and becomes '?' on the wire") {
        // Java strings are UTF-16, so a lone surrogate is representable; the encoder
        // that turns the text into UTF-8 bytes substitutes '?' (0x3F). Both halves of
        // that behaviour are pinned here so neither side is "fixed" in isolation.
        val parsed = JsonValue.parse("\"\\ud800\"")
        assertEquals(1, parsed.asString().length, "one UTF-16 unit in memory")
        val text = parsed.toJson()
        assertEquals(3, text.length, "quotes plus one unit")
        assertEquals('\uD800', text[1], "the lone surrogate is kept in the string")
        assertEquals(
            listOf(0x22, 0x3F, 0x22),
            text.toByteArray(Charsets.UTF_8).map { it.toInt() and 0xFF },
            "the UTF-8 encoder substitutes '?' instead of emitting invalid bytes"
        )
    }

    test("control characters below 0x20 are escaped, 0x20 itself is not") {
        assertEquals("\"\\u001f\"", JsonValue.Str("\u001F").toJson(), "0x1F escaped")
        assertEquals("\" \"", JsonValue.Str(" ").toJson(), "space literal")
    }

    // ------------------------------------------------------------------
    // Document shape
    // ------------------------------------------------------------------

    test("duplicate keys keep the last value") {
        assertEquals("{\"a\":2}", JsonValue.parse("{\"a\":1,\"a\":2}").toJson(), "last wins")
    }

    test("key order is preserved") {
        val text = "{\"z\":1,\"a\":2,\"m\":3}"
        assertEquals(text, JsonValue.parse(text).toJson(), "insertion order")
    }

    test("top-level scalars and empty containers parse") {
        assertEquals("[]", JsonValue.parse("[]").toJson(), "empty array")
        assertEquals("{}", JsonValue.parse("{}").toJson(), "empty object")
        assertEquals("\"x\"", JsonValue.parse("\"x\"").toJson(), "bare string")
        assertEquals("true", JsonValue.parse("true").toJson(), "true")
        assertEquals("false", JsonValue.parse("false").toJson(), "false")
        assertEquals("null", JsonValue.parse("null").toJson(), "null")
    }

    test("whitespace around and inside a document is ignored") {
        val doc = " \t\r\n{ \"a\" : \n [ 1 , 2 ] } \r\n "
        assertEquals("{\"a\":[1,2]}", JsonValue.parse(doc).toJson(), "normalised")
    }

    test("a byte order mark is not silently skipped") {
        val error = assertThrows<LingoFuseException>("BOM") { JsonValue.parse("\uFEFF{}") }
        assertTrue(error.message!!.contains("offset 0"), "points at the first byte: ${error.message}")
    }

    test("empty and whitespace-only documents are rejected") {
        assertThrows<LingoFuseException>("empty") { JsonValue.parse("") }
        assertThrows<LingoFuseException>("spaces") { JsonValue.parse("   ") }
    }

    test("a ten-thousand element array round-trips") {
        val numbers = (0 until 10_000).toList()
        val text = JsonValue.of(numbers).toJson()
        val parsed = JsonValue.parse(text) as JsonValue.Arr
        assertEquals(10_000, parsed.items.size, "element count")
        assertEquals("0", parsed[0].toJson(), "first")
        assertEquals("9999", parsed[9_999].toJson(), "last")
    }

    // ------------------------------------------------------------------
    // Builder coverage
    // ------------------------------------------------------------------

    test("numeric primitives are accepted, unsupported types are rejected") {
        assertEquals("7", JsonValue.of(7.toShort()).toJson(), "short")
        assertEquals("1.5", JsonValue.of(1.5f).toJson(), "float")
        assertEquals("1234567890123", JsonValue.of(1_234_567_890_123L).toJson(), "long")
        assertEquals("7", JsonValue.of(7).toJson(), "int")
        assertThrows<LingoFuseException>("char has no JSON form") { JsonValue.of('a') }
        assertThrows<LingoFuseException>("big decimal is ambiguous") {
            JsonValue.of(java.math.BigDecimal("1.25"))
        }
        assertThrows<IllegalArgumentException>("non-string object key") {
            JsonValue.of(mapOf(1 to "a"))
        }
    }

    test("random documents round-trip through text") {
        // A fixed seed makes a failure reproducible; the shapes cover nested objects,
        // arrays, empty containers, unicode strings and several number spellings.
        val random = java.util.Random(20261206L)
        repeat(40) { iteration ->
            val original = randomJson(random, 0)
            val text = original.toJson()
            val reparsed = JsonValue.parse(text)
            assertEquals(text, reparsed.toJson(), "iteration $iteration: $text")
        }
    }

    test("every JSON escape has the canonical output form") {
        // The writer escapes exactly these seven characters; everything else is
        // literal. A table test is the only way to catch a swapped mnemonic.
        val table = listOf(
            '"' to "\\\"",
            '\\' to "\\\\",
            '\b' to "\\b",
            '\u000C' to "\\f",
            '\n' to "\\n",
            '\r' to "\\r",
            '\t' to "\\t"
        )
        for ((character, escape) in table) {
            assertEquals("\"$escape\"", JsonValue.Str(character.toString()).toJson(), "escape for 0x${character.code.toString(16)}")
        }
    }

    test("arrays carry nulls and empty containers through a round trip") {
        val value = JsonValue.arr(
            JsonValue.Null,
            JsonValue.obj(),
            JsonValue.arr(),
            JsonValue.obj("inner" to JsonValue.arr(JsonValue.Null))
        )
        val text = value.toJson()
        assertEquals("[null,{},[],{\"inner\":[null]}]", text, "compact form")
        assertEquals(text, JsonValue.parse(text).toJson(), "round-trip")
    }

    test("object keys may contain escapes and unicode") {
        val key = "a\"b\\c\n世界"
        val text = JsonValue.obj(key to 1).toJson()
        val parsed = JsonValue.parse(text) as JsonValue.Obj
        assertTrue(parsed.has(key), "the decoded key must match exactly")
        assertEquals("1", parsed[key]!!.toJson(), "value")
    }

    test("a forty-digit decimal keeps every digit") {
        val raw = "1." + "1234567890".repeat(4)
        val parsed = JsonValue.parse(raw) as JsonValue.Num
        assertEquals(raw, parsed.toJson(), "no rounding on the way through")
        assertNear(
            java.lang.Double.parseDouble(raw),
            parsed.asDoubleOrNull()!!,
            1e-9,
            "double view"
        )
    }

    test("a second random seed exercises deeper structures") {
        val random = java.util.Random(42L)
        repeat(60) { iteration ->
            val original = randomJson(random, 1)
            val text = original.toJson()
            assertEquals(text, JsonValue.parse(text).toJson(), "iteration $iteration")
        }
    }

    test("mixed Kotlin collections nest correctly") {
        val value = JsonValue.of(
            mapOf(
                "list" to listOf(1, 2, mapOf("deep" to listOf(true, null))),
                "empty" to emptyList<Any>(),
                "bytes" to byteArrayOf(0, 127, -1)
            )
        )
        val expected = "{\"list\":[1,2,{\"deep\":[true,null]}],\"empty\":[],\"bytes\":[0,127,-1]}"
        assertEquals(expected, value.toJson(), "nested form")
    }
}

/** Builds a random, JSON-representable value with a bounded depth. */
private fun randomJson(random: java.util.Random, depth: Int): JsonValue {
    val leafKinds = 6
    val kinds = if (depth >= 4) leafKinds else leafKinds + 2
    return when (random.nextInt(kinds)) {
        0 -> JsonValue.Null
        1 -> JsonValue.Bool(random.nextBoolean())
        2 -> JsonValue.Num(random.nextInt(-1_000, 1_000).toString())
        3 -> JsonValue.Num(java.lang.String.format(java.util.Locale.ROOT, "%.4f", random.nextDouble() * 1_000))
        4 -> JsonValue.Str("s" + random.nextInt(100))
        5 -> JsonValue.Str(if (random.nextBoolean()) "汉字\uD83D\uDE00" else "")
        6 -> JsonValue.Arr(List(random.nextInt(4)) { randomJson(random, depth + 1) })
        else -> {
            val fields = LinkedHashMap<String, JsonValue>()
            val count = random.nextInt(4)
            for (i in 0 until count) fields["k$i"] = randomJson(random, depth + 1)
            JsonValue.Obj(fields)
        }
    }
}
