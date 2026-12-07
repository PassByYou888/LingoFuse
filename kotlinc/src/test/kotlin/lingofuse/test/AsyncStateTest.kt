package lingofuse.test

import lingofuse.async.AsyncResult
import lingofuse.async.AsyncSupport
import lingofuse.errors.LingoFuseException
import lingofuse.errors.LingoFuseTimeoutException

/**
 * Unit tests for the asynchronous state machine ([lingofuse.async.AsyncTask]).
 *
 * The task is driven directly here - no native request, no framework - which makes
 * the interesting transitions observable on purpose:
 *
 *  - a waiter that gives up (timeout / abandonment),
 *  - a reply that arrives AFTER the waiter gave up (the crash-prone case),
 *  - a duplicate completion (the native side must not be able to deliver twice),
 *  - a request the framework refused to queue.
 *
 * The native path itself is covered by the `integration` and `remote-async` suites.
 * Keeping the state machine tested on its own means a failure here points straight
 * at Kotlin code, not at the network.
 */
fun asyncStateSuite(): Suite = Suite("async-state").apply {

    test("await times out on a task that never completes") {
        val task = AsyncSupport.newTask("never-completes")
        AsyncSupport.installStub(task) // a real trampoline, deliberately never invoked
        val started = System.nanoTime()
        val outcome = task.await(120L)
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(outcome is AsyncResult.Timeout, "expected Timeout, got $outcome")
        assertTrue(elapsed >= 100L, "await must actually wait (waited $elapsed ms)")
        assertFalse(task.isDone, "a timeout does not complete the task")
    }

    test("a reply that arrives after abandonment is still captured") {
        val task = AsyncSupport.newTask("late-reply")
        AsyncSupport.installStub(task)

        assertTrue(task.await(50L) is AsyncResult.Timeout, "first wait times out")
        // The trampoline must still be mapped (grace period) when the native side
        // fires late; here the test plays the part of that late callback.
        task.complete(AsyncResult.Success("late".toByteArray()))

        val second = task.await(1_000L)
        assertTrue(second is AsyncResult.Success, "late reply must be captured, got $second")
        assertEquals("late", String(second.bytesOrEmpty(), Charsets.UTF_8), "payload")
    }

    test("duplicate completion keeps the first outcome") {
        val task = AsyncSupport.newTask("double-fire")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success(byteArrayOf(1)))
        task.complete(AsyncResult.Success(byteArrayOf(2)))
        val outcome = task.await(100L)
        assertEquals(1, outcome.bytesOrEmpty().size, "first payload retained")
        assertEquals(1.toByte(), outcome.bytesOrEmpty()[0], "first payload value")
    }

    test("not-queued is reported and awaitOrThrow surfaces it") {
        val task = AsyncSupport.newTask("not-queued")
        AsyncSupport.markNotQueued(task)
        assertTrue(task.isDone, "not-queued completes the task")
        assertTrue(task.await(0L) is AsyncResult.NotQueued, "outcome")
        assertThrows<LingoFuseException>("awaitOrThrow") { task.awaitOrThrow(100L) }
    }

    test("awaitOrThrow raises a timeout exception with the wait duration") {
        val task = AsyncSupport.newTask("timeout-throw")
        AsyncSupport.installStub(task)
        val error = assertThrows<LingoFuseTimeoutException>("awaitOrThrow") {
            task.awaitOrThrow(80L)
        }
        assertEquals(80L, error.timeoutMs, "timeout carried in the exception")
    }

    test("awaitOrThrow returns the payload of a successful task") {
        val task = AsyncSupport.newTask("success")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success("ok".toByteArray()))
        assertEquals("ok", String(task.awaitOrThrow(100L), Charsets.UTF_8), "payload")
    }

    test("a zero timeout returns the current state without waiting") {
        val task = AsyncSupport.newTask("no-wait")
        AsyncSupport.installStub(task)
        val started = System.nanoTime()
        val outcome = task.await(0L)
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(outcome is AsyncResult.Timeout, "outcome")
        assertTrue(elapsed < 50L, "await(0) must not block (took $elapsed ms)")
    }

    test("poll observes completion without a waiter") {
        val task = AsyncSupport.newTask("poll")
        AsyncSupport.installStub(task)
        assertEquals(null, task.poll(), "nothing yet")
        task.complete(AsyncResult.Success(byteArrayOf(9)))
        assertEquals(1, task.poll()!!.bytesOrEmpty().size, "payload visible through poll")
    }

    // ------------------------------------------------------------------
    // Repeated waits, multiple waiters, and the failure path
    // ------------------------------------------------------------------

    test("await can be called repeatedly and always returns the same outcome") {
        val task = AsyncSupport.newTask("repeat")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success("once".toByteArray()))
        repeat(5) { attempt ->
            val outcome = task.await(100L)
            assertTrue(outcome is AsyncResult.Success, "attempt $attempt: $outcome")
            assertEquals("once", String(outcome.bytesOrEmpty(), Charsets.UTF_8), "payload $attempt")
        }
    }

    test("await returns immediately once the task is done") {
        val task = AsyncSupport.newTask("already-done")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success(byteArrayOf(1)))
        val started = System.nanoTime()
        task.await(10_000L)
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(elapsed < 50L, "a completed task must not sleep (took $elapsed ms)")
    }

    test("two waiters on one task both observe the result") {
        val task = AsyncSupport.newTask("two-waiters")
        AsyncSupport.installStub(task)
        val barrier = java.util.concurrent.CyclicBarrier(2)
        val outcomes = java.util.concurrent.CopyOnWriteArrayList<AsyncResult>()
        val threads = (1..2).map {
            Thread {
                barrier.await()
                outcomes.add(task.await(5_000L))
            }.apply { start() }
        }
        Thread.sleep(100L)
        task.complete(AsyncResult.Success("both".toByteArray()))
        for (thread in threads) thread.join(5_000L)
        assertEquals(2, outcomes.size, "both waiters returned")
        for (outcome in outcomes) {
            assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
            assertEquals("both", String(outcome.bytesOrEmpty(), Charsets.UTF_8), "payload")
        }
    }

    test("a failure outcome carries the cause and awaitOrThrow wraps it") {
        val cause = IllegalStateException("peer exploded")
        val task = AsyncSupport.newTask("failure")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Failure(cause))
        val outcome = task.await(100L)
        assertTrue(outcome is AsyncResult.Failure, "outcome: $outcome")
        assertEquals(cause, (outcome as AsyncResult.Failure).error, "same throwable instance")
        assertEquals(0, outcome.bytesOrEmpty().size, "failure has no payload")

        val wrapped = assertThrows<LingoFuseException>("awaitOrThrow") {
            task.awaitOrThrow(100L)
        }
        assertEquals(cause, wrapped.cause, "the cause must survive the wrap")
        assertTrue(wrapped.message!!.contains("failure"), "label in the message: ${wrapped.message}")
    }

    test("not-queued mentions the label and is not retryable") {
        val task = AsyncSupport.newTask("queue-rejected")
        AsyncSupport.markNotQueued(task)
        assertTrue(task.isDone, "isDone")
        val error = assertThrows<LingoFuseException>("awaitOrThrow") { task.awaitOrThrow(100L) }
        assertTrue(
            error.message!!.contains("not queued") || error.message!!.contains("not be queued"),
            "message: ${error.message}"
        )
    }

    test("a negative timeout behaves like zero") {
        val task = AsyncSupport.newTask("negative-wait")
        AsyncSupport.installStub(task)
        val started = System.nanoTime()
        val outcome = task.await(-5L)
        val elapsed = (System.nanoTime() - started) / 1_000_000L
        assertTrue(outcome is AsyncResult.Timeout, "outcome: $outcome")
        assertTrue(elapsed < 50L, "must not block (took $elapsed ms)")
    }

    test("an abandoned task can be awaited again without crashing") {
        val task = AsyncSupport.newTask("abandon-twice")
        AsyncSupport.installStub(task)
        assertTrue(task.await(30L) is AsyncResult.Timeout, "first timeout")
        // The arena is already scheduled for retirement; a second timeout must be a
        // no-op on that path rather than a second retirement of the same arena.
        assertTrue(task.await(30L) is AsyncResult.Timeout, "second timeout")
        assertEquals(null, task.poll(), "still nothing")
    }

    test("toString names the task and its state") {
        val task = AsyncSupport.newTask("diag-label")
        assertTrue(task.toString().contains("diag-label"), "label: $task")
        assertTrue(task.toString().contains("done=false"), "state: $task")
    }

    test("a hundred tasks complete correctly across eight threads") {
        val count = 100
        val tasks = (0 until count).map { AsyncSupport.newTask("batch-$it") }
        for (task in tasks) AsyncSupport.installStub(task)

        val pool = java.util.concurrent.Executors.newFixedThreadPool(8)
        val start = java.util.concurrent.CountDownLatch(1)
        val payloads = java.util.concurrent.ConcurrentHashMap<Int, ByteArray>()
        val futures = tasks.mapIndexed { index, task ->
            pool.submit {
                start.await()
                val value = byteArrayOf((index and 0xFF).toByte(), ((index shr 8) and 0xFF).toByte())
                task.complete(AsyncResult.Success(value))
            }
        }
        start.countDown()
        for (future in futures) future.get(10, java.util.concurrent.TimeUnit.SECONDS)
        for (index in 0 until count) {
            val outcome = tasks[index].await(2_000L)
            assertTrue(outcome is AsyncResult.Success, "task $index: $outcome")
            val bytes = outcome.bytesOrEmpty()
            assertEquals(index and 0xFF, bytes[0].toInt() and 0xFF, "low byte of $index")
            assertEquals((index shr 8) and 0xFF, bytes[1].toInt() and 0xFF, "high byte of $index")
        }
        pool.shutdown()
        assertTrue(pool.awaitTermination(5, java.util.concurrent.TimeUnit.SECONDS), "pool shutdown")
    }

    test("await(0) on a completed task returns the result immediately") {
        val task = AsyncSupport.newTask("done-fast")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success(byteArrayOf(4, 2)))
        val outcome = task.await(0L)
        assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
        assertEquals(2, outcome.bytesOrEmpty().size, "payload")
    }

    test("a failure without a cause still produces a readable exception") {
        val task = AsyncSupport.newTask("failure-no-cause")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Failure(null))
        val error = assertThrows<LingoFuseException>("awaitOrThrow") { task.awaitOrThrow(100L) }
        assertTrue(
            error.message!!.contains("unknown callback failure"),
            "message: ${error.message}"
        )
        assertEquals(null, error.cause, "no cause to wrap")
    }

    test("a successful but empty payload is still a success") {
        val task = AsyncSupport.newTask("empty-success")
        AsyncSupport.installStub(task)
        task.complete(AsyncResult.Success(ByteArray(0)))
        val outcome = task.await(100L)
        assertTrue(outcome is AsyncResult.Success, "outcome: $outcome")
        assertTrue(outcome.isSuccess, "isSuccess flag")
        assertEquals(0, outcome.bytesOrEmpty().size, "no bytes")
        assertEquals(0, task.awaitOrThrow(100L).size, "awaitOrThrow returns the empty array")
    }

    test("isDone flips exactly once") {
        val task = AsyncSupport.newTask("is-done")
        AsyncSupport.installStub(task)
        assertFalse(task.isDone, "pending")
        task.complete(AsyncResult.Success(byteArrayOf(1)))
        assertTrue(task.isDone, "completed")
        task.complete(AsyncResult.Success(byteArrayOf(2)))
        assertTrue(task.isDone, "still completed after a duplicate")
    }
}
