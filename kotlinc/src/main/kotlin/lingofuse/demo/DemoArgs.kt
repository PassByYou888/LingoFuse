package lingofuse.demo

import java.io.IOException

/**
 * Minimal `--key=value` parser for the demo programs.
 *
 * The demos must be runnable from a script with no build tool and no dependency,
 * so they cannot use a CLI framework. They also must not read configuration from
 * absolute paths - everything that varies (endpoint, app name, durations) is a
 * command-line flag with a default that matches the other language demos.
 *
 * Accepted forms:
 * ```
 * --endpoint=ipc:cross
 * --endpoint ipc:cross
 * -endpoint=ipc:cross
 * --verbose
 * ```
 */
internal class DemoArgs(argv: Array<String>) {

    private val values = LinkedHashMap<String, String>()
    private val flags = HashSet<String>()

    init {
        var index = 0
        while (index < argv.size) {
            val token = argv[index]
            if (!token.startsWith("-")) {
                index++
                continue
            }
            val body = token.trimStart('-')
            val eq = body.indexOf('=')
            if (eq >= 0) {
                values[body.substring(0, eq)] = body.substring(eq + 1)
                index++
                continue
            }
            // A bare `--flag` is a boolean unless the next token is a value.
            if (index + 1 < argv.size && !argv[index + 1].startsWith("-")) {
                values[body] = argv[index + 1]
                index += 2
            } else {
                flags.add(body)
                index++
            }
        }
    }

    fun string(key: String, fallback: String): String = values[key] ?: fallback

    fun long(key: String, fallback: Long): Long = values[key]?.toLongOrNull() ?: fallback

    fun int(key: String, fallback: Int): Int = values[key]?.toIntOrNull() ?: fallback

    fun has(key: String): Boolean = flags.contains(key) || values.containsKey(key)
}

/**
 * Shutdown helpers shared by the demo processes.
 *
 * The demos are normally stopped by an operator pressing Enter. Automated test
 * runs cannot press Enter, so every long-running demo also accepts
 * `--idle-seconds=N` and exits on its own after that long. Both paths go through
 * the same graceful teardown, which keeps the automated runs representative of
 * the interactive ones.
 */
internal object DemoRuntime {

    /**
     * Waits until the operator presses Enter, or until [idleSeconds] elapses.
     *
     * @param idleSeconds 0 means "wait forever"; a positive value bounds the wait.
     * @return true when the timeout fired (i.e. nobody pressed Enter).
     */
    @JvmStatic
    fun awaitEnterOrTimeout(idleSeconds: Long): Boolean {
        val deadline = if (idleSeconds > 0L) System.nanoTime() + idleSeconds * 1_000_000_000L else Long.MAX_VALUE
        while (System.nanoTime() < deadline) {
            if (stdinHasInput()) {
                // Consume the pending line so the process does not leave input
                // behind for a parent shell.
                try {
                    readLine()
                } catch (_: IOException) {
                    // stdin closed: treat as "go away".
                }
                return false
            }
            try {
                Thread.sleep(100L)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return true
            }
        }
        return true
    }

    private fun stdinHasInput(): Boolean = try {
        System.`in`.available() > 0
    } catch (_: IOException) {
        true
    }

    private fun readLine(): String? {
        val sb = StringBuilder()
        while (true) {
            val ch = System.`in`.read()
            if (ch < 0 || ch == '\n'.code) break
            if (ch != '\r'.code) sb.append(ch.toChar())
        }
        return sb.toString()
    }
}
