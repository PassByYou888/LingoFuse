package lingofuse.test

import lingofuse.JsonValue

/**
 * A tiny, dependency-free test harness that reports the CI JSONL contract.
 *
 * ## Why not JUnit / kotlin-test
 *
 * The binding must build with a bare `kotlinc` and no package manager. JUnit is
 * not on the classpath and downloading it would make the test suite the only part
 * of the repository that needs a network connection. The harness below is ~150
 * lines, runs on the JDK alone, and emits exactly the same JSONL lines the other
 * LingoFuse language bindings emit, so the shared CI aggregator can consume this
 * suite without special-casing Kotlin.
 *
 * ## JSONL contract
 *
 * One JSON object per line, flushed as it is produced:
 *
 * ```
 * {"type":"suite-start","suite":"data-handle","count":12}
 * {"type":"test","suite":"data-handle","name":"write/read int32","status":"pass","duration_ms":1}
 * {"type":"test","suite":"data-handle","name":"...","status":"fail","duration_ms":1,"error":"..."}
 * {"type":"suite-end","suite":"data-handle","passed":11,"failed":1,"skipped":0,"duration_ms":12}
 * {"type":"summary","suites":4,"passed":40,"failed":1,"skipped":2,"duration_ms":900}
 * ```
 *
 * A test that throws any Throwable fails; `SkipException` marks it skipped. There
 * is no retry: a flaky test must be made deterministic, not papered over.
 */

/** Thrown by a test body to mark the test as skipped rather than failed. */
class SkipException(message: String) : RuntimeException(message)

/** One named test case. */
class TestCase(val name: String, val body: () -> Unit)

/**
 * A group of related test cases.
 *
 * Cases run in declaration order on the calling thread. Suites are NOT run in
 * parallel: the integration suite manipulates process-global framework state, and
 * a second suite running concurrently would observe (and corrupt) it.
 */
class Suite(val name: String) {

    private val cases = ArrayList<TestCase>()

    private var setup: (() -> Unit)? = null
    private var teardown: (() -> Unit)? = null
    private var eachBefore: (() -> Unit)? = null
    private var eachAfter: (() -> Unit)? = null

    /** Registers a test case. */
    fun test(name: String, body: () -> Unit) {
        cases.add(TestCase(name, body))
    }

    /** Registers a test that is expected to be skipped. */
    fun skip(name: String, reason: String) {
        cases.add(TestCase(name) { throw SkipException(reason) })
    }

    /**
     * Runs once before the first selected case.
     *
     * Used by the integration suite to start the framework exactly once - the
     * native side allows a single `PrepareDone` per process (until a full
     * `LF_Shutdown`), so per-test startup is not an option.
     */
    fun beforeAll(body: () -> Unit) {
        setup = body
    }

    /**
     * Runs once after the last case, even when cases failed.
     *
     * A failure here is reported as an extra synthetic test case, because a
     * teardown problem (a hang, a leaked framework) is a real defect.
     */
    fun afterAll(body: () -> Unit) {
        teardown = body
    }

    /**
     * Runs before EVERY case.
     *
     * Use it to reset per-case state (a fresh DataHandle, a cleared counter). A
     * failure here fails that one case and does not stop the suite.
     */
    fun beforeEach(body: () -> Unit) {
        eachBefore = body
    }

    /**
     * Runs after EVERY case, including failing ones.
     *
     * Because it also runs for a failing case, it must be written defensively: an
     * exception thrown here is attached to the case only when the case itself
     * passed, so a cleanup bug is never masked by an earlier assertion failure.
     */
    fun afterEach(body: () -> Unit) {
        eachAfter = body
    }

    internal fun cases(): List<TestCase> = cases

    internal fun runSetup() {
        setup?.invoke()
    }

    internal fun runTeardown() {
        teardown?.invoke()
    }

    internal fun runEachBefore() {
        eachBefore?.invoke()
    }

    internal fun runEachAfter() {
        eachAfter?.invoke()
    }

    internal fun hasTeardown(): Boolean = teardown != null
}

/** Counters for one suite or for the whole run. */
class Tally {
    var passed: Int = 0
    var failed: Int = 0
    var skipped: Int = 0
    var durationMs: Long = 0L

    fun add(other: Tally) {
        passed += other.passed
        failed += other.failed
        skipped += other.skipped
        durationMs += other.durationMs
    }
}

