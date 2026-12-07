package lingofuse

import lingofuse.errors.LingoFuseException

/**
 * A tiny, dependency-free JSON codec.
 *
 * ## Why not Jackson / kotlinx.serialization
 *
 * This binding must build with a bare `kotlinc` and no package manager. Pulling
 * a JSON library in would either require network access at build time or force
 * every user of the binding to ship an extra jar. LingoFuse payloads are small
 * and schema-light, so a 300-line codec is the smaller risk.
 *
 * ## Serialization policy (identical to every other LingoFuse binding)
 *
 *  - Compact output: no indentation, no trailing newline.
 *  - Non-ASCII characters stay LITERAL UTF-8. `世界` is emitted as the three
 *    bytes `E4 B8 96 E7 95 8C`, never as `\u4e16\u754c`. This is what makes the
 *    bytes produced here identical to what the Python, C++, C#, Go and Java
 *    bindings produce for the same logical value.
 *  - Numbers keep the exact text they were parsed from, so `1.0` does not become
 *    `1` on a round-trip.
 *  - Field order is insertion order (a `LinkedHashMap`), which keeps payloads
 *    stable and comparable.
 *
 * ## Parsing policy
 *
 * Strict: trailing content after the top-level value is an error, unknown escape
 * sequences are an error, and nesting depth is bounded so that a hostile payload
 * cannot blow the stack. Errors carry the byte offset.
 */
sealed class JsonValue {

    /** The JSON `null` literal. */
    object Null : JsonValue() {
        override fun toString(): String = "null"
    }

    /** `true` or `false`. */
    data class Bool(val value: Boolean) : JsonValue() {
        override fun toString(): String = if (value) "true" else "false"
    }

    /**
     * A number, kept as its original text.
     *
     * Storing the text instead of a Double preserves integers beyond 2^53 (a
     * uint64 such as a LingoFuse UID fragment) and preserves the distinction
     * between `1` and `1.0`.
     */
    data class Num(val raw: String) : JsonValue() {

        /** Value as a Long, or null when it is fractional or out of range. */
        fun asLongOrNull(): Long? = raw.toLongOrNull()

        /** Value as a Double, or null when the text is not a number. */
        fun asDoubleOrNull(): Double? = raw.toDoubleOrNull()

        /** Value as a Long; throws when the number is not an exact integer. */
        fun asLong(): Long = asLongOrNull()
            ?: throw LingoFuseException("JSON number '$raw' is not an integer in Long range")

        /** Value as a Double; throws when the text is not a number. */
        fun asDouble(): Double = asDoubleOrNull()
            ?: throw LingoFuseException("JSON number '$raw' is not a double")

        override fun toString(): String = raw
    }

    /** A string value. */
    data class Str(val value: String) : JsonValue() {
        override fun toString(): String = value
    }

    /** An array. */
    class Arr(items: List<JsonValue>) : JsonValue() {

        val items: List<JsonValue> = items.toList()

        val size: Int get() = items.size

        operator fun get(index: Int): JsonValue = items[index]

        override fun equals(other: Any?): Boolean = other is Arr && other.items == items

        override fun hashCode(): Int = items.hashCode()

        override fun toString(): String = JsonWriter.write(this)
    }

    /** An object with insertion-ordered fields. */
    class Obj(fields: Map<String, JsonValue>) : JsonValue() {

        val fields: Map<String, JsonValue> = LinkedHashMap(fields)

        val size: Int get() = fields.size

        operator fun get(key: String): JsonValue? = fields[key]

        fun has(key: String): Boolean = fields.containsKey(key)

        override fun equals(other: Any?): Boolean = other is Obj && other.fields == fields

        override fun hashCode(): Int = fields.hashCode()

        override fun toString(): String = JsonWriter.write(this)
    }

    // ------------------------------------------------------------------
    // Typed accessors
    // ------------------------------------------------------------------

    /** The string content, or null when this is not a string. */
    fun asStringOrNull(): String? = (this as? Str)?.value

    /** The string content; throws when this is not a string. */
    fun asString(): String = asStringOrNull()
        ?: throw LingoFuseException("JSON value is not a string: ${JsonWriter.write(this)}")

    /** The boolean content, or null when this is not a boolean. */
    fun asBooleanOrNull(): Boolean? = (this as? Bool)?.value

    /** The array, or null when this is not an array. */
    fun asArrayOrNull(): Arr? = this as? Arr

    /** The object, or null when this is not an object. */
    fun asObjectOrNull(): Obj? = this as? Obj

    /** Renders this value as compact JSON text. */
    fun toJson(): String = JsonWriter.write(this)

