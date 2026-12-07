package lingofuse

import lingofuse.address.Target
import lingofuse.async.AsyncSupport
import lingofuse.async.AsyncTask
import lingofuse.errors.LingoFuseException
import lingofuse.ffi.NativeCall
import lingofuse.ffi.NativeMethods
import lingofuse.ffi.NativeTypes
import java.lang.foreign.Arena
import java.lang.foreign.MemorySegment

/**
 * Process-wide facade over the LingoFuse runtime: preparation, invocation,
 * options, names and shutdown.
 *
 * Everything in here is a thin, typed projection of the C ABI. The interesting
 * part of this file is not the plumbing but the three conventions it enforces,
 * because getting any of them wrong is silent and expensive:
 *
 *  1. **A call always returns a handle.** `LF_Call` never returns NULL: on
 *     timeout or an unreachable target it returns an EMPTY handle. Callers must
 *     test `size == 0` (see [tryCall] for the nullable form). Throwing on an
 *     empty handle would hide the difference between "the mesh said no" and
 *     "the binding is broken".
 *
 *  2. **Strings are UTF-8 and NUL-terminated.** Every name, address and option
 *     value is encoded by hand ([NativeTypes.cString]) rather than by the
 *     platform default charset, which on a Chinese Windows install would be
 *     GBK and would corrupt every non-ASCII app name.
 *
 *  3. **UIDs are copied in and zeroed out.** The argument-role UID lives in a
 *     short-lived native buffer; it is wiped after the call so that UID octets
 *     do not linger in freed heap blocks.
 *
 * ## Callback execution context
 *
 * Registered handlers run on library worker threads (or on the caller thread
 * for a local-first hit). They must not block, and they must not call back into
 * [call] / [notify] / [shutdown]: the library documents that as a deadlock.
 */
object Framework {

    /** Default timeout for synchronous calls, in milliseconds. */
    const val DEFAULT_TIMEOUT_MS: Long = 5_000L

    /** Returned by [prepareService] / [prepareClient] on a duplicate address. */
    const val PREPARE_FAILED: Int = -1

    // ------------------------------------------------------------------
    // Callback error reporting
    // ------------------------------------------------------------------

    @Volatile
    private var callbackErrorHandler: ((String, Throwable) -> Unit)? = null

    @Volatile
    private var stderrFallbackEnabled: Boolean = true

    /**
     * Installs a handler for exceptions thrown inside user callbacks.
     *
     * Such an exception cannot be propagated: it would unwind through native
     * frames that have no idea what a Kotlin exception is, taking the process
     * down. The binding therefore catches it and reports it here.
     */
    fun setCallbackErrorHandler(handler: ((String, Throwable) -> Unit)?) {
        callbackErrorHandler = handler
    }

    /**
     * Enables or disables the default stderr sink for swallowed callback
     * exceptions. On by default so that a bug in a handler is never silent;
     * turn it off when a custom handler already logs everything.
     */
    fun setCallbackErrorStderrFallback(enabled: Boolean) {
        stderrFallbackEnabled = enabled
    }

    /**
     * Reports an exception that was thrown inside a registered callback.
     *
     * Called by the upcall bridges; application code never needs to call it.
     */
    fun reportCallbackError(source: String, error: Throwable) {
        val handler = callbackErrorHandler
        if (handler != null) {
            try {
                handler(source, error)
            } catch (_: Throwable) {
                // A broken error handler must not mask the original error.
            }
        }
        if (stderrFallbackEnabled) {
            try {
                System.err.println("[LingoFuse] Callback error in $source: $error")
                error.printStackTrace(System.err)
            } catch (_: Throwable) {
                // stderr unavailable; nothing sensible left to do.
            }
        }
    }

    // ------------------------------------------------------------------
    // Network preparation
    // ------------------------------------------------------------------

    /** Clears the pending service/client preparation queue. */
    fun resetPrepare() {
        NativeCall.callVoid(NativeMethods.LF_ResetPrepare)
    }

