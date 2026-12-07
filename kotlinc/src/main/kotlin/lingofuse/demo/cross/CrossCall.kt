package lingofuse.demo.cross

import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.Options
import lingofuse.address.Target
import lingofuse.demo.DemoArgs
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.random.Random
import kotlin.system.exitProcess

/**
 * Load generator of the cross-language demo.
 *
 * Pure consumer: exposes no application, prepares a client tunnel, then hammers
 * the peer's `add` and `inv_seri` from several threads for a fixed duration and
 * prints a summary.
 *
 * ## Why a thread pool and not coroutines
 *
 * Each worker thread performs a BLOCKING native call. Coroutines would need a
 * dispatcher sized exactly the same way to avoid starving, and would add a
 * dependency on kotlinx-coroutines, which this dependency-free binding does not
 * have. A fixed pool of N platform threads is the honest representation of "N
 * concurrent in-flight requests" here. (In the Z-style code base the equivalent
 * choice is `TCompute`, which is also a fixed worker model.)
 *
 * ## The two payloads
 *
 * ```
 * add      : [int32][int32]                -> [int32]
 * inv_seri : [u8][u16][u32][u64][str][f32] -> [f32][str][u64][u32][u16][u8]
 * ```
 *
 * Usage:
 * ```
 * cross-call
 * cross-call --endpoint=ipc:cross --app=demo --seconds=10 --threads=32
 * ```
 */
object CrossCall {

    private const val DEFAULT_ENDPOINT = "ipc:cross"
    private const val DEFAULT_APP_NAME = "demo"
    private const val DEFAULT_SECONDS = 10L
    private const val DEFAULT_THREADS = 32
    private const val DEFAULT_CALL_TIMEOUT_MS = 1_000L
    private const val DEFAULT_PAUSE_MS = 1L
    private const val NUMBER_MIN = 1
    private const val NUMBER_MAX = 1000
    private const val LOG_EVERY_NTH_CALL = 5_000L

    /** Counters shared by all workers. */
    private class Stats {
        val total = AtomicLong()
        val success = AtomicLong()
        val failed = AtomicLong()
        val addCalls = AtomicLong()
        val invCalls = AtomicLong()
    }

