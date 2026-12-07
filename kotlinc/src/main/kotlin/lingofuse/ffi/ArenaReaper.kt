package lingofuse.ffi

import java.lang.foreign.Arena
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * Deferred release for the FFM arenas that own upcall trampolines.
 *
 * ## The hazard this exists for
 *
 * An upcall stub is executable memory that lives inside an [Arena]. When a
 * registration is removed, the native library drops its pointer to the stub -
 * but a worker thread may already be inside `LF_...` with that pointer loaded,
 * or may load it a microsecond later. Closing the arena eagerly would leave a
 * dangling function pointer and the next invocation would crash the process,
 * not throw.
 *
 * The grace period is generous (30 s by default) on purpose: the failure being
 * avoided is a process-wide crash, while the resource being protected is a few
 * hundred bytes of native memory.
 *
 * ## Cross-language note
 *
 * This is a JVM-side resource manager only. It does not participate in the wire
 * protocol, does not change the bytes of any request, and has no counterpart in
 * the Pascal / C++ / Python bindings - those languages manage callback objects
 * by their own rules.
 */
object ArenaReaper {

    /** Default grace period, in milliseconds. */
    const val DEFAULT_GRACE_MS: Long = 30_000L

    private val scheduler: ScheduledExecutorService =
        Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "LingoFuse-ArenaReaper").apply { isDaemon = true }
        }

    /**
     * Schedules [arena] to be closed after [graceMs] milliseconds.
     *
     * A null arena is ignored, so callers can pass `reg.arena` without a null
     * check. A closed arena is ignored by the close call itself.
     */
    fun retire(arena: Arena?, graceMs: Long = DEFAULT_GRACE_MS) {
        if (arena == null) return
        try {
            scheduler.schedule(
                {
                    try {
                        arena.close()
                    } catch (_: Throwable) {
                        // Already closed, or the JVM is shutting down.
                    }
                },
                graceMs.coerceAtLeast(0L),
                TimeUnit.MILLISECONDS
            )
        } catch (_: Throwable) {
            // Scheduler rejected the task (shutdown in progress). The OS
            // reclaims the memory when the process exits.
        }
    }

    /**
     * Releases [arena] on the calling thread when it is already safe to do so
     * (the native side will never call the stub again).
     */
    fun retireNow(arena: Arena?) {
        retire(arena, 0L)
    }
}
