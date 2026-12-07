package lingofuse.demo.cross

import lingofuse.Framework
import lingofuse.Options
import lingofuse.demo.DemoArgs
import lingofuse.demo.DemoRuntime
import kotlin.system.exitProcess

/**
 * Coordinator of the cross-language demo: hosts the server, exposes no app.
 *
 * This process plus [CrossNode] and [CrossCall] form the three-process harness
 * that every LingoFuse binding implements. The wire contract is fixed, so a
 * Kotlin node can be driven by a C++ caller and a Kotlin caller can drive a C++
 * node - which is exactly how the interoperability phase of the test script
 * proves the binding.
 *
 * Wire contract (identical in every language demo):
 *
 * ```
 * endpoint : ipc:cross
 * app      : demo
 * add      : [int32 a][int32 b]        -> [int32 a+b]
 * inv_seri : [uint8][uint16][uint32][uint64][str][float32]
 *            -> [float32][str][uint64][uint32][uint16][uint8]
 * ```
 *
 * Usage:
 * ```
 * cross-service
 * cross-service --endpoint=ipc:cross --idle-seconds=60
 * ```
 */
object CrossService {

    private const val DEFAULT_ENDPOINT = "ipc:cross"

    @JvmStatic
    fun main(args: Array<String>) {
        val cli = DemoArgs(args)
        val endpoint = cli.string("endpoint", DEFAULT_ENDPOINT)
        val idleSeconds = cli.long("idle-seconds", 0L)

        println("=== Cross Service (Coordinator) ===")

        // These four options must match the other language demos byte for byte,
        // otherwise the coordinator behaves differently depending on who started it.
        Options.setQuiet(true)
        Options.setWaitConnectionReadyOk(true)
        Options.setOverlapConnection(true)
        Options.setWaitConnectionTimeout(10_000L)

        Framework.resetPrepare()
        val tag = Framework.prepareService(endpoint, endpoint)
        println("[Service] Prepared service endpoint $endpoint (tag=$tag).")
        if (tag < 0) {
            println("[Service] FATAL: PrepareService rejected $endpoint (already in use?)")
            exitProcess(1)
        }

        if (!Framework.startFramework()) {
            println("[Service] FATAL: PrepareDone failed and the main thread is not running")
            exitProcess(1)
        }

        println("[Service] IPC service '$endpoint' is running. Press Ctrl+C to exit...")

        val timedOut = DemoRuntime.awaitEnterOrTimeout(idleSeconds)
        if (timedOut) println("[Service] idle timeout reached.")

        println("\n[Service] Shutting down...")
        Framework.exitMainThread()
        Framework.shutdown()
        println("[Service] Bye.")
    }
}