    companion object {

        /** Builds an object from `name to value` pairs; values are converted by [of]. */
        fun obj(vararg pairs: Pair<String, Any?>): Obj {
            val map = LinkedHashMap<String, JsonValue>(pairs.size)
            for ((key, value) in pairs) {
                map[key] = of(value)
            }
            return Obj(map)
        }

        /** Builds an array from arbitrary values; values are converted by [of]. */
        fun arr(vararg items: Any?): Arr = Arr(items.map { of(it) })

        /**
         * Converts a Kotlin value into a [JsonValue].
         *
         * Supported: null, Boolean, String, all numeric primitives, [JsonValue],
         * Map with String keys, Iterable, and Array. Anything else is rejected
         * instead of being coerced to a string - silent coercion is how payloads
         * end up containing `"com.example.Foo@1a2b3c"`.
         */
        fun of(value: Any?): JsonValue = when (value) {
            null -> Null
            is JsonValue -> value
            is Boolean -> Bool(value)
            is String -> Str(value)
            is Byte -> Num(value.toString())
            is Short -> Num(value.toString())
            is Int -> Num(value.toString())
            is Long -> Num(value.toString())
            is Float -> {
                require(!value.isNaN() && !value.isInfinite()) {
                    "JSON cannot represent the non-finite float $value"
                }
                Num(value.toString())
            }

            is Double -> {
                require(!value.isNaN() && !value.isInfinite()) {
                    "JSON cannot represent the non-finite double $value"
                }
                Num(value.toString())
            }

            is Map<*, *> -> {
                val map = LinkedHashMap<String, JsonValue>(value.size)
                for ((k, v) in value) {
                    require(k is String) { "JSON object keys must be strings, got ${k?.javaClass}" }
                    map[k] = of(v)
                }
                Obj(map)
            }

            is Iterable<*> -> Arr(value.map { of(it) })
            is Array<*> -> Arr(value.map { of(it) })
            is ByteArray -> Arr(value.map { Num(it.toString()) })
            is IntArray -> Arr(value.map { Num(it.toString()) })
            is LongArray -> Arr(value.map { Num(it.toString()) })
            is DoubleArray -> Arr(value.map { Num(it.toString()) })
            else -> throw LingoFuseException(
                "Cannot serialize ${value.javaClass.name} to JSON; " +
                    "convert it to a String, Map, List or JsonValue first"
            )
        }

        /** Parses compact or pretty JSON text. */
        fun parse(text: String): JsonValue = JsonParser(text).parseDocument()
    }
}

/**
 * Compact JSON writer.
 *
 * Escaping follows the same rules the other bindings get from their JSON
 * libraries: quote, backslash and control characters only. Everything else,
 * including every non-ASCII code point, is emitted literally.
 */
internal object JsonWriter {

    fun write(value: JsonValue): String {
        val sb = StringBuilder(64)
        writeValue(sb, value)
        return sb.toString()
    }

    private fun writeValue(sb: StringBuilder, value: JsonValue) {
        when (value) {
            is JsonValue.Null -> sb.append("null")
            is JsonValue.Bool -> sb.append(if (value.value) "true" else "false")
            is JsonValue.Num -> sb.append(value.raw)
            is JsonValue.Str -> writeString(sb, value.value)
            is JsonValue.Arr -> {
                sb.append('[')
                for ((index, item) in value.items.withIndex()) {
                    if (index > 0) sb.append(',')
                    writeValue(sb, item)
                }
                sb.append(']')
            }

            is JsonValue.Obj -> {
                sb.append('{')
                var first = true
                for ((key, item) in value.fields) {
                    if (!first) sb.append(',')
                    first = false
                    writeString(sb, key)
                    sb.append(':')
                    writeValue(sb, item)
                }
                sb.append('}')
            }
        }
    }

    private fun writeString(sb: StringBuilder, text: String) {
        sb.append('"')
        for (ch in text) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> {
                    if (ch < ' ') {
                        sb.append("\\u")
                        sb.append(String.format("%04x", ch.code))
                    } else {
                        // Non-ASCII stays literal: this is the toolchain rule.
                        sb.append(ch)
                    }
                }
            }
        }
        sb.append('"')
    }
}

/**
 * Recursive-descent JSON parser.
 *
 * Bounded to [MAX_DEPTH] nesting levels so that a crafted payload cannot exhaust
 * the JVM stack. Every failure message carries the offset, because "invalid JSON"
 * alone is useless when a peer binding changed its output.
 */
internal class JsonParser(private val text: String) {

    private var index: Int = 0

    companion object {
        /** Maximum nesting depth accepted. */
        const val MAX_DEPTH: Int = 512
    }

    fun parseDocument(): JsonValue {
        skipWhitespace()
        val value = parseValue(0)
        skipWhitespace()
        if (index != text.length) {
            fail("unexpected trailing content")
        }
        return value
    }