    /**
     * Prepares a C4 service that listens on [listeningAddr] and advertises
     * [physicsAddr]. Both are usually the same value (`ipc:name` or `host:port`).
     *
     * @return a positive tag id, or [PREPARE_FAILED] on a duplicate / invalid
     *         address.
     */
    fun prepareService(listeningAddr: String, physicsAddr: String): Int =
        withCString(listeningAddr) { listenSeg ->
            withCString(physicsAddr) { physicsSeg ->
                NativeCall.callInt(NativeMethods.LF_PrepareService, listenSeg, physicsSeg)
            }
        }

    /**
     * Prepares a client connecting to [physicsAddr], optionally attaching [app].
     *
     * The same physical address may be used by only ONE client unless
     * `Overlap_Connection` is set before this call, which is why the demos set
     * it first.
     *
     * @return a positive tag id, or [PREPARE_FAILED] on a duplicate address.
     */
    fun prepareClient(physicsAddr: String, app: AppHandle? = null): Int =
        withCString(physicsAddr) { addrSeg ->
            if (app == null) {
                NativeCall.callInt(NativeMethods.LF_PrepareClient, addrSeg, MemorySegment.NULL)
            } else {
                app.withHandle { handle ->
                    NativeCall.callInt(NativeMethods.LF_PrepareClient, addrSeg, handle)
                }
            }
        }

    /**
     * Starts the framework with everything prepared so far.
     *
     * Returns 1 the FIRST time and 0 on any later call without an intervening
     * [shutdown] - that is documented behaviour, not a failure. Use
     * [startFramework] when all you want is a boolean.
     */
    fun prepareDone(): Int = NativeCall.callInt(NativeMethods.LF_PrepareDone)

    /**
     * Starts the framework and reports success as a boolean, accepting both
     * "prepareDone returned 1" and "prepareDone returned 0 because it already
     * ran".
     *
     * `false` therefore means **initialisation failed**, not "already running".
     * The reason is always in the native status queue, so diagnose with
     * `LingoFuseStatus.drainStatus()`. The most common cause is an IPC service
     * whose own echo self-test lost a race against the client attach, which shows
     * up as `Server appears deadlocked (timeout), entering repair mode` followed by
     * an endless repair loop; enabling `Overlap_Connection` and
     * `Wait_Connection_ReadyOk` before preparing the tunnel is what prevents it.
     */
    fun startFramework(): Boolean {
        val code = prepareDone()
        if (code == 1) return true
        return LingoFuseStatus.checkMainThread()
    }

    /**
     * Signals the simulated main thread to exit.
     *
     * This also flushes the data-handle pool: every outstanding handle,
     * including permanent ones, is released. Do not touch any handle afterwards.
     */
    fun exitMainThread() {
        NativeCall.callVoid(NativeMethods.LF_ExitMainThread)
    }

    // ------------------------------------------------------------------
    // Runtime options
    // ------------------------------------------------------------------

    /** Sets a runtime option. Unknown keys are silently ignored by the library. */
    fun setOption(option: String, value: String) {
        withCString(option) { optSeg ->
            withCString(value) { valSeg ->
                NativeCall.callVoid(NativeMethods.LF_SetOption, optSeg, valSeg)
            }
        }
    }

    /**
     * Reads a runtime option; returns `""` for an unknown key.
     *
     * The native buffer behind the returned pointer is released after about five
     * seconds, so the string is copied out immediately.
     */
    fun getOption(option: String): String =
        withCString(option) { optSeg ->
            NativeTypes.readCString(NativeCall.callSeg(NativeMethods.LF_GetOption, optSeg))
        }

    // ------------------------------------------------------------------
    // Application names
    // ------------------------------------------------------------------

    /**
     * Generates a globally unique application name.
     *
     * Must be called after [prepareDone] returned 1: before that the name has no
     * tunnel information and is not guaranteed unique.
     */
    fun generateAppName(): String =
        NativeTypes.readCString(NativeCall.callSeg(NativeMethods.LF_Generate_AppName))