/**
 * Runs suites and writes the JSONL report.
 *
 * @param sink receives one line per event; the default writes to stdout and
 *        flushes immediately, so a hung test still leaves a usable log.
 */
class TestReporter(private val sink: (String) -> Unit = { line ->
    println(line)
    System.out.flush()
}) {

    private val total = Tally()

    fun reportSuite(suite: Suite, filter: (String) -> Boolean = { true }) {
        val selected = suite.cases().filter { filter(it.name) }
        emit(
            JsonValue.obj(
                "type" to "suite-start",
                "suite" to suite.name,
                "count" to selected.size
            )
        )

        val tally = Tally()
        val startedAt = System.nanoTime()

        var setupError: Throwable? = null
        try {
            suite.runSetup()
        } catch (t: Throwable) {
            setupError = t
        }

        if (setupError != null) {
            tally.failed++
            emit(
                JsonValue.obj(
                    "type" to "test", "suite" to suite.name, "name" to "<setup>",
                    "status" to "fail", "duration_ms" to 0, "error" to describe(setupError)
                )
            )
            System.err.println("[FAIL] ${suite.name} :: <setup>")
            setupError.printStackTrace(System.err)
        }

        for (case in selected) {
            if (setupError != null) {
                tally.skipped++
                emit(
                    JsonValue.obj(
                        "type" to "test", "suite" to suite.name, "name" to case.name,
                        "status" to "skip", "duration_ms" to 0,
                        "error" to "setup failed"
                    )
                )
                continue
            }

            val caseStart = System.nanoTime()
            var failure: Throwable? = null
            var skipped = false
            try {
                suite.runEachBefore()
                case.body()
            } catch (t: SkipException) {
                skipped = true
                failure = t
            } catch (t: Throwable) {
                failure = t
            }
            // Cleanup always runs. A cleanup failure is only reported when the case
            // itself passed, so the original defect is never masked.
            try {
                suite.runEachAfter()
            } catch (t: Throwable) {
                if (failure == null && !skipped) failure = t
            }
            val caseDuration = (System.nanoTime() - caseStart) / 1_000_000L

            when {
                skipped -> {
                    tally.skipped++
                    emit(
                        JsonValue.obj(
                            "type" to "test", "suite" to suite.name, "name" to case.name,
                            "status" to "skip", "duration_ms" to caseDuration,
                            "error" to (failure?.message ?: "")
                        )
                    )
                }

                failure != null -> {
                    tally.failed++
                    emit(
                        JsonValue.obj(
                            "type" to "test", "suite" to suite.name, "name" to case.name,
                            "status" to "fail", "duration_ms" to caseDuration,
                            "error" to describe(failure)
                        )
                    )
                    // The stack trace goes to stderr so that the JSONL stream stays
                    // machine-readable while a human still gets the full picture.
                    System.err.println("[FAIL] ${suite.name} :: ${case.name}")
                    failure.printStackTrace(System.err)
                }

                else -> {
                    tally.passed++
                    emit(
                        JsonValue.obj(
                            "type" to "test", "suite" to suite.name, "name" to case.name,
                            "status" to "pass", "duration_ms" to caseDuration
                        )
                    )
                }
            }
        }

        // Teardown always runs, and a teardown failure is a real defect: a leaked
        // framework makes every later suite in the same process unreliable.
        var teardownError: Throwable? = null
        try {
            suite.runTeardown()
        } catch (t: Throwable) {
            teardownError = t
        }
        if (teardownError != null) {
            tally.failed++
            emit(
                JsonValue.obj(
                    "type" to "test", "suite" to suite.name, "name" to "<teardown>",
                    "status" to "fail", "duration_ms" to 0, "error" to describe(teardownError)
                )
            )
            System.err.println("[FAIL] ${suite.name} :: <teardown>")
            teardownError.printStackTrace(System.err)
        }

        tally.durationMs = (System.nanoTime() - startedAt) / 1_000_000L
        total.add(tally)

        emit(
            JsonValue.obj(
                "type" to "suite-end",
                "suite" to suite.name,
                "passed" to tally.passed,
                "failed" to tally.failed,
                "skipped" to tally.skipped,
                "duration_ms" to tally.durationMs
            )
        )
    }

    /** Emits the run summary and returns the process exit code. */
    fun finish(): Int {
        emit(
            JsonValue.obj(
                "type" to "summary",
                "passed" to total.passed,
                "failed" to total.failed,
                "skipped" to total.skipped,
                "duration_ms" to total.durationMs
            )
        )
        return if (total.failed == 0) 0 else 1
    }

    private fun emit(value: JsonValue) {
        sink(value.toJson())
    }

    private fun describe(t: Throwable): String {
        val head = t.javaClass.simpleName + ": " + (t.message ?: "")
        val frame = t.stackTrace.firstOrNull()
        return if (frame == null) head else "$head (at $frame)"
    }
}

