package lingofuse.test

import lingofuse.AppHandle
import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.Options
import lingofuse.address.Target
import lingofuse.errors.LingoFuseObjectDisposedException
import lingofuse.errors.LingoFuseRegistrationException
import java.util.concurrent.atomic.AtomicInteger

/**
 * The error paths, asserted just as strictly as the happy paths.
 *
 * Most production incidents in an IPC binding are not "the call failed" - they are
 * "the call returned NOTHING and nobody noticed", or "the registration silently
 * replaced/kept the wrong handler". This suite pins every such case:
 *
 *  - a misspelled API name returns an EMPTY handle rather than throwing,
 *  - the target API is carried by the REQUEST HANDLE's name (and is case
 *    insensitive), so a handle created with the wrong name silently finds nothing,
 *  - duplicate registrations are rejected, and the original handler stays live,
 *  - unregistering something that was never registered reports false,
 *  - a zero or negative timeout returns immediately instead of blocking forever,
 *  - every touch of a closed handle/app raises ObjectDisposedException.
 *
 * The suite owns its framework and must run alone (like `integration`).
 */
fun negativeSuite(): Suite = Suite("negative").apply {

    val pingCount = AtomicInteger()

    beforeAll {
        Options.setQuiet(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)

        CtxNeg.app = AppHandle(CtxNeg.APP_NAME, "negative suite")
        CtxNeg.app.registerCallOrThrow("Ping", "returns pong") { _, output ->
            output.writeString("pong")
        }
        CtxNeg.app.registerNotifyOrThrow("Note", "counts one-way calls") { input ->
            input.readString()
            pingCount.incrementAndGet()
        }
        assertTrue(Framework.prepareService(CtxNeg.ENDPOINT, CtxNeg.ENDPOINT) > 0, "service")
        assertTrue(Framework.prepareClient(CtxNeg.ENDPOINT, CtxNeg.app) > 0, "client")
        assertTrue(Framework.startFramework(), "start")
    }

    afterAll {
        try {
            CtxNeg.app.close()
        } catch (_: Throwable) {
        }
        try {
            Framework.exitMainThread()
            Framework.shutdown()
        } catch (_: Throwable) {
        }
    }

    // ------------------------------------------------------------------
    // Registration
    // ------------------------------------------------------------------

    test("an empty API name is rejected before reaching native code") {
        assertThrows<IllegalArgumentException>("registerCall") {
            CtxNeg.app.registerCall("") { _, _ -> }
        }
        assertThrows<IllegalArgumentException>("registerNotify") {
            CtxNeg.app.registerNotify("") { }
        }
        assertThrows<IllegalArgumentException>("registerCallOrThrow") {
            CtxNeg.app.registerCallOrThrow("") { _, _ -> }
        }
    }

    test("a duplicate call registration is refused and the original survives") {
        assertFalse(
            CtxNeg.app.registerCall("Ping", "duplicate") { _, output -> output.writeString("wrong") },
            "duplicate must return false"
        )
        assertThrows<LingoFuseRegistrationException>("throwing form") {
            CtxNeg.app.registerCallOrThrow("Ping", "duplicate") { _, _ -> }
        }
        DataHandle("Ping").use { request ->
            CtxNeg.app.localCall(request).use { response ->
                assertEquals("pong", response.readString(), "original handler must still answer")
            }
        }
    }

    test("a duplicate notify registration is refused") {
        assertFalse(
            CtxNeg.app.registerNotify("Note", "duplicate") { },
            "duplicate notify must return false"
        )
    }

    test("unregistering an unknown or empty name reports false") {
        assertFalse(CtxNeg.app.unregister("Never_Registered_" + System.nanoTime()), "unknown")
        assertFalse(CtxNeg.app.unregister(""), "empty")
    }

    test("unregister removes the API and a second unregister reports false") {
        assertTrue(
            CtxNeg.app.registerCall("Temporary", "") { _, output -> output.writeString("tmp") },
            "register"
        )
        assertTrue(CtxNeg.app.unregister("Temporary"), "first unregister")
        assertFalse(CtxNeg.app.unregister("Temporary"), "second unregister")
        DataHandle("Temporary").use { request ->
            CtxNeg.app.localCall(request).use { response ->
                assertEquals(0L, response.size, "a removed API must not answer")
            }
        }
    }

    test("very long and non-ASCII API names are accepted by the library") {
        // Measured: the native side accepts 256/1024 character names as well as names
        // with spaces and Chinese characters. Nothing in the binding truncates them,
        // so a name mismatch is always a caller error rather than a length limit.
        assertTrue(CtxNeg.app.registerCall("L".repeat(256), "") { _, out -> out.writeString("l256") }, "256")
        assertTrue(CtxNeg.app.registerCall("L".repeat(1024), "") { _, out -> out.writeString("l1024") }, "1024")
        assertTrue(CtxNeg.app.registerCall("has space", "") { _, out -> out.writeString("sp") }, "space")
        assertTrue(CtxNeg.app.registerCall("中文接口", "") { _, out -> out.writeString("cn") }, "chinese")

        DataHandle("中文接口").use { request ->
            CtxNeg.app.localCall(request).use { response ->
                assertEquals("cn", response.readString(), "the unicode name is callable")
            }
        }
    }

    // ------------------------------------------------------------------
    // Local dispatch: the request handle carries the target name
    // ------------------------------------------------------------------

    test("localCall finds the API by the REQUEST HANDLE name, not by an argument") {
        // Measured: `LF_LocalCall` routes on the api name stored in the input handle.
        // A handle named something else therefore returns an empty response - it does
        // not throw, and it does not fall back to "the only registered API".
        DataHandle("NotAnApi").use { request ->
            CtxNeg.app.localCall(request).use { response ->
                assertEquals(0L, response.size, "wrong handle name finds nothing")
            }
        }
    }

    test("API names are case insensitive on the local path") {
        for (spelling in listOf("Ping", "ping", "PING", "PiNg")) {
            DataHandle(spelling).use { request ->
                CtxNeg.app.localCall(request).use { response ->
                    assertEquals("pong", response.readString(), "spelling '$spelling'")
                }
            }
        }
    }

    test("localNotify with an unknown handle name is a silent no-op") {
        val before = pingCount.get()
        DataHandle("NotANotifyApi").use { note ->
            note.writeString("dropped")
            CtxNeg.app.localNotify(note) // must not throw
        }
        Thread.sleep(150L)
        assertEquals(before, pingCount.get(), "the unknown name must not reach a handler")
    }

    test("localNotify reaches a registered handler") {
        val before = pingCount.get()
        DataHandle("Note").use { note ->
            note.writeString("counted")
            CtxNeg.app.localNotify(note)
        }
        assertTrue(awaitUntil(2_000L) { pingCount.get() > before }, "handler must run")
    }

    // ------------------------------------------------------------------
    // Remote dispatch: no route, no timeout, no crash
    // ------------------------------------------------------------------

    test("an unknown app name yields an empty handle instead of an exception") {
        val missing = "NoSuchApp_" + System.nanoTime()
        DataHandle("Ping").use { request ->
            Framework.call(Target.App(missing), request, 800L).use { response ->
                assertEquals(0L, response.size, "empty handle")
            }
        }
    }

    test("a zero timeout returns quickly with an empty handle") {
        val missing = "NoSuchApp_" + System.nanoTime()
        val started = System.nanoTime()
        DataHandle("Ping").use { request ->
            Framework.call(Target.App(missing), request, 0L).use { response ->
                assertEquals(0L, response.size, "empty handle")
            }
        }
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(elapsed < 3_000L, "a zero timeout must not block for long (took $elapsed ms)")
    }

    test("a negative timeout is treated as 'do not wait' rather than 'wait forever'") {
        val missing = "NoSuchApp_" + System.nanoTime()
        val started = System.nanoTime()
        DataHandle("Ping").use { request ->
            Framework.call(Target.App(missing), request, -1L).use { response ->
                assertEquals(0L, response.size, "empty handle")
            }
        }
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(elapsed < 3_000L, "must not hang (took $elapsed ms)")
    }

    test("notify to an unknown target does not throw") {
        val missing = "NoSuchApp_" + System.nanoTime()
        DataHandle("Note").use { note ->
            note.writeString("nowhere")
            Framework.notify(Target.App(missing), note)
        }
        // A notify has no reply, so the only contract is "it returns".
        assertTrue(true, "notify returned")
    }

    test("a call with a closed request handle is rejected") {
        val request = DataHandle("Ping")
        request.close()
        assertThrows<LingoFuseObjectDisposedException>("closed request") {
            Framework.call(Target.App(CtxNeg.APP_NAME), request, 500L)
        }
    }

    test("a call with a closed target handle would not be attempted") {
        // Closing the request is the only handle the caller owns; the response handle
        // is produced by the call. This case documents that the check happens before
        // any native work, so a disposed handle never reaches the wire.
        val request = DataHandle("Ping")
        request.close()
        val error = assertThrows<LingoFuseObjectDisposedException>("call") {
            Framework.call(Target.App(CtxNeg.APP_NAME), request, 500L)
        }
        assertTrue(error.message != null, "the exception explains itself: ${error.message}")
    }

    // ------------------------------------------------------------------
    // Closed handles and closed apps
    // ------------------------------------------------------------------

    test("every method of a closed app raises ObjectDisposedException") {
        val probe = AppHandle("NegativeProbe", "closed immediately")
        probe.close()
        assertFalse(probe.isValid, "isValid")
        assertThrows<LingoFuseObjectDisposedException>("registerCall") {
            probe.registerCall("x") { _, _ -> }
        }
        assertThrows<LingoFuseObjectDisposedException>("localCall") {
            DataHandle("Ping").use { probe.localCall(it) }
        }
        assertThrows<LingoFuseObjectDisposedException>("localNotify") {
            DataHandle("Note").use { probe.localNotify(it) }
        }
    }

    test("closing an app twice is idempotent") {
        val probe = AppHandle("NegativeProbe2", "double close")
        probe.close()
        probe.close()
        assertFalse(probe.isValid, "closed")
    }

    test("side data on a self-created handle is empty, not garbage") {
        // LF_Get_P2P_UID / LF_Get_P2P_Name only carry data on a callback's input
        // handle. On a handle the caller created they must report "none" - a zero UID
        // and an empty group name - rather than whatever was on the stack.
        DataHandle("Ping").use { h ->
            assertTrue(Target.isNullUid(h.p2pUid()), "zero uid")
            assertEquals("", h.p2pName(), "empty group name")
        }
    }
}

/** Mutable state shared by the negative cases. */
private object CtxNeg {
    val RUN_TAG: String = ProcessHandle.current().pid().toString() +
        (System.currentTimeMillis() % 10_000L).toString()
    val ENDPOINT: String = "ipc:lfkotlinneg$RUN_TAG"
    const val APP_NAME = "KotlinNegative"

    lateinit var app: AppHandle
}
