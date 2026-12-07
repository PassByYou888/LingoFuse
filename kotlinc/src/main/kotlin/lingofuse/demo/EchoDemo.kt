package lingofuse.demo

import lingofuse.AppHandle
import lingofuse.DataHandle
import lingofuse.Framework
import lingofuse.LingoFuseStatus
import lingofuse.NetworkEvents
import lingofuse.Options
import lingofuse.P2PRegistry
import lingofuse.address.Target
import lingofuse.ffi.NativeTypes

/**
 * Single-process demonstration of the whole binding.
 *
 * The demo hosts one App with four APIs and drives them through every addressing
 * mode that works without a second process:
 *
 *   - `echo`    - string in, string out (Call)
 *   - `add`     - two int32 in, int32 out (Call; same contract as the cross demo)
 *   - `whoami`  - returns the 32-byte sender UID carried as side data
 *   - `progress`- one-way status message (Notify)
 *
 * plus a P2P endpoint `p2p_echo` registered in the process-wide namespace.
 *
 * ## Why `ipc:` and not a TCP port
 *
 * An `ipc:<name>` endpoint is a named pipe on Windows and a Unix domain socket
 * elsewhere. No port is opened, the name is per-user so the demo cannot collide
 * with another process, and the whole exchange stays on the machine - exactly
 * what a smoke test wants. The cross-process demo uses the same scheme; only the
 * TCP variants need a port.
 *
 * ## What "UID" means here
 *
 * The 32-byte UID identifies the CLIENT TUNNEL that carried a request. It is
 * side data attached to the payload by the transport, so it can only be read
 * from the INPUT handle inside a handler. The `whoami` API below does exactly
 * that and echoes the bytes back, which gives the caller a UID it can then
 * address directly - the simplest possible proof that side data survives the
 * round trip.
 */
object EchoDemo {

    /**
     * Default endpoint. A human runs the demo with no arguments and this name is
     * stable, which makes it easy to attach a second process to it. Automated runs
     * pass `--endpoint=` instead: an IPC queue survives a killed process, so a
     * fixed name reused a few dozen times eventually collides with a leftover queue.
     */
    private const val DEFAULT_ENDPOINT = "ipc:lingofuse_kotlin_demo"
    private const val APP_NAME = "KotlinDemo"
    private const val P2P_GROUP = "kotlin_demo_group"

    @JvmStatic
    fun main(args: Array<String>) {
        val endpoint = DemoArgs(args).string("endpoint", DEFAULT_ENDPOINT)

        // Must be set before the client tunnel is prepared: the library refuses
        // to change these once the tunnel exists.
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)
        Options.setP2pName(P2P_GROUP)

        NetworkEvents.set(
            onConnect = { addr -> println("[event] connected: $addr") },
            onDisconnect = { addr -> println("[event] disconnected: $addr") }
        )

        Framework.resetPrepare()
        val app = AppHandle(APP_NAME, "Kotlin binding demo")

        app.registerCallOrThrow("echo", "echo a string back") { input, output ->
            output.writeString("echo:" + input.readString())
        }

        app.registerCallOrThrow("add", "add two int32") { input, output ->
            val a = input.readInt32()
            val b = input.readInt32()
            output.writeInt32(a + b)
        }

        app.registerCallOrThrow("whoami", "return the sender UID as 32 raw bytes") { input, output ->
            // Side data: only the input handle carries it.
            output.writeBytes(input.p2pUid())
        }

        app.registerNotifyOrThrow("progress", "one-way progress message") { input ->
            println("[notify] " + input.readString())
        }

        P2PRegistry.registerCall("p2p_echo", "process-wide echo endpoint") { input, output ->
            output.writeString("p2p:" + input.readString())
        }

        val serviceTag = Framework.prepareService(endpoint, endpoint)
        val clientTag = Framework.prepareClient(endpoint, app)
        println("[setup] service tag=$serviceTag client tag=$clientTag")
        if (serviceTag < 0 || clientTag < 0) {
            println("[setup] FAILED to prepare the endpoint (duplicate address?)")
            app.close()
            P2PRegistry.clear()
            return
        }

        if (!Framework.startFramework()) {
            println("[setup] FAILED to start the framework")
            app.close()
            P2PRegistry.clear()
            return
        }
        println("[setup] framework running, main thread=" + LingoFuseStatus.checkMainThread())