    private fun parseValue(depth: Int): JsonValue {
        if (depth > MAX_DEPTH) fail("nesting deeper than $MAX_DEPTH levels")
        if (index >= text.length) fail("unexpected end of input")

        return when (val ch = text[index]) {
            '{' -> parseObject(depth)
            '[' -> parseArray(depth)
            '"' -> JsonValue.Str(parseString())
            't' -> {
                expectLiteral("true")
                JsonValue.Bool(true)
            }

            'f' -> {
                expectLiteral("false")
                JsonValue.Bool(false)
            }

            'n' -> {
                expectLiteral("null")
                JsonValue.Null
            }

            else -> {
                if (ch == '-' || ch in '0'..'9') parseNumber() else fail("unexpected character '$ch'")
            }
        }
    }

    private fun parseObject(depth: Int): JsonValue.Obj {
        index++ // '{'
        val map = LinkedHashMap<String, JsonValue>()
        skipWhitespace()
        if (peek() == '}') {
            index++
            return JsonValue.Obj(map)
        }
        while (true) {
            skipWhitespace()
            if (peek() != '"') fail("object key must be a string")
            val key = parseString()
            skipWhitespace()
            if (peek() != ':') fail("expected ':' after object key")
            index++
            skipWhitespace()
            map[key] = parseValue(depth + 1)
            skipWhitespace()
            when (peek()) {
                ',' -> index++
                '}' -> {
                    index++
                    return JsonValue.Obj(map)
                }

                else -> fail("expected ',' or '}' in object")
            }
        }
    }

    private fun parseArray(depth: Int): JsonValue.Arr {
        index++ // '['
        val items = ArrayList<JsonValue>()
        skipWhitespace()
        if (peek() == ']') {
            index++
            return JsonValue.Arr(items)
        }
        while (true) {
            skipWhitespace()
            items.add(parseValue(depth + 1))
            skipWhitespace()
            when (peek()) {
                ',' -> index++
                ']' -> {
                    index++
                    return JsonValue.Arr(items)
                }

                else -> fail("expected ',' or ']' in array")
            }
        }
    }

    private fun parseString(): String {
        index++ // opening quote
        val sb = StringBuilder()
        while (true) {
            if (index >= text.length) fail("unterminated string")
            val ch = text[index++]
            when {
                ch == '"' -> return sb.toString()
                ch == '\\' -> sb.append(parseEscape())
                ch < ' ' -> fail("raw control character in string (0x${ch.code.toString(16)})")
                else -> sb.append(ch)
            }
        }
    }

    private fun parseEscape(): Char {
        if (index >= text.length) fail("unterminated escape sequence")
        val esc = text[index++]
        return when (esc) {
            '"' -> '"'
            '\\' -> '\\'
            '/' -> '/'
            'b' -> '\b'
            'f' -> '\u000C'
            'n' -> '\n'
            'r' -> '\r'
            't' -> '\t'
            'u' -> {
                if (index + 4 > text.length) fail("truncated \\u escape")
                val hex = text.substring(index, index + 4)
                val code = hex.toIntOrNull(16) ?: fail("invalid \\u escape '$hex'")
                index += 4
                code.toChar()
            }

            else -> fail("invalid escape '\\$esc'")
        }
    }

    private fun parseNumber(): JsonValue.Num {
        val start = index
        if (peek() == '-') index++
        while (index < text.length && text[index] in '0'..'9') index++
        if (index < text.length && text[index] == '.') {
            index++
            while (index < text.length && text[index] in '0'..'9') index++
        }
        if (index < text.length && (text[index] == 'e' || text[index] == 'E')) {
            index++
            if (index < text.length && (text[index] == '+' || text[index] == '-')) index++
            while (index < text.length && text[index] in '0'..'9') index++
        }
        val raw = text.substring(start, index)
        if (raw.isEmpty() || raw == "-") fail("invalid number '$raw'")
        raw.toDoubleOrNull() ?: fail("invalid number '$raw'")
        return JsonValue.Num(raw)
    }

    private fun expectLiteral(literal: String) {
        if (index + literal.length > text.length ||
            !text.regionMatches(index, literal, 0, literal.length)
        ) {
            fail("expected '$literal'")
        }
        index += literal.length
    }

    private fun skipWhitespace() {
        while (index < text.length) {
            when (text[index]) {
                ' ', '\t', '\n', '\r' -> index++
                else -> return
            }
        }
    }

    private fun peek(): Char {
        if (index >= text.length) fail("unexpected end of input")
        return text[index]
    }

    private fun fail(message: String): Nothing =
        throw LingoFuseException("Invalid JSON at offset $index: $message")
}
