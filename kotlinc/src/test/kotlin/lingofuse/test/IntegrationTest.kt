package lingofuse.test

import lingofuse.AppHandle
import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.Options
import lingofuse.P2PRegistry
import lingofuse.address.Target
import lingofuse.async.AsyncResult
import lingofuse.errors.LingoFuseObjectDisposedException
import lingofuse.errors.LingoFuseRegistrationException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

/**
 * End-to-end suite: one framework, one endpoint, every addressing mode.
 *
 * ## Why one suite drives everything
 *
 * `LF_PrepareDone` succeeds only once per process (until a full `LF_Shutdown`),
 * and the option block must be final before the client tunnel exists. Starting
 * the framework per test is therefore impossible; the suite starts it once in
 * [Suite.beforeAll] and runs a fixed, ordered sequence against it.
 *
 * ## Determinism rules
 *
 *  - Nothing sleeps "long enough". Every wait is a poll with an explicit deadline
 *    ([awaitUntil]) or a native readiness query ([LingoFuseStatus.waitForApi]).
 *  - The mesh cache lags by a few seconds, so tests that assert on it poll instead
 *    of reading once.
 *  - The one test that deliberately times out uses a handler with a known delay,
 *    so the timeout cannot race with a fast reply.
 */
fun integrationSuite(): Suite = Suite("integration").apply {

    val group = "kotlin_it_group"
    val notifyCount = AtomicInteger()
    val p2pNoteCount = AtomicInteger()
    val sequence = CopyOnWriteArrayList<Int>()
    val callbackErrors = CopyOnWriteArrayList<String>()

    beforeAll {
        Options.setQuiet(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)
        // Measured: IPC_Serv_MaxMsgSize caps the server command queue, NOT the data
        // payload - with a 1 KiB cap an 8 MiB payload still round-trips intact. So the
        // multi-megabyte test below proves the data plane, and it does not need this
        // option raised. Only the worker count is tuned here.
        Options.setIpcServThreadCount(4)
        Options.setP2pName(group)

        Framework.setCallbackErrorHandler { source, error ->
            callbackErrors.add(source + ": " + error.message)
        }
        // Keep the JSONL stream clean: the handler above already records failures.
        Framework.setCallbackErrorStderrFallback(false)

        Ctx.app = AppHandle(Ctx.APP_NAME, "Kotlin integration suite")

        Ctx.app.registerCallOrThrow("echo", "echo a string") { input, output ->
            output.writeString("echo:" + input.readString())
        }
        Ctx.app.registerCallOrThrow("add", "add two int32") { input, output ->
            output.writeInt32(input.readInt32() + input.readInt32())
        }
        Ctx.app.registerCallOrThrow("whoami", "return the sender uid") { input, output ->
            output.writeBytes(input.p2pUid())
        }
        Ctx.app.registerCallOrThrow("inv_seri", "reversed typed sequence") { input, output ->
            val b = input.readUInt8()
            val w = input.readUInt16()
            val c = input.readUInt32()
            val u = input.readUInt64()
            val s = input.readString()
            val f = input.readSingle()
            output.writeSingle(f)
            output.writeString(s)
            output.writeUInt64(u)
            output.writeUInt32(c)
            output.writeUInt16(w)
            output.writeUInt8(b)
        }
        Ctx.app.registerCallOrThrow("boom", "always throws") { _, _ ->
            throw IllegalStateException("deliberate handler failure")
        }
        Ctx.app.registerCallOrThrow("noop", "writes nothing") { _, _ ->
            // Intentionally empty: models an API that acknowledges without a body.
        }
        Ctx.app.registerCallOrThrow("slow", "replies after a delay") { input, output ->
            Thread.sleep(Ctx.SLOW_DELAY_MS)
            output.writeString("slow:" + input.readString())
        }
        Ctx.app.registerNotifyOrThrow("progress", "one-way counter") { input ->
            input.readInt32()
            notifyCount.incrementAndGet()
        }
        Ctx.app.registerNotifyOrThrow("seq_in", "ordered counter") { input ->
            sequence.add(input.readInt32())
        }

        P2PRegistry.registerCall("p2p_echo", "process-wide echo") { input, output ->
            output.writeString("p2p:" + input.readString())
        }
        P2PRegistry.registerNotify("p2p_note", "process-wide one-way counter") { input ->
            input.readString()
            p2pNoteCount.incrementAndGet()
        }

        // The tag ids are opaque handles, not an ordering guarantee; only their
        // positivity carries meaning (negative == rejected).
        assertTrue(Framework.prepareService(Ctx.ENDPOINT, Ctx.ENDPOINT) > 0, "prepareService tag")
        assertTrue(Framework.prepareClient(Ctx.ENDPOINT, Ctx.app) > 0, "prepareClient tag")
        assertTrue(Framework.startFramework(), "startFramework")

        // LF v5.05 sometimes spends tens of seconds in its own IPC self-test repair
        // loop before the service actually listens ("Server appears deadlocked ...
        // entering repair mode"), so every case that ran earlier saw an empty mesh.
        // Wait once, here, with a budget that covers the repair loop; the per-case
        // assertions below then describe behaviour, not startup luck.
        val visibleFrom = System.nanoTime()
        assertTrue(
            LingoFuseStatus.waitForApi(Ctx.APP_NAME, "echo", 90_000L, 100L),
            "app '${Ctx.APP_NAME}' never became visible within 90 s " +
                "(LF init race, see README §18 item 1)"
        )
        Ctx.visibleAfterMs = (System.nanoTime() - visibleFrom) / 1_000_000L
    }

    afterAll {
        // Teardown order mirrors the documented shutdown sequence. The suite must
        // leave the process clean even when a case failed, so every step is
        // individually guarded.
        try {
            Framework.exitMainThread()
        } catch (_: Throwable) {
        }
        try {
            Ctx.app.close()
        } catch (_: Throwable) {
        }
        try {
            P2PRegistry.clear()
        } catch (_: Throwable) {
        }
        try {
            Framework.setCallbackErrorHandler(null)
            Framework.setCallbackErrorStderrFallback(true)
            Framework.shutdown()
        } catch (_: Throwable) {
        }
    }

    test("main thread is running") {
        assertTrue(LingoFuseStatus.checkMainThread(), "simulated main thread must be up")
    }

    test("local call reaches the handler") {
        DataHandle("add").use { request ->
            request.writeInt32(20)
            request.writeInt32(22)
            Ctx.app.localCall(request).use { response ->
                assertEquals(4L, response.size, "response size")
                assertEquals(42, response.readInt32(), "sum")
            }
        }
    }

    test("local call to an unknown API returns an empty handle") {
        DataHandle("no_such_api").use { request ->
            Ctx.app.localCall(request).use { response ->
                assertEquals(0L, response.size, "unknown api must not produce a body")
            }
        }
    }

    test("app is visible on the mesh") {
        // beforeAll already waited for visibility (up to 90 s); this is just a guard.
        assertTrue(
            LingoFuseStatus.waitForApi(Ctx.APP_NAME, "echo", 5_000L),
            "app '${Ctx.APP_NAME}' with api 'echo' must become visible " +
                "(visibleAfterMs=${Ctx.visibleAfterMs})"
        )
        assertTrue(LingoFuseStatus.checkApp(Ctx.APP_NAME), "checkApp")
        assertFalse(LingoFuseStatus.checkApp("NoSuchApp_" + System.nanoTime()), "unknown app")
    }

    test("remote call by app name with a unicode payload") {
        val text = "你好，世界 / 한국어 / 日本語"
        DataHandle("echo").use { request ->
            request.writeString(text)
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals("echo:$text", response.readString(), "unicode round-trip")
            }
        }
    }

    test("remote call with a 32 KiB payload") {
        val text = "A".repeat(32 * 1024 - 8)
        DataHandle("echo").use { request ->
            request.writeString(text)
            Framework.call(Target.App(Ctx.APP_NAME), request, 10_000L).use { response ->
                val echoed = response.readString()
                assertEquals("echo:".length + text.length, echoed.length, "length")
                assertEquals("echo:$text", echoed, "content")
            }
        }
    }

    test("typed sequence survives the round trip") {
        DataHandle("inv_seri").use { request ->
            request.writeUInt8(200)
            request.writeUInt16(0x10)
            request.writeUInt32(0x2FL)
            request.writeUInt64(0x3FL)
            request.writeString("hello world")
            request.writeSingle(3.14f)
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals(3.14f, response.readSingle(), "float")
                assertEquals("hello world", response.readString(), "string")
                assertEquals(0x3FL, response.readUInt64(), "uint64")
                assertEquals(0x2FL, response.readUInt32(), "uint32")
                assertEquals(0x10, response.readUInt16(), "uint16")
                assertEquals(200, response.readUInt8(), "uint8")
            }
        }
    }

    test("call to an unknown API times out with an empty handle") {
        DataHandle("missing_api").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 1_500L).use { response ->
                assertEquals(0L, response.size, "no route must yield an empty handle, not an exception")
            }
        }
    }

    test("tryCall maps an empty response to null and frees the handle") {
        DataHandle("missing_api").use { request ->
            val response = Framework.tryCall(Target.App(Ctx.APP_NAME), request, 1_500L)
            assertEquals(null, response, "tryCall must return null for an empty answer")
        }
    }

    test("uid addressing reaches the same handler") {
        val uid = DataHandle("whoami").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals(32L, response.size, "whoami must return exactly one uid")
                response.readUid()
            }
        }
        assertFalse(Target.isNullUid(uid), "sender uid must not be all zeroes")

        DataHandle("echo").use { request ->
            request.writeString("via uid")
            Framework.call(Target.Uid(uid), request, 5_000L).use { response ->
                assertEquals("echo:via uid", response.readString(), "uid round-trip")
            }
        }
    }

    test("p2p group addressing reaches the process-wide endpoint") {
        assertTrue(
            LingoFuseStatus.waitForP2pApi(group, "p2p_echo", 20_000L),
            "p2p api must become visible"
        )
        DataHandle("p2p_echo").use { request ->
            request.writeString("group")
            Framework.call(Target.P2p(group), request, 5_000L).use { response ->
                assertEquals("p2p:group", response.readString(), "group round-trip")
            }
        }
    }

    test("asynchronous call delivers the payload") {
        DataHandle("echo").use { request ->
            request.writeString("async")
            val task = Framework.asyncCall(Target.App(Ctx.APP_NAME), request)
            assertTrue(task != null, "async call must be queued")
            val outcome = task!!.await(10_000L)
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            assertEquals("echo:async", decodeTextFrame(outcome.bytesOrEmpty()), "payload")
        }
    }

    test("asynchronous sequenced call delivers the payload") {
        DataHandle("echo").use { request ->
            request.writeString("async-seq")
            val task = Framework.asyncSequencedCall(Target.App(Ctx.APP_NAME), request)
            assertTrue(task != null, "sequenced async call must be queued")
            val outcome = task!!.await(10_000L)
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            assertEquals("echo:async-seq", decodeTextFrame(outcome.bytesOrEmpty()), "payload")
        }
    }

    test("local-first async call may already be complete when it returns") {
        // Measured behaviour: a local-first async request is served inline, so the
        // task can be done before asyncCall returns. This is documented on
        // Framework.asyncCall and is the reason a timeout cannot be observed
        // in-process; the remote-async suite covers the real timeout path.
        DataHandle("slow").use { request ->
            request.writeString("inline")
            val task = Framework.asyncCall(Target.App(Ctx.APP_NAME), request)
            assertTrue(task != null, "async call must be queued")
            assertTrue(task!!.isDone, "local-first async work runs inline")
            val outcome = task.await(5_000L)
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            assertEquals("slow:inline", decodeTextFrame(outcome.bytesOrEmpty()), "payload")
        }
    }

    test("notify is delivered once") {
        val before = notifyCount.get()
        DataHandle("progress").use { note ->
            note.writeInt32(before)
            Framework.notify(Target.App(Ctx.APP_NAME), note)
        }
        assertTrue(
            awaitUntil(5_000L) { notifyCount.get() > before },
            "notify handler must run"
        )
    }

    test("sequenced notify preserves FIFO order") {
        sequence.clear()
        val total = 100
        for (i in 1..total) {
            DataHandle("seq_in").use { note ->
                note.writeInt32(i)
                Framework.sequencedNotify(Target.App(Ctx.APP_NAME), note)
            }
        }
        assertTrue(
            awaitUntil(20_000L) { sequence.size >= total },
            "all sequenced notifications must arrive (got ${sequence.size})"
        )
        assertEquals((1..total).toList(), sequence.toList(), "strict FIFO order")
    }

    test("a throwing handler is reported and yields an empty response") {
        callbackErrors.clear()
        DataHandle("boom").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals(0L, response.size, "failed handler must not produce a body")
            }
        }
        assertTrue(
            callbackErrors.any { it.contains("boom") },
            "callback error must be reported, got $callbackErrors"
        )
    }

    test("duplicate registration is rejected without leaking the old one") {
        assertFalse(
            Ctx.app.registerCall("echo", "duplicate") { _, _ -> },
            "second registration of the same api must be rejected"
        )
        assertThrows<LingoFuseRegistrationException>("registerCallOrThrow") {
            Ctx.app.registerCallOrThrow("echo", "duplicate") { _, _ -> }
        }
        // The original registration must still work after the rejected duplicate.
        DataHandle("echo").use { request ->
            request.writeString("still here")
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals("echo:still here", response.readString(), "original handler intact")
            }
        }
    }

    test("unregister removes the api and it can be registered again") {
        assertTrue(Ctx.app.unregister("add"), "unregister must report success")
        assertTrue(
            awaitUntil(5_000L) { !LingoFuseStatus.checkApi(Ctx.APP_NAME, "add") },
            "local api view must drop the unregistered name"
        )
        // Re-register with a different body to prove the new registration is live.
        assertTrue(
            Ctx.app.registerCall("add", "add again") { input, output ->
                output.writeInt32(input.readInt32() * input.readInt32())
            },
            "re-registration must succeed"
        )
        assertTrue(LingoFuseStatus.waitForApi(Ctx.APP_NAME, "add", 10_000L), "api must reappear")
        DataHandle("add").use { request ->
            request.writeInt32(6)
            request.writeInt32(7)
            Ctx.app.localCall(request).use { response ->
                assertEquals(42, response.readInt32(), "new handler must be used")
            }
        }
    }

    test("app name helpers agree with the native side") {
        assertEquals(Ctx.APP_NAME, Framework.appName(Ctx.app), "appName")
        assertTrue(Framework.generateAppName().isNotEmpty(), "generateAppName")
    }

    test("live options keep working after start, latched ones do not read back") {
        // P2P group name is a LIVE setting: it applies immediately and reads back.
        Options.setP2pName(group)
        assertEquals(group, Options.getP2pName(), "live p2p name")

        // Startup-latched numeric options still accept a write (the library logs the
        // change) but LF_GetOption keeps returning the startup snapshot. Asserting
        // the measured behaviour here documents the trap instead of hiding it; the
        // options suite covers the read-back path where it is meaningful.
        Options.setWaitConnectionTimeout(7_500L)
        assertEquals(
            10_000L,
            Options.getWaitConnectionTimeout(),
            "getOption reports the startup snapshot once the framework is running"
        )
    }

    test("status queue accepts injected messages") {
        LingoFuseStatus.postStatus("kotlin-binding-status-probe")
        assertTrue(
            awaitUntil(5_000L) { LingoFuseStatus.drainStatus(200).any { it.contains("kotlin-binding-status-probe") } },
            "injected status must be readable"
        )
    }

    test("closing the app stops local dispatch") {
        val probe = AppHandle("KotlinITProbe", "closes immediately")
        probe.close()
        assertFalse(probe.isValid, "closed app")
        assertThrows<LingoFuseObjectDisposedException>("localCall after close") {
            DataHandle("add").use { request -> probe.localCall(request) }
        }
    }

    // ------------------------------------------------------------------
    // Extension cases: the remaining addressing x verb combinations
    // ------------------------------------------------------------------

    test("p2p group notify reaches the process-wide handler") {
        assertTrue(
            LingoFuseStatus.waitForP2pApi(group, "p2p_note", 20_000L),
            "p2p notify api must become visible"
        )
        val before = p2pNoteCount.get()
        DataHandle("p2p_note").use { note ->
            note.writeString("group-note")
            Framework.notify(Target.P2p(group), note)
        }
        assertTrue(awaitUntil(5_000L) { p2pNoteCount.get() > before }, "p2p notify handler must run")
    }

    test("uid addressing accepts a notify") {
        val uid = DataHandle("whoami").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { it.readUid() }
        }
        val before = notifyCount.get()
        DataHandle("progress").use { note ->
            note.writeInt32(before)
            Framework.notify(Target.Uid(uid), note)
        }
        assertTrue(awaitUntil(5_000L) { notifyCount.get() > before }, "uid notify must reach the handler")
    }

    test("a one-megabyte payload survives a synchronous call") {
        val text = "B".repeat((1 shl 20) - 8)
        DataHandle("echo").use { request ->
            request.writeString(text)
            Framework.call(Target.App(Ctx.APP_NAME), request, 30_000L).use { response ->
                val echoed = response.readString()
                assertEquals("echo:".length + text.length, echoed.length, "length")
                assertEquals("echo:$text", echoed, "content")
            }
        }
    }

    test("an API that writes nothing returns an empty response") {
        DataHandle("noop").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals(0L, response.size, "no body")
            }
        }
    }

    test("remote routing is case insensitive on the API name") {
        for (spelling in listOf("ECHO", "Echo", "eChO")) {
            DataHandle(spelling).use { request ->
                request.writeString(spelling)
                Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                    assertEquals("echo:$spelling", response.readString(), "spelling '$spelling'")
                }
            }
        }
    }

    test("a handler that under-reads its request is reported, not fatal") {
        // `add` reads two int32 values; an empty request makes it throw. The call must
        // come back as an empty response and the failure must surface on the error
        // channel, exactly like `boom`.
        callbackErrors.clear()
        DataHandle("add").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals(0L, response.size, "failed decode must not produce a body")
            }
        }
        assertTrue(
            callbackErrors.any { it.contains("add") },
            "the decode failure must be reported, got $callbackErrors"
        )
    }

    test("notify to an API that does not exist on a live app is a no-op") {
        DataHandle("no_such_notify").use { note ->
            note.writeString("dropped")
            Framework.notify(Target.App(Ctx.APP_NAME), note) // must not throw
        }
        assertTrue(true, "notify returned")
    }

    test("generateAppName produces distinct names") {
        val names = (0 until 100).map { Framework.generateAppName() }.toSet()
        assertEquals(100, names.size, "100 calls must produce 100 distinct names")
    }

    test("drainStatus honours the limit") {
        LingoFuseStatus.postStatus("limit-probe-a")
        LingoFuseStatus.postStatus("limit-probe-b")
        val one = LingoFuseStatus.drainStatus(1)
        assertTrue(one.size <= 1, "at most one message, got ${one.size}")
        // The rest must still be drainable rather than lost with the limit.
        LingoFuseStatus.drainStatus(200)
    }

    test("the sender uid is stable across local calls") {
        val first = DataHandle("whoami").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { it.readUid() }
        }
        val second = DataHandle("whoami").use { request ->
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { it.readUid() }
        }
        assertEquals(
            lingofuse.ffi.NativeTypes.hex(first),
            lingofuse.ffi.NativeTypes.hex(second),
            "the local uid must not change per call"
        )
    }

    test("checkApi distinguishes a known API from an unknown one") {
        assertTrue(LingoFuseStatus.checkApi(Ctx.APP_NAME, "echo"), "echo is registered")
        assertFalse(
            LingoFuseStatus.checkApi(Ctx.APP_NAME, "NoSuchApi_" + System.nanoTime()),
            "unknown api"
        )
    }

    test("drainStatus with a zero limit returns nothing and consumes nothing") {
        LingoFuseStatus.postStatus("zero-limit-probe")
        assertEquals(0, LingoFuseStatus.drainStatus(0).size, "zero limit")
        assertTrue(
            awaitUntil(5_000L) { LingoFuseStatus.drainStatus(200).any { it.contains("zero-limit-probe") } },
            "the message must still be there afterwards"
        )
    }

    test("one request handle can serve two local calls") {
        // `echo` is used instead of `add` on purpose: a later case re-registers `add`
        // with a different body, so only `echo` has a definition that does not depend
        // on suite ordering (this case must also pass under --filter).
        DataHandle("echo").use { request ->
            request.writeString("twice")
            request.position = 0L
            Ctx.app.localCall(request).use { response ->
                assertEquals("echo:twice", response.readString(), "first call")
            }
            request.position = 0L
            Ctx.app.localCall(request).use { response ->
                assertEquals("echo:twice", response.readString(), "second call")
            }
        }
    }

    test("a request handle is not consumed by Framework.call") {
        DataHandle("echo").use { request ->
            request.writeString("kept")
            Framework.call(Target.App(Ctx.APP_NAME), request, 5_000L).use { response ->
                assertEquals("echo:kept", response.readString(), "reply")
            }
            assertTrue(request.isValid, "the caller still owns the request")
            request.position = 0L
            assertEquals("kept", request.readString(), "payload intact")
        }
    }
}

