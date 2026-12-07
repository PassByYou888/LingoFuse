package lingofuse.address

import lingofuse.ffi.NativeTypes

/**
 * A routing target for a LingoFuse request.
 *
 * The C ABI exposes three independent addressing modes, and they are NOT
 * interchangeable:
 *
 *  - [App] - route by application name. LOCAL-FIRST: when the calling process
 *    itself hosts an App with that name, the request is served inside the
 *    process and never touches the network.
 *
 *  - [Uid] - route to the exact client whose tunnel produced the 32-byte UID.
 *    Also local-first. A UID is regenerated on every reconnect, so a cached UID
 *    must be re-probed after a link loss.
 *
 *  - [P2p] - route to a member of a P2P group. NOT local-first: the request is
 *    always forwarded to the server, which picks a member by round-robin
 *    (`Cycle_Anchor`) or by sticky affinity (`Fixed_Sequenced_Time`).
 *
 * Modelling the three modes as one sealed type keeps a call site honest: the
 * compiler will not let an app name be passed where a group name belongs, which
 * is the single most common mistake when porting code from the C ABI, where all
 * three are `const char*`.
 */
sealed class Target {

    /** Short human-readable form, used in diagnostics and exception messages. */
    abstract val display: String

    /** Application-name addressing. */
    data class App(val name: String) : Target() {
        init {
            require(name.isNotEmpty()) { "app name must not be empty" }
        }

        override val display: String get() = "app:$name"
    }

    /** P2P group-name addressing. */
    data class P2p(val name: String) : Target() {
        init {
            require(name.isNotEmpty()) { "p2p group name must not be empty" }
        }

        override val display: String get() = "p2p:$name"
    }

    /** UID addressing. The 32 bytes are copied on construction. */
    class Uid(bytes: ByteArray) : Target() {

        /** Defensive copy: a caller mutating its array must not change the target. */
        val bytes: ByteArray = bytes.copyOf()

        init {
            require(this.bytes.size.toLong() == NativeTypes.UID_BYTES) {
                "uid must be exactly ${NativeTypes.UID_BYTES} bytes, got ${this.bytes.size}"
            }
        }

        /** UID as lowercase hex, for logs. */
        val hex: String get() = NativeTypes.hex(bytes)

        override val display: String get() = "uid:$hex"

        override fun equals(other: Any?): Boolean =
            other is Uid && other.bytes.contentEquals(bytes)

        override fun hashCode(): Int = bytes.contentHashCode()

        override fun toString(): String = display
    }

    companion object {
        /** Builds a [Uid] target from a hex string (`64` characters, optional `-`/`:`). */
        fun uidFromHex(text: String): Uid {
            val clean = text.replace("-", "").replace(":", "").trim()
            require(clean.length == 64) { "uid hex must be 64 characters, got ${clean.length}" }
            val out = ByteArray(32)
            for (i in 0 until 32) {
                val hi = Character.digit(clean[i * 2], 16)
                val lo = Character.digit(clean[i * 2 + 1], 16)
                require(hi >= 0 && lo >= 0) { "uid hex contains a non-hex character at index ${i * 2}" }
                out[i] = ((hi shl 4) or lo).toByte()
            }
            return Uid(out)
        }

        /** True when [bytes] is an all-zero UID, i.e. "no identity". */
        fun isNullUid(bytes: ByteArray): Boolean = bytes.all { it == 0.toByte() }
    }
}
