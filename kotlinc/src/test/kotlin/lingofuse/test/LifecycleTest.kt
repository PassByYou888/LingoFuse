package lingofuse.test

import lingofuse.AppHandle
import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.Options

/**
 * Lifecycle suite: start / shutdown / restart the framework in one process.
 *
 * This suite must run in its OWN JVM. `LF_PrepareDone` is a once-per-process
 * call, and `LF_Shutdown` frees every handle the process owns, so sharing a
 * process with the integration suite would turn a legitimate restart test into
 * cross-test interference.
 *
 * What it proves:
 *
 *  1. `prepareDone` returns 1 exactly once and 0 afterwards while the main thread
 *     keeps running - the documented "already started" signal, not an error.
 *  2. A full `exitMainThread` + `shutdown` really resets the framework, so a
 *     second `prepareService` / `prepareClient` / `prepareDone` on a fresh
 *     endpoint works and serves traffic again.
 *
 * A binding that leaks state across a restart shows up here, and nowhere else.
 */
fun lifecycleSuite(): Suite = Suite("lifecycle").apply {

    // Endpoint names must be unique per run. A fixed name looks harmless, but an
    // IPC queue survives a killed process: the next run then finds a zombie queue,
    // the library enters its "repair" loop, and LF_PrepareDone reports 0 instead of
    // 1 - which reads like a binding bug while it is only name reuse.
    val runTag = ProcessHandle.current().pid().toString() +
        (System.currentTimeMillis() % 10_000L).toString()
    val endpointA = "ipc:lfkotlina$runTag"
    val endpointB = "ipc:lfkotlinb$runTag"

    var app: AppHandle? = null

    beforeAll {
        // Same recommended configuration every other suite and demo uses. Starting
        // a tunnel with the defaults (no overlap, no ready-ok wait) makes the IPC
        // service self-test race against the client attach, and a lost race shows up
        // as `LF_PrepareDone` returning 0 plus an endless
        // "Server appears deadlocked ... repair mode" loop.
        Options.setQuiet(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)
    }

    afterAll {
        try {
            app?.close()
        } catch (_: Throwable) {
        }
        try {
            Framework.exitMainThread()
            Framework.shutdown()
        } catch (_: Throwable) {
        }
    }

    test("prepareDone succeeds once and reports 0 when already running") {
        Options.setQuiet(true)
        Framework.resetPrepare()

        app = AppHandle("LifecycleApp", "lifecycle suite")
        app.registerCallOrThrow("ping", "returns pong") { _, output ->
            output.writeString("pong")
        }

        assertTrue(Framework.prepareService(endpointA, endpointA) > 0, "service")
        assertTrue(Framework.prepareClient(endpointA, app) > 0, "client")

        // A 0 here means "initialisation failed", not "already running" - that is the
        // second call below. When it happens, the IPC status queue holds the reason,
        // so put it into the assertion message instead of leaving a bare number.
        val first = Framework.prepareDone()
        if (first != 1) {
            val diagnostic = LingoFuseStatus.drainStatus(40).joinToString("\n  ")
            assertTrue(false, "first prepareDone returned $first; native status:\n  $diagnostic")
        }
        assertEquals(0, Framework.prepareDone(), "second prepareDone must report 'already running'")
        assertTrue(LingoFuseStatus.checkMainThread(), "main thread must still be running")
    }

    test("local dispatch works on the first instance") {
        DataHandle("ping").use { request ->
            app!!.localCall(request).use { response ->
                assertEquals("pong", response.readString(), "reply")
            }
        }
    }

    test("framework can be shut down and restarted on a new endpoint") {
        Framework.exitMainThread()
        app!!.close()
        Framework.shutdown()

        assertFalse(LingoFuseStatus.checkMainThread(), "main thread must be stopped after shutdown")

        // A brand-new instance: new app, new endpoint, new prepare cycle.
        val restarted = AppHandle("LifecycleApp2", "second instance")
        try {
            restarted.registerCallOrThrow("ping", "returns pong2") { _, output ->
                output.writeString("pong2")
            }

            Framework.resetPrepare()
            assertTrue(
                Framework.prepareService(endpointB, endpointB) > 0,
                "second service"
            )
            assertTrue(Framework.prepareClient(endpointB, restarted) > 0, "second client")
            assertTrue(Framework.startFramework(), "second start")

            DataHandle("ping").use { request ->
                restarted.localCall(request).use { response ->
                    assertEquals("pong2", response.readString(), "reply after restart")
                }
            }
        } finally {
            Framework.exitMainThread()
            restarted.close()
            Framework.shutdown()
        }
    }
}