// ---------------------------------------------------------------------------
// Assertions
// ---------------------------------------------------------------------------

/** Fails the current test with [message] when [condition] is false. */
fun assertTrue(condition: Boolean, message: String = "expected condition to be true") {
    if (!condition) throw AssertionError(message)
}

/** Fails the current test when [condition] is true. */
fun assertFalse(condition: Boolean, message: String = "expected condition to be false") {
    if (condition) throw AssertionError(message)
}

/** Compares with [equals]; prints both sides in the failure message. */
fun assertEquals(expected: Any?, actual: Any?, message: String = "") {
    val equal = if (expected is ByteArray && actual is ByteArray) {
        expected.contentEquals(actual)
    } else {
        expected == actual
    }
    if (!equal) {
        val prefix = if (message.isEmpty()) "" else "$message: "
        throw AssertionError(
            "${prefix}expected <${render(expected)}> but was <${render(actual)}>"
        )
    }
}

/** Asserts that the block throws [T] (or a subclass). */
inline fun <reified T : Throwable> assertThrows(message: String = "", block: () -> Unit): T {
    try {
        block()
    } catch (t: Throwable) {
        if (t is T) return t
        throw AssertionError(
            "${if (message.isEmpty()) "" else "$message: "}expected ${T::class.simpleName} " +
                "but ${t.javaClass.simpleName} was thrown: ${t.message}"
        )
    }
    throw AssertionError(
        "${if (message.isEmpty()) "" else "$message: "}expected ${T::class.simpleName} but nothing was thrown"
    )
}

private fun render(value: Any?): String = when (value) {
    is ByteArray -> "byte[" + value.size + "]" + value.joinToString(",") { (it.toInt() and 0xFF).toString() }
    is String -> "\"" + value + "\""
    else -> value.toString()
}

/** Asserts two floating point values agree within [tolerance]. */
fun assertNear(expected: Double, actual: Double, tolerance: Double, message: String = "") {
    if (Math.abs(expected - actual) > tolerance) {
        val prefix = if (message.isEmpty()) "" else "$message: "
        throw AssertionError("${prefix}expected <$expected> +/- $tolerance but was <$actual>")
    }
}

/** Asserts that [needle] occurs in [haystack]. */
fun assertContains(haystack: String, needle: String, message: String = "") {
    if (!haystack.contains(needle)) {
        val prefix = if (message.isEmpty()) "" else "$message: "
        throw AssertionError("${prefix}expected to find <$needle> in <" + haystack.take(400) + ">")
    }
}

/**
 * Polls [predicate] until it returns true or [timeoutMs] elapses.
 *
 * Every asynchronous assertion goes through this instead of `Thread.sleep`: a fixed
 * sleep is either too short (flaky under load) or wastes wall clock. Returns the
 * final verdict so the caller decides how to report it.
 */
fun awaitUntil(
    timeoutMs: Long,
    description: String = "condition",
    intervalMs: Long = 25L,
    predicate: () -> Boolean
): Boolean {
    val deadline = System.nanoTime() + timeoutMs * 1_000_000L
    while (System.nanoTime() < deadline) {
        if (predicate()) return true
        try {
            Thread.sleep(intervalMs)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return false
        }
    }
    // One last look: the predicate may have become true while we were sleeping.
    val final = predicate()
    if (!final) System.err.println("[await] timed out after ${timeoutMs}ms waiting for $description")
    return final
}

/**
 * Decodes a NUL-framed UTF-8 text payload.
 *
 * Async results are RAW frames: they still carry the terminator the handler wrote,
 * so a plain `String(bytes)` would include a trailing `\u0000`. This applies the
 * same rule as [lingofuse.DataHandle.readString].
 */
fun decodeTextFrame(bytes: ByteArray): String {
    val nul = bytes.indexOfFirst { it == 0.toByte() }
    return if (nul < 0) String(bytes, Charsets.UTF_8) else String(bytes, 0, nul, Charsets.UTF_8)
}