    /** Returns the name of [app]. Copy is taken immediately (5 s validity window). */
    fun appName(app: AppHandle): String =
        app.withHandle { handle ->
            NativeTypes.readCString(NativeCall.callSeg(NativeMethods.LF_Get_AppName, handle))
        }

    // ------------------------------------------------------------------
    // Synchronous invocation
    // ------------------------------------------------------------------

    /**
     * Calls [target] and waits for the response.
     *
     * NEVER returns null. An empty handle (size 0) means the request timed out
     * or the target was unreachable; use [tryCall] to get `null` instead.
     */
    fun call(target: Target, param: DataHandle, timeoutMs: Long = DEFAULT_TIMEOUT_MS): DataHandle {
        val raw = when (target) {
            is Target.App -> withCString(target.name) { nameSeg ->
                param.withHandle { handle ->
                    NativeCall.callSeg(NativeMethods.LF_Call, nameSeg, handle, timeoutMs)
                }
            }

            is Target.Uid -> withUid(target.bytes) { uidSeg ->
                param.withHandle { handle ->
                    NativeCall.callSeg(NativeMethods.LF_UID_Call, uidSeg, handle, timeoutMs)
                }
            }

            is Target.P2p -> withCString(target.name) { groupSeg ->
                param.withHandle { handle ->
                    NativeCall.callSeg(NativeMethods.LF_P2PNAME_Call, groupSeg, handle, timeoutMs)
                }
            }
        }
        if (NativeTypes.isNull(raw)) {
            throw LingoFuseException("Call to ${target.display} returned a null handle")
        }
        return DataHandle.fromRaw(raw, owned = true)
    }

    /**
     * Calls [target] and returns null when the response is empty.
     *
     * The empty handle is released here, so a caller that only cares about
     * success never has to remember the `size == 0` dance.
     */
    fun tryCall(target: Target, param: DataHandle, timeoutMs: Long = DEFAULT_TIMEOUT_MS): DataHandle? {
        val response = call(target, param, timeoutMs)
        if (response.size == 0L) {
            response.close()
            return null
        }
        return response
    }

    /** Sends a one-way notification. Delivery order is not guaranteed. */
    fun notify(target: Target, param: DataHandle) {
        when (target) {
            is Target.App -> withCString(target.name) { nameSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_Notify, nameSeg, handle)
                }
            }