/** Mutable state shared by the integration cases. */
private object Ctx {
    // Unique per run: an IPC queue outlives a killed process, and a leftover queue
    // with the same name makes the library enter its repair loop, which turns a
    // clean run into "api never became visible".
    val RUN_TAG: String = ProcessHandle.current().pid().toString() +
        (System.currentTimeMillis() % 10_000L).toString()
    val ENDPOINT: String = "ipc:lfkotlinit$RUN_TAG"
    const val APP_NAME = "KotlinIT"
    const val SLOW_DELAY_MS = 1_200L

    lateinit var app: AppHandle

    /** How long the mesh took to expose [APP_NAME]/echo after startFramework (ms). */
    var visibleAfterMs: Long = -1L
}

/**
 * Polls [predicate] until it returns true or [timeoutMs] elapses.
 *
 * Every asynchronous assertion in the suite goes through this helper; a fixed
 * `Thread.sleep` would either be too short (flaky on a loaded machine) or waste
 * seconds on every run.
 */
private fun awaitUntil(timeoutMs: Long, pollMs: Long = 50L, predicate: () -> Boolean): Boolean {
    val deadline = System.nanoTime() + timeoutMs * 1_000_000L
    while (System.nanoTime() < deadline) {
        if (predicate()) return true
        try {
            Thread.sleep(pollMs)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return false
        }
    }
    return predicate()
}
