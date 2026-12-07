package lingofuse.async

import lingofuse.errors.LingoFuseException
import lingofuse.errors.LingoFuseTimeoutException
import lingofuse.ffi.ArenaReaper
import lingofuse.ffi.AsyncRegistration
import lingofuse.ffi.Upcalls
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Outcome of an asynchronous LingoFuse call.
 *
 * ## Why the payload is a ByteArray and not a DataHandle
 *
 * The framework owns the result handle of `LF_Async_Call` and releases it the
 * moment the result callback returns. Handing that handle to application code
 * would be a use-after-free no matter how carefully it were documented. The
 * binding therefore snapshots the bytes inside the callback
 * (`CallbackBridges.dispatchAsyncResult`) and delivers an immutable copy.
 *
 * The price is one memory copy per asynchronous reply, which is negligible
 * compared with the network round-trip; the benefit is that an async result can
 * be stored, queued, sent to another thread, or examined minutes later.
 */
sealed class AsyncResult {

    /**
     * The peer answered; [bytes] holds the full response payload.
     *
     * The bytes are the RAW frame exactly as the handler wrote it, including any
     * NUL terminator it appended (the string helpers in [lingofuse.LfIo] and
     * [lingofuse.DataHandle] always append one). Decode with the same framing
     * rule the sender used: for a text reply that means "up to the first NUL".
     */
    class Success(val bytes: ByteArray) : AsyncResult()

    /** The callback fired but the payload could not be read, or the handler threw. */
    class Failure(val error: Throwable?) : AsyncResult()

    /** `LF_Async_Call` refused to queue the request (no route, bad arguments). */
    object NotQueued : AsyncResult()

    /** The caller stopped waiting before the callback fired. */
    object Timeout : AsyncResult()

    /** True only for [Success]. */
    val isSuccess: Boolean get() = this is Success

    /** Payload of a successful result, or an empty array otherwise. */
    fun bytesOrEmpty(): ByteArray = (this as? Success)?.bytes ?: ByteArray(0)
}

/**
 * A single in-flight asynchronous call.
 *
 * ## Lifecycle
 *
 * The task owns one upcall stub, installed in its own arena. The arena is
 * released through [ArenaReaper] with a grace period instead of being closed
 * eagerly, because the native worker thread that is executing the stub has not
 * necessarily returned yet when the Kotlin side observes the result.
 *
 * If the caller times out, the task becomes ABANDONED but the stub stays mapped
 * for a longer grace period, so a straggling callback still lands on valid code
 * and is discarded. This is what makes "retry on timeout" safe: a timed-out
 * request cannot crash the process a second later.
 *
 * ## What this task is NOT
 *
 * It is not a `CompletableFuture`: the LingoFuse async contract has no
 * cancellation, and pretending otherwise would invite callers to cancel work
 * that the peer is still executing. A task either completes, fails, never gets
 * queued, or is abandoned by the waiter.
 */
class AsyncTask internal constructor(
    /** Diagnostic label, e.g. `asyncCall[MyApp]`. */
    val label: String,
    internal val registration: AsyncRegistration
) {

    private val latch = CountDownLatch(1)
    private val lock = Any()

    @Volatile
    private var result: AsyncResult? = null

    @Volatile
    private var abandoned: Boolean = false

    /** True once the task has an outcome, whether or not anyone waited for it. */
    val isDone: Boolean get() = result != null

    /**
     * Returns the outcome without waiting, or null when the task is still
     * pending. Useful for polling loops that must not block.
     */
    fun poll(): AsyncResult? = result

    /**
     * Waits up to [timeoutMs] for the outcome.
     *
     * A zero timeout means "do not wait at all": the current state is returned.
     * On timeout the task is abandoned: the stub keeps its grace period, and a
     * late result is dropped rather than delivered to a caller that has moved on.
     */
    fun await(timeoutMs: Long): AsyncResult {
        val current = result
        if (current != null) return current

        val completed = if (timeoutMs <= 0L) {
            latch.await(0L, TimeUnit.MILLISECONDS)
        } else {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        }

        val settled = result
        if (settled != null) return settled

        if (!completed) {
            val alreadyAbandoned = synchronized(lock) {
                val was = abandoned
                abandoned = true
                was
            }
            if (!alreadyAbandoned) {
                // Keep the trampoline mapped long enough for an in-flight
                // callback to land safely and be discarded.
                ArenaReaper.retire(registration.arena, ABANDON_GRACE_MS)
            }
            return AsyncResult.Timeout
        }

        // The latch released between the first read and the timed wait.
        return result ?: AsyncResult.Timeout
    }

    /**
     * Waits for a successful payload and throws otherwise.
     *
     * This is the convenience form for code that treats "no answer" as an
     * error. The plain [await] form is the right choice for retry loops.
     */
    fun awaitOrThrow(timeoutMs: Long): ByteArray =
        when (val outcome = await(timeoutMs)) {
            is AsyncResult.Success -> outcome.bytes
            is AsyncResult.Failure -> throw LingoFuseException(
                "$label failed: ${outcome.error?.message ?: "unknown callback failure"}",
                outcome.error
            )
            AsyncResult.NotQueued -> throw LingoFuseException("$label was not queued by the framework")
            AsyncResult.Timeout -> throw LingoFuseTimeoutException(
                "$label did not complete within $timeoutMs ms",
                timeoutMs
            )
        }

    /**
     * Records the outcome. Called by the upcall stub, and by [AsyncSupport]
     * when the queueing call itself fails.
     */
    internal fun complete(outcome: AsyncResult) {
        synchronized(lock) {
            if (result != null) return
            result = outcome
        }
        latch.countDown()
        // Fired or explicitly not queued: the native side will not invoke this
        // stub again. A short grace period still protects the returning worker
        // thread, which may not have left the trampoline yet.
        ArenaReaper.retire(registration.arena, COMPLETED_GRACE_MS)
    }

    override fun toString(): String = "AsyncTask($label, done=$isDone)"

    companion object {
        /**
         * Grace period after a normal completion, before the trampoline is
         * unmapped. Only needs to cover the return path of the worker thread.
         */
        private const val COMPLETED_GRACE_MS: Long = 5_000L

        /**
         * Grace period after the waiter gave up. Must cover a slow in-flight
         * request: closing too early would unmap code a native thread is about
         * to jump into.
         */
        private const val ABANDON_GRACE_MS: Long = 60_000L
    }
}

/**
 * Helpers shared by the asynchronous entry points of [lingofuse.Framework].
 */
object AsyncSupport {

    /**
     * Builds a task whose text representation is [label].
     *
     * No stub is installed here: the caller installs it immediately before
     * issuing the native request, so that a request which is never queued does
     * not even allocate executable memory.
     */
    fun newTask(label: String): AsyncTask {
        lateinit var task: AsyncTask
        val registration = AsyncRegistration(label) { bytes, error ->
            task.complete(
                if (error != null) AsyncResult.Failure(error) else AsyncResult.Success(bytes ?: ByteArray(0))
            )
        }
        task = AsyncTask(label, registration)
        return task
    }

    /** Installs the result stub for [task] and returns its pointer. */
    fun installStub(task: AsyncTask): java.lang.foreign.MemorySegment =
        Upcalls.installAsyncResult(task.registration)

    /**
     * Marks [task] as never queued and releases its stub.
     *
     * Called when the native side returns anything other than 1 from an
     * `LF_*_Async_*` entry point: the framework will never invoke the stub.
     */
    fun markNotQueued(task: AsyncTask) {
        task.complete(AsyncResult.NotQueued)
    }
}