            is Target.Uid -> withUid(target.bytes) { uidSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_UID_Notify, uidSeg, handle)
                }
            }

            is Target.P2p -> withCString(target.name) { groupSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_P2PNAME_Notify, groupSeg, handle)
                }
            }
        }
    }

    /**
     * Sends a one-way notification with FIFO ordering per (target, api) pair.
     *
     * Ordering is a server-side guarantee: the dispatcher keeps one queue per
     * key, so concurrency across keys is preserved while order within a key is
     * strict.
     */
    fun sequencedNotify(target: Target, param: DataHandle) {
        when (target) {
            is Target.App -> withCString(target.name) { nameSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_Sequenced_Notify, nameSeg, handle)
                }
            }

            is Target.Uid -> withUid(target.bytes) { uidSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_UID_Sequenced_Notify, uidSeg, handle)
                }
            }

            is Target.P2p -> withCString(target.name) { groupSeg ->
                param.withHandle { handle ->
                    NativeCall.callVoid(NativeMethods.LF_P2PNAME_Sequenced_Notify, groupSeg, handle)
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Asynchronous invocation
    // ------------------------------------------------------------------

    /**
     * Queues an asynchronous call and returns its task, or null when the
     * framework refused to queue it.
     *
     * ## Local-first means "possibly synchronous"
     *
     * When the target is hosted by THIS process, the framework serves the request
     * inline: the handler may run and the result callback may fire BEFORE this
     * method returns. The returned task is then already complete and `await`
     * returns immediately. Do not assume that a non-null task implies pending
     * work - check [AsyncTask.isDone] when that distinction matters.
     *
     * A consequence worth knowing when writing tests: a local-first async call can
     * never be observed timing out. Genuine timeout behaviour needs a remote peer.
     *
     * ## No timeout argument
     *
     * `LF_Async_Call` has no timeout parameter: the wait belongs to the caller and
     * is expressed through [AsyncTask.await]. A caller that gives up does not
     * cancel the request - the peer may still execute it - which is why the task
     * keeps its trampoline mapped for a grace period after a timeout.
     */
    fun asyncCall(target: Target, param: DataHandle): AsyncTask? =
        asyncInvoke(target, param, sequenced = false)

    /** Sequenced variant of [asyncCall]: FIFO per (target, api). */
    fun asyncSequencedCall(target: Target, param: DataHandle): AsyncTask? =
        asyncInvoke(target, param, sequenced = true)

    private fun asyncInvoke(target: Target, param: DataHandle, sequenced: Boolean): AsyncTask? {
        val label = (if (sequenced) "asyncSequencedCall[" else "asyncCall[") + target.display + "]"
        val task = AsyncSupport.newTask(label)
        val stub = AsyncSupport.installStub(task)
        val ret = when (target) {
            is Target.App -> withCString(target.name) { nameSeg ->
                param.withHandle { handle ->
                    if (sequenced) {
                        NativeCall.callInt(
                            NativeMethods.LF_Async_Sequenced_Call, nameSeg, handle, MemorySegment.NULL, stub
                        )
                    } else {
                        NativeCall.callInt(NativeMethods.LF_Async_Call, nameSeg, handle, MemorySegment.NULL, stub)
                    }
                }
            }

            is Target.Uid -> withUid(target.bytes) { uidSeg ->
                param.withHandle { handle ->
                    if (sequenced) {
                        NativeCall.callInt(
                            NativeMethods.LF_UID_Async_Sequenced_Call, uidSeg, handle, MemorySegment.NULL, stub
                        )
                    } else {
                        NativeCall.callInt(
                            NativeMethods.LF_UID_Async_Call, uidSeg, handle, MemorySegment.NULL, stub
                        )
                    }
                }
            }

            is Target.P2p -> withCString(target.name) { groupSeg ->
                param.withHandle { handle ->
                    if (sequenced) {
                        NativeCall.callInt(
                            NativeMethods.LF_P2PNAME_Async_Sequenced_Call, groupSeg, handle, MemorySegment.NULL, stub
                        )
                    } else {
                        NativeCall.callInt(
                            NativeMethods.LF_P2PNAME_Async_Call, groupSeg, handle, MemorySegment.NULL, stub
                        )
                    }
                }
            }
        }
        if (ret != 1) {
            AsyncSupport.markNotQueued(task)
            return null
        }
        return task
    }

    // ------------------------------------------------------------------
    // Shutdown
    // ------------------------------------------------------------------

    /**
     * Gracefully terminates the framework: clears network handlers, stops
     * sequenced threads, frees every remaining data handle (including permanent
     * ones), exits the simulated main thread, clears the app pool and unloads
     * the IPC layer.
     *
     * Idempotent, and the library can be re-initialised afterwards with
     * [resetPrepare] / [prepareService] / [prepareClient] / [prepareDone].
     *
     * Recommended order on exit: [exitMainThread] -> `app.close()` -> [shutdown].
     */
    fun shutdown() {
        NativeCall.callVoid(NativeMethods.LF_Shutdown)
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    /**
     * Runs [block] with a UTF-8 C string allocated in a confined arena that is
     * released as soon as the block returns.
     */
    private inline fun <T> withCString(value: String, block: (MemorySegment) -> T): T =
        Arena.ofConfined().use { arena -> block(NativeTypes.cString(arena, value)) }

    /**
     * Runs [block] with a 32-byte UID argument buffer and wipes the buffer
     * afterwards, whatever the outcome.
     */
    private inline fun <T> withUid(uid: ByteArray, block: (MemorySegment) -> T): T =
        Arena.ofConfined().use { arena ->
            val segment = NativeTypes.allocateUidArgument(arena, uid)
            try {
                block(segment)
            } finally {
                NativeTypes.zeroUid(segment)
            }
        }
}
