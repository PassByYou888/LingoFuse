package lingofuse.test

import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.Options
import lingofuse.address.Target
import lingofuse.async.AsyncResult
import java.lang.management.ManagementFactory
import kotlin.system.exitProcess

/**
 * Cross-process asynchronous suite: the only place where a real timeout happens.
 *
 * A local-first async call is served inline (see [Framework.asyncCall]), so a
 * timeout cannot be observed inside the integration suite. Here the peer is a
 * separate process - normally the Kotlin cross-node, which exposes a deliberately
 * slow `slow` API - so the request genuinely leaves this JVM, the caller can give
 * up first, and the reply arrives afterwards.
 *
 * That last sequence is the crash-prone path of the whole async design: the
 * trampoline must still be mapped when the late reply lands. Only an out-of-process
 * peer can exercise it.
 *
 * ## Configuration
 *
 * The suite reads two environment variables, set by the test script:
 *
 * ```
 * LF_TEST_ENDPOINT  e.g. ipc:cross      (required; empty => suite skips)
 * LF_TEST_APP       e.g. demo           (optional, default "demo")
 * ```
 *
 * Environment variables are used instead of `-D` arguments because both PowerShell
 * and cmd mangle `-Dname.with.dots=value` on the command line.
 *
 * This suite is EXCLUSIVE: it starts its own framework and must run alone.
 */