    @JvmStatic
    fun main(args: Array<String>) {
        val cli = DemoArgs(args)
        val endpoint = cli.string("endpoint", DEFAULT_ENDPOINT)
        val appName = cli.string("app", DEFAULT_APP_NAME)
        val seconds = cli.long("seconds", DEFAULT_SECONDS)
        val threads = cli.int("threads", DEFAULT_THREADS)
        val callTimeoutMs = cli.long("call-timeout-ms", DEFAULT_CALL_TIMEOUT_MS)
        val pauseMs = cli.long("pause-ms", DEFAULT_PAUSE_MS)
        val waitApiMs = cli.long("wait-api-ms", 20_000L)

        if (seconds <= 0L || threads <= 0) {
            println("[Call] FATAL: --seconds and --threads must be positive")
            exitProcess(2)
        }

        println("=== Cross Call (Client) ===")

        Options.setQuiet(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionTimeout(10_000L)

        Framework.resetPrepare()
        // No application: this process only consumes.
        val tag = Framework.prepareClient(endpoint, null)
        if (tag < 0) {
            println("[Call] FATAL: PrepareClient rejected $endpoint")
            exitProcess(1)
        }

        if (!Framework.startFramework()) {
            println("[Call] FATAL: PrepareDone failed and the main thread is not running")
            exitProcess(1)
        }

        // Waiting for the mesh to advertise the API turns "the peer has not
        // connected yet" into a clean, explicit wait instead of a burst of
        // timeouts that would pollute the success rate.
        if (waitApiMs > 0L) {
            print("[Call] Waiting for '$appName.add' to appear on the mesh...")
            val visible = LingoFuseStatus.waitForApi(appName, "add", waitApiMs)
            println(if (visible) " visible." else " NOT visible (continuing anyway).")
        }

        println(
            "[Call] Connected to $endpoint. Starting ${seconds}-second load test " +
                "with $threads threads..."
        )

        val stats = Stats()
        val stop = AtomicBoolean(false)
        val started = CountDownLatch(threads)
        val finished = CountDownLatch(threads)

        val startNanos = System.nanoTime()
        for (index in 0 until threads) {
            val worker = Thread({
                started.countDown()
                try {
                    runWorker(index, appName, stop, stats, callTimeoutMs, pauseMs)
                } catch (t: Throwable) {
                    println("[Call $index] worker crashed: $t")
                    t.printStackTrace()
                } finally {
                    finished.countDown()
                }
            }, "lf-call-$index")
            worker.isDaemon = true
            worker.start()
        }

        try {
            started.await()
            Thread.sleep(seconds * 1_000L)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        stop.set(true)

        // Workers finish their current in-flight call before exiting; the call
        // timeout bounds that wait.
        finished.await()

        val elapsed = (System.nanoTime() - startNanos) / 1_000_000_000.0
        val total = stats.total.get()
        val success = stats.success.get()
        val failed = stats.failed.get()
        val successRate = if (total > 0) 100.0 * success / total else 0.0
        val throughput = if (elapsed > 0.0) total / elapsed else 0.0
        val successThroughput = if (elapsed > 0.0) success / elapsed else 0.0

        println()
        println("[Call] Load test summary")
        println("         duration          : " + String.format("%.3f", elapsed) + " s")
        println("         total calls       : $total")
        println("         success           : $success (" + String.format("%.2f", successRate) + " %)")
        println("         failed            : $failed")
        println("         add calls         : " + stats.addCalls.get())
        println("         inv_seri calls    : " + stats.invCalls.get())
        println("         throughput        : " + String.format("%.2f", throughput) + " calls/s")
        println("         success throughput: " + String.format("%.2f", successThroughput) + " calls/s")

        println()
        println("[Call] Shutting down...")
        Framework.exitMainThread()
        Framework.shutdown()
        println("[Call] Bye.")

        if (total == 0L) exitProcess(1)
    }

    /**
     * One load-generating thread: alternating `add` and `inv_seri` calls until
     * [stop] is raised.
     */
    private fun runWorker(
        index: Int,
        appName: String,
        stop: AtomicBoolean,
        stats: Stats,
        callTimeoutMs: Long,
        pauseMs: Long
    ) {
        val random = Random(index * 2_654_435_761L + System.nanoTime())
        var iteration = 0L
        val target = Target.App(appName)

        while (!stop.get()) {
            iteration++
            val logThis = iteration % LOG_EVERY_NTH_CALL == 0L

            if (random.nextInt(2) == 0) {
                val a = random.nextInt(NUMBER_MIN, NUMBER_MAX + 1)
                val b = random.nextInt(NUMBER_MIN, NUMBER_MAX + 1)
                val sum = remoteAdd(target, a, b, callTimeoutMs)
                stats.total.incrementAndGet()
                stats.addCalls.incrementAndGet()
                if (sum != null) {
                    stats.success.incrementAndGet()
                    if (logThis) println("[Call $index] add($a, $b) = $sum")
                } else {
                    stats.failed.incrementAndGet()
                    if (logThis) println("[Call $index] add($a, $b) timed out or failed.")
                }
            } else {
                val text = remoteInvSeri(target, callTimeoutMs)
                stats.total.incrementAndGet()
                stats.invCalls.incrementAndGet()
                if (text != null) {
                    stats.success.incrementAndGet()
                    if (logThis) println("[Call $index] $text")
                } else {
                    stats.failed.incrementAndGet()
                    if (logThis) println("[Call $index] inv_seri timed out or failed.")
                }
            }

            if (pauseMs > 0L) {
                try {
                    Thread.sleep(pauseMs)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return
                }
            }
        }
    }

    /** Returns the peer's sum, or null when the call failed or timed out. */
    private fun remoteAdd(target: Target, a: Int, b: Int, timeoutMs: Long): Int? {
        DataHandle("add").use { param ->
            param.writeInt32(a)
            param.writeInt32(b)
            Framework.call(target, param, timeoutMs).use { response ->
                if (response.size == 0L) return null
                response.position = 0L
                return response.readInt32()
            }
        }
    }

    /**
     * Calls `inv_seri` and formats the reply the same way the C++ demo does, so
     * that outputs from every language can be diffed.
     */
    private fun remoteInvSeri(target: Target, timeoutMs: Long): String? {
        val b = 200
        val w = 0x10
        val c = 0x2FL
        val u = 0x3FL
        val s = "hello world"
        val f = 3.14f

        DataHandle("inv_seri").use { param ->
            param.writeUInt8(b)
            param.writeUInt16(w)
            param.writeUInt32(c)
            param.writeUInt64(u)
            param.writeString(s)
            param.writeSingle(f)

            Framework.call(target, param, timeoutMs).use { response ->
                if (response.size == 0L) return null
                response.position = 0L

                val rf = response.readSingle()
                val rs = response.readString()
                val ru = response.readUInt64()
                val rc = response.readUInt32()
                val rw = response.readUInt16()
                val rb = response.readUInt8()

                return "reply: [$rb, $rw, $rc, ${java.lang.Long.toUnsignedString(ru)}, \"$rs\", $rf]" +
                    "  original: [$b, $w, $c, ${java.lang.Long.toUnsignedString(u)}, \"$s\", $f]"
            }
        }
    }
}
