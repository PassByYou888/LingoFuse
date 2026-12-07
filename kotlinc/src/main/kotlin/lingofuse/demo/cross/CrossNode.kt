package lingofuse.demo.cross

import lingofuse.AppHandle
import lingofuse.Framework
import lingofuse.Options
import lingofuse.demo.DemoArgs
import lingofuse.demo.DemoRuntime
import kotlin.system.exitProcess

/**
 * Worker of the cross-language demo: exposes `add` and `inv_seri` under app `demo`.
 *
 * The two APIs are deliberately boring and strongly typed rather than JSON-based:
 * they exercise the exact byte layout every binding must agree on, which is what
 * makes the interop test meaningful. A JSON echo would pass even if two bindings
 * disagreed about integer width or byte order.
 *
 * Usage:
 * ```
 * cross-node
 * cross-node --endpoint=ipc:cross --app=demo --idle-seconds=60
 * ```
 */
object CrossNode {

    private const val DEFAULT_ENDPOINT = "ipc:cross"
    private const val DEFAULT_APP_NAME = "demo"

    /** Delay used by the `slow` test API. */
    private const val SLOW_DELAY_MS = 1_200L

    @JvmStatic
    fun main(args: Array<String>) {
        val cli = DemoArgs(args)
        val endpoint = cli.string("endpoint", DEFAULT_ENDPOINT)
        val appName = cli.string("app", DEFAULT_APP_NAME)
        val idleSeconds = cli.long("idle-seconds", 0L)

        println("=== Cross Node (Worker) ===")

        Options.setQuiet(true)
        // Several nodes may share one coordinator, so overlapping connections must
        // be allowed before the tunnel is prepared.
        Options.setOverlapConnection(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setWaitConnectionTimeout(10_000L)

        val app = AppHandle(appName, "Kotlin cross-demo node")

        app.registerCallOrThrow("add", "add(a,b) -> a+b") { input, output ->
            val a = input.readInt32()
            val b = input.readInt32()
            output.writeInt32(a + b)
        }

        app.registerCallOrThrow("inv_seri", "inv_seri() -> reversed typed sequence") { input, output ->
            val b = input.readUInt8()
            val w = input.readUInt16()
            val c = input.readUInt32()
            val u = input.readUInt64()
            val s = input.readString()
            val f = input.readSingle()

            println("[Node] inv_seri received: [$b, $w, $c, ${java.lang.Long.toUnsignedString(u)}, \"$s\", $f]")

            // Reply in reverse field order, exactly like CrossNode.cpp.
            output.writeSingle(f)
            output.writeString(s)
            output.writeUInt64(u)
            output.writeUInt32(c)
            output.writeUInt16(w)
            output.writeUInt8(b)

            println("[Node] inv_seri replied:  [$f, \"$s\", ${java.lang.Long.toUnsignedString(u)}, $c, $w, $b]")
        }

        // Kotlin-only extra API, used by the asynchronous-timeout test.
        //
        // It lives HERE, in a separate process, because a local-first async call is
        // executed inline and therefore never times out. Blocking a dispatch thread
        // for over a second would be unacceptable in production code; as a test
        // fixture it is the most reliable way to observe a late reply.
        app.registerCallOrThrow("slow", "replies after a fixed delay") { input, output ->
            Thread.sleep(SLOW_DELAY_MS)
            output.writeString("slow:" + input.readString())
        }

        Framework.resetPrepare()
        val tag = Framework.prepareClient(endpoint, app)
        println("[Node] Prepared client endpoint $endpoint (tag=$tag).")
        if (tag < 0) {
            println("[Node] FATAL: PrepareClient rejected $endpoint (already prepared?)")
            app.close()
            exitProcess(1)
        }

        if (!Framework.startFramework()) {
            println("[Node] FATAL: PrepareDone failed and the main thread is not running")
            app.close()
            exitProcess(1)
        }

        println("[Node] Registered APIs 'add' and 'inv_seri' under application '$appName'.")
        println("[Node] Online. Press Ctrl+C to exit...")

        val timedOut = DemoRuntime.awaitEnterOrTimeout(idleSeconds)
        if (timedOut) println("[Node] idle timeout reached.")

        println("\n[Node] Shutting down...")
        Framework.exitMainThread()
        app.close()
        Framework.shutdown()
        println("[Node] Bye.")
    }
}