        try {
            localAdd(app, 20, 22)

            if (!LingoFuseStatus.waitForApi(APP_NAME, "echo", 15_000L)) {
                println("[call] timeout: app '$APP_NAME' never became visible")
                return
            }

            // --- remote dispatch by app name -----------------------------------------
            DataHandle("echo").use { request ->
                request.writeString("hello from Kotlin")
                Framework.call(Target.App(APP_NAME), request, 5_000L).use { response ->
                    println("[call] app  -> " + response.readString())
                }
            }

            // --- dispatch by UID -----------------------------------------------------
            val selfUid = fetchSelfUid()
            if (selfUid != null && !Target.isNullUid(selfUid)) {
                println("[uid]  self = " + NativeTypes.hex(selfUid))
                DataHandle("echo").use { request ->
                    request.writeString("via uid")
                    Framework.call(Target.Uid(selfUid), request, 5_000L).use { response ->
                        println("[call] uid  -> " + response.readString())
                    }
                }
            } else {
                println("[uid]  self UID unavailable; uid addressing skipped")
            }

            // --- asynchronous call ---------------------------------------------------
            DataHandle("echo").use { request ->
                request.writeString("async hello")
                val task = Framework.asyncCall(Target.App(APP_NAME), request)
                if (task == null) {
                    println("[async] refused to queue")
                } else {
                    val outcome = task.await(5_000L)
                    println(
                        "[async] outcome=" + outcome::class.simpleName +
                            " text='" + String(outcome.bytesOrEmpty(), Charsets.UTF_8) + "'"
                    )
                }
            }

            // --- one-way notification ------------------------------------------------
            DataHandle("progress").use { note ->
                note.writeString("half way there")
                Framework.notify(Target.App(APP_NAME), note)
            }
            Thread.sleep(300L)

            // --- P2P group dispatch --------------------------------------------------
            // P2P endpoints belong to the process, not to an AppHandle, and are
            // reached by group name. The request is NOT local-first: it always goes
            // to the server, which forwards it to a group member.
            if (LingoFuseStatus.waitForP2pApi(P2P_GROUP, "p2p_echo", 15_000L)) {
                DataHandle("p2p_echo").use { request ->
                    request.writeString("group message")
                    Framework.call(Target.P2p(P2P_GROUP), request, 5_000L).use { response ->
                        val text = if (response.size > 0L) response.readString() else "<empty>"
                        println("[call] p2p  -> " + text)
                    }
                }
            } else {
                println("[p2p]  group '$P2P_GROUP' not visible; p2p addressing skipped")
            }

            // --- diagnostics ---------------------------------------------------------
            val statuses = LingoFuseStatus.drainStatus(8)
            println("[status] " + statuses.size + " message(s):")
            for (line in statuses) println("    " + line)

            println("[demo] all steps done")
        } finally {
            // Order matters: stop the simulated main thread, detach the app, clear
            // the P2P namespace, then tear the framework down. Every handle above
            // is already closed.
            Framework.exitMainThread()
            app.close()
            P2PRegistry.clear()
            NetworkEvents.clear()
            Framework.shutdown()
        }
    }

    /**
     * Asks the `whoami` API for this process's own tunnel UID.
     *
     * Returns null when the handler produced no payload, which is the normal
     * outcome while the tunnel has not finished registering.
     */
    private fun fetchSelfUid(): ByteArray? {
        DataHandle("whoami").use { request ->
            Framework.call(Target.App(APP_NAME), request, 5_000L).use { response ->
                if (response.size < NativeTypes.UID_BYTES) return null
                return response.readUid()
            }
        }
    }

    /**
     * Calls the `add` API through `LF_LocalCall`, i.e. without any routing.
     *
     * This is the cheapest way to prove that registration worked: if it fails,
     * the handler itself is broken, not the network.
     */
    private fun localAdd(app: AppHandle, a: Int, b: Int) {
        DataHandle("add").use { request ->
            request.writeInt32(a)
            request.writeInt32(b)
            app.localCall(request).use { response ->
                if (response.size == 0L) {
                    println("[local] add -> EMPTY (api missing?)")
                } else {
                    println("[local] add($a,$b) -> " + response.readInt32())
                }
            }
        }
    }
}