fun remoteAsyncSuite(): Suite = Suite("remote-async").apply {

    val endpoint = System.getenv("LF_TEST_ENDPOINT") ?: ""
    val appName = System.getenv("LF_TEST_APP")?.takeIf { it.isNotBlank() } ?: "demo"
    val pid = ManagementFactory.getRuntimeMXBean().name

    beforeAll {
        if (endpoint.isBlank()) return@beforeAll

        Options.setQuiet(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)

        Framework.resetPrepare()
        if (Framework.prepareClient(endpoint, null) < 0) {
            println("[remote-async] pid=$pid FATAL: cannot prepare client for '$endpoint'")
            exitProcess(1)
        }
        if (!Framework.startFramework()) {
            println("[remote-async] pid=$pid FATAL: framework did not start")
            exitProcess(1)
        }
        // The node registers its APIs a moment after the coordinator is up.
        val visible = LingoFuseStatus.waitForApi(appName, "slow", 20_000L)
        println("[remote-async] pid=$pid endpoint='$endpoint' app='$appName' visible=$visible")
    }

    afterAll {
        if (endpoint.isBlank()) return@afterAll
        Framework.exitMainThread()
        Framework.shutdown()
    }

    /** Every case skips itself when the suite was not configured. */
    fun requireEndpoint() {
        if (endpoint.isBlank()) {
            throw SkipException("LF_TEST_ENDPOINT is not set; start a remote peer first")
        }
    }

    test("remote peer answers a synchronous call") {
        requireEndpoint()
        DataHandle("add").use { request ->
            request.writeInt32(3)
            request.writeInt32(4)
            Framework.call(Target.App(appName), request, 5_000L).use { response ->
                assertEquals(7, response.readInt32(), "peer sum")
            }
        }
    }

    test("remote asynchronous call round-trips") {
        requireEndpoint()
        // `add` is the only API every language's cross-node exposes, so the suite
        // stays usable against a C++/Go/Rust node as well.
        DataHandle("add").use { request ->
            request.writeInt32(11)
            request.writeInt32(31)
            val task = Framework.asyncCall(Target.App(appName), request)
            assertTrue(task != null, "must be queued")
            val outcome = task!!.await(10_000L)
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            val bytes = outcome.bytesOrEmpty()
            assertEquals(4, bytes.size, "add replies with one raw int32, no terminator")
            assertEquals(42, java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).int, "sum")
        }
    }

    test("remote asynchronous sequenced call round-trips") {
        requireEndpoint()
        DataHandle("add").use { request ->
            request.writeInt32(-2)
            request.writeInt32(2)
            val task = Framework.asyncSequencedCall(Target.App(appName), request)
            assertTrue(task != null, "must be queued")
            val outcome = task!!.await(10_000L)
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            val bytes = outcome.bytesOrEmpty()
            assertEquals(4, bytes.size, "raw int32 payload")
            assertEquals(0, java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).int, "sum")
        }
    }

    test("a real timeout is reported and the late reply is delivered safely") {
        requireEndpoint()
        DataHandle("slow").use { request ->
            request.writeString("tick")
            val task = Framework.asyncCall(Target.App(appName), request)
            assertTrue(task != null, "must be queued")

            // The peer sleeps for ~1.2 s, so 150 ms must expire first.
            val first = task!!.await(150L)
            assertTrue(first is AsyncResult.Timeout, "expected Timeout, got $first")
            assertFalse(task.isDone, "the task is still pending after the waiter gave up")

            // The abandoned trampoline must still receive the late callback.
            val second = task.await(15_000L)
            assertTrue(second is AsyncResult.Success, "late reply must be captured, got $second")
            assertEquals("slow:tick", decodeTextFrame(second.bytesOrEmpty()), "late payload")
        }
    }

    // ------------------------------------------------------------------
    // Load, bulk and error paths across a real process boundary
    // ------------------------------------------------------------------

    test("sixteen asynchronous calls can be in flight at once") {
        requireEndpoint()
        val tasks = (1..16).map { index ->
            DataHandle("add").use { request ->
                request.writeInt32(index)
                request.writeInt32(index * 2)
                val task = Framework.asyncCall(Target.App(appName), request)
                assertTrue(task != null, "call $index must be queued")
                task!!
            }
        }
        for ((index, task) in tasks.withIndex()) {
            val outcome = task.await(30_000L)
            assertTrue(outcome is AsyncResult.Success, "call ${index + 1}: $outcome")
            val bytes = outcome.bytesOrEmpty()
            assertEquals(4, bytes.size, "one int32")
            val sum = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).int
            assertEquals((index + 1) * 3, sum, "sum of call ${index + 1}")
        }
    }

    test("a synchronous call that misses its deadline returns an empty handle") {
        requireEndpoint()
        DataHandle("slow").use { request ->
            request.writeString("too-slow")
            val started = System.nanoTime()
            Framework.call(Target.App(appName), request, 150L).use { response ->
                assertEquals(0L, response.size, "a timed-out call has no body")
            }
            val elapsed = (System.nanoTime() - started) / 1_000_000L
            assertTrue(elapsed >= 100L, "the deadline must actually be honoured (took $elapsed ms)")
        }
    }

    test("a 256 KiB typed payload crosses the process boundary") {
        requireEndpoint()
        val text = "跨进程".repeat(43_690) // 43690 * 9 bytes = 393210 bytes
        DataHandle("inv_seri").use { request ->
            request.writeUInt8(1)
            request.writeUInt16(2)
            request.writeUInt32(3L)
            request.writeUInt64(4L)
            request.writeString(text)
            request.writeSingle(1.5f)
            Framework.call(Target.App(appName), request, 30_000L).use { response ->
                assertEquals(1.5f, response.readSingle(), "float")
                val echoed = response.readString()
                assertEquals(text.length, echoed.length, "string length")
                assertEquals(text, echoed, "string content")
                assertEquals(4L, response.readUInt64(), "uint64")
                assertEquals(3L, response.readUInt32(), "uint32")
                assertEquals(2, response.readUInt16(), "uint16")
                assertEquals(1, response.readUInt8(), "uint8")
            }
        }
    }

    test("twenty sequential calls stay correct") {
        requireEndpoint()
        repeat(20) { index ->
            DataHandle("add").use { request ->
                request.writeInt32(index)
                request.writeInt32(1)
                Framework.call(Target.App(appName), request, 10_000L).use { response ->
                    assertEquals(index + 1, response.readInt32(), "call $index")
                }
            }
        }
    }

    test("notify to the remote app is accepted even without a handler") {
        requireEndpoint()
        // The cross node registers no notify API. A one-way send must still return
        // without throwing; the framework is free to drop it.
        DataHandle("no_remote_notify").use { note ->
            note.writeString("dropped")
            Framework.notify(Target.App(appName), note)
        }
        assertTrue(true, "notify returned")
    }

    test("an asynchronous call to an unregistered API reports 'no answer', not a crash") {
        requireEndpoint()
        DataHandle("echo_not_registered_on_this_peer").use { request ->
            request.writeString("hi")
            val task = Framework.asyncCall(Target.App(appName), request)
            assertTrue(task != null, "the framework queues the attempt")
            val outcome = task!!.await(10_000L)
            val emptySuccess = outcome is AsyncResult.Success && outcome.bytesOrEmpty().isEmpty()
            val notQueued = outcome is AsyncResult.NotQueued
            assertTrue(
                emptySuccess || notQueued,
                "expected an empty success or NotQueued, got $outcome"
            )
        }
    }

    test("a synchronous call to an unregistered remote API returns an empty handle") {
        requireEndpoint()
        DataHandle("echo_not_registered_on_this_peer").use { request ->
            request.writeString("hi")
            Framework.call(Target.App(appName), request, 5_000L).use { response ->
                assertEquals(0L, response.size, "no route must yield an empty handle")
            }
        }
    }

    test("a sequenced asynchronous call to an unregistered API is also safe") {
        requireEndpoint()
        DataHandle("echo_not_registered_on_this_peer").use { request ->
            request.writeString("hi")
            val task = Framework.asyncSequencedCall(Target.App(appName), request)
            assertTrue(task != null, "queued")
            val outcome = task!!.await(10_000L)
            val emptySuccess = outcome is AsyncResult.Success && outcome.bytesOrEmpty().isEmpty()
            val notQueued = outcome is AsyncResult.NotQueued
            assertTrue(emptySuccess || notQueued, "outcome: $outcome")
        }
    }
}
