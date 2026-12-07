package lingofuse.test

import lingofuse.ffi.LibraryLoader
import lingofuse.ffi.NativeMethods
import java.io.File
import java.io.PrintWriter
import kotlin.system.exitProcess

/**
 * Entry point of the Kotlin test runner.
 *
 * Usage (all paths relative to the caller):
 * ```
 * kotlin-test-cli                        # every suite, JSONL to stdout
 * kotlin-test-cli --suite=data-handle    # one suite
 * kotlin-test-cli --jsonl=out/report.jsonl
 * kotlin-test-cli --list
 * ```
 *
 * ## Suite selection rules
 *
 * The `integration` and `lifecycle` suites both own process-global framework
 * state. They must never run in the same JVM, and the runner enforces that: if
 * both are selected at once it refuses with a clear message instead of producing
 * a misleading report.
 */
object TestMain {

    /** Suite name -> factory. Factories are used so a suite is only built when run. */
    private val suites: Map<String, () -> Suite> = linkedMapOf(
        "data-handle" to { dataHandleSuite() },
        "string-frame" to { stringFrameSuite() },
        "json" to { jsonSuite() },
        "lfio" to { lfioSuite() },
        "options" to { optionsSuite() },
        "async-state" to { asyncStateSuite() },
        "concurrency" to { concurrencySuite() },
        "negative" to { negativeSuite() },
        "integration" to { integrationSuite() },
        "lifecycle" to { lifecycleSuite() },
        "remote-async" to { remoteAsyncSuite() }
    )

    /** Suites that own process-global native state and must run alone. */
    private val exclusiveSuites = setOf("integration", "lifecycle", "remote-async", "negative")

    @JvmStatic
    fun main(args: Array<String>) {
        var suiteFilter: List<String> = emptyList()
        var jsonlPath: String? = null
        var nameFilter = ""
        var listOnly = false

        for (arg in args) {
            when {
                arg.startsWith("--suite=") ->
                    suiteFilter = arg.substringAfter('=').split(',').map { it.trim() }.filter { it.isNotEmpty() }

                arg.startsWith("--jsonl=") -> jsonlPath = arg.substringAfter('=')
                arg.startsWith("--filter=") -> nameFilter = arg.substringAfter('=')
                arg == "--list" -> listOnly = true
            }
        }

        if (listOnly) {
            for (name in suites.keys) println(name)
            return
        }

        val selected = if (suiteFilter.isEmpty()) suites.keys.toList() else suiteFilter
        val unknown = selected.filter { !suites.containsKey(it) }
        if (unknown.isNotEmpty()) {
            System.err.println("Unknown suite(s): $unknown; known: ${suites.keys}")
            exitProcess(2)
        }

        // Two exclusive suites in one JVM would corrupt each other's framework state.
        val exclusiveSelected = selected.filter { exclusiveSuites.contains(it) }
        if (exclusiveSelected.size > 1) {
            System.err.println(
                "Suites $exclusiveSelected both own process-global framework state; " +
                    "run them in separate processes (the test script does this)."
            )
            exitProcess(2)
        }

        val writer: PrintWriter? = jsonlPath?.let { path ->
            val parent = File(path).absoluteFile.parentFile
            if (parent != null) parent.mkdirs()
            PrintWriter(File(path), "UTF-8")
        }

        val reporter = TestReporter { line ->
            if (writer != null) {
                writer.println(line)
                writer.flush()
            } else {
                println(line)
                System.out.flush()
            }
        }

        System.err.println("[test] library = ${LibraryLoader.platformFileName()}")
        val missing = NativeMethods.missingSymbols()
        if (missing.isNotEmpty()) {
            System.err.println("[test] FATAL: missing exports: $missing")
            writer?.close()
            exitProcess(2)
        }
        System.err.println("[test] exports verified: ${NativeMethods.EXPORT_COUNT}")

        val beganAt = System.nanoTime()
        for (name in selected) {
            val suite = suites.getValue(name).invoke()
            System.err.println("[suite] $name (${suite.cases().size} cases)")
            reporter.reportSuite(suite) { caseName ->
                nameFilter.isEmpty() || caseName.contains(nameFilter, ignoreCase = true)
            }
        }

        val code = reporter.finish()
        writer?.close()

        val elapsed = (System.nanoTime() - beganAt) / 1_000_000L
        System.err.println("[test] finished in ${elapsed} ms, exit=$code")
        exitProcess(code)
    }
}
