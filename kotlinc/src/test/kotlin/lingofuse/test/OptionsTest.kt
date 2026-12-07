package lingofuse.test

import lingofuse.Framework
import lingofuse.Options

/**
 * Unit tests for the typed option facade.
 *
 * ## Why these run BEFORE the framework starts
 *
 * `LF_SetOption` always applies (the live objects are updated, as the library's
 * own `... = value` log lines show), but `LF_GetOption` returns the snapshot taken
 * when the framework started. Measured on LingoFuse v5.05:
 *
 * ```
 * before start : set("Wait_Connection_Timeout","7500"); get() -> "7500"
 * after  start : set("Wait_Connection_Timeout","7500"); get() -> "10000" (startup value)
 * ```
 *
 * `LF_P2P_name` is the exception: it round-trips while running, because the group
 * name is a live setting rather than a startup parameter. The suite therefore
 * asserts read-back here (pre-start, where it is meaningful) and only the live key
 * in the integration suite.
 */
fun optionsSuite(): Suite = Suite("options").apply {

    /** Every option back to the built-in default, so cases cannot leak into each other. */
    fun resetDefaults() {
        Options.setQuiet(true)
        Options.setShowThreadId(false)
        Options.setConsoleOutput(true)
        Options.setOverlapConnection(false)
        Options.setWaitConnectionReadyOk(false)
        Options.setWaitConnectionTimeout(30_000L)
        Options.setIpcServThreadCount(10)
        Options.setIpcServMaxQueueLength(10_240)
        Options.setIpcServMaxMsgSize(32_768)
        Options.setFixedSequencedTime(20_000L)
        Options.setP2pName("")
        Options.setDataHandleIdleTimeout(600_000L)
        Options.setDataHandlePoolScanInterval(5_000L)
        Options.setNoReponseCmdNullFlushThreshold(5_000)
    }

    beforeAll { resetDefaults() }

    // Restoring before each case also restores after the last one, which is what the
    // suites that run later in their own JVM rely on.
    beforeEach { resetDefaults() }

    afterAll { resetDefaults() }

    test("boolean options round-trip in the canonical True/False form") {
        Options.setShowThreadId(true)
        assertTrue(Options.getShowThreadId(), "ShowThreadID true")
        assertEquals("True", Options.getString(Options.KEY_SHOW_THREAD_ID), "canonical spelling")
        Options.setShowThreadId(false)
        assertFalse(Options.getShowThreadId(), "ShowThreadID false")
        assertEquals("False", Options.getString(Options.KEY_SHOW_THREAD_ID), "canonical spelling")
    }

    test("unknown keys read back as empty instead of failing") {
        assertEquals("", Options.getString("Bogus_Key_" + System.nanoTime()), "unknown key")
        assertEquals(0L, Options.getLong("Bogus_Key_" + System.nanoTime()), "unknown numeric key")
    }

    test("wait timeout round-trips as decimal text") {
        Options.setWaitConnectionTimeout(7_500L)
        assertEquals(7_500L, Options.getWaitConnectionTimeout(), "value")
        assertEquals("7500", Options.getString(Options.KEY_WAIT_CONNECTION_TIMEOUT), "raw text")
    }

    test("ipc tuning knobs round-trip") {
        Options.setIpcServThreadCount(4)
        Options.setIpcServMaxQueueLength(2_048)
        Options.setIpcServMaxMsgSize(1_048_576)
        assertEquals(4, Options.getIpcServThreadCount(), "thread count")
        assertEquals(2_048, Options.getIpcServMaxQueueLength(), "queue length")
        assertEquals(1_048_576, Options.getIpcServMaxMsgSize(), "max msg size")
    }

    test("sequenced window and handle pool knobs round-trip") {
        Options.setFixedSequencedTime(1_234L)
        Options.setDataHandleIdleTimeout(120_000L)
        Options.setDataHandlePoolScanInterval(2_000L)
        Options.setNoReponseCmdNullFlushThreshold(777)
        assertEquals(1_234L, Options.getFixedSequencedTime(), "sequenced window")
        assertEquals(120_000L, Options.getDataHandleIdleTimeout(), "idle timeout")
        assertEquals(2_000L, Options.getDataHandlePoolScanInterval(), "scan interval")
        assertEquals(777, Options.getNoReponseCmdNullFlushThreshold(), "flush threshold")
    }

    test("p2p group name round-trips") {
        Options.setP2pName("unit_group")
        assertEquals("unit_group", Options.getP2pName(), "group name")
    }

    test("password is stored but never echoed back") {
        Options.setPassword("s3cret")
        val echo = Options.getPassword()
        assertEquals("********", echo, "the library masks the value")
        assertFalse(echo.contains("s3cret"), "the real secret must never be returned")
    }

    test("debug is write-only") {
        Options.setDebug("service")
        val echo = Options.getDebug()
        assertFalse(echo == "service", "debug must not echo the command back")
    }

    test("framework reports options through the raw API as well") {
        Framework.setOption("Fixed_Sequenced_Time", "4321")
        assertEquals("4321", Framework.getOption("Fixed_Sequenced_Time"), "raw get")
        Framework.setOption("Fixed_Sequenced_Time", "20000")
    }

    // ------------------------------------------------------------------
    // Full key coverage and value encodings
    // ------------------------------------------------------------------

    test("every documented key is non-empty and distinct") {
        val keys = listOf(
            Options.KEY_PASSWORD,
            Options.KEY_DEBUG,
            Options.KEY_QUIET,
            Options.KEY_SHOW_THREAD_ID,
            Options.KEY_CONSOLE_OUTPUT,
            Options.KEY_OVERLAP_CONNECTION,
            Options.KEY_WAIT_CONNECTION_READY_OK,
            Options.KEY_WAIT_CONNECTION_TIMEOUT,
            Options.KEY_IPC_SERV_THREAD_COUNT,
            Options.KEY_IPC_SERV_MAX_QUEUE_LENGTH,
            Options.KEY_IPC_SERV_MAX_MSG_SIZE,
            Options.KEY_FIXED_SEQUENCED_TIME,
            Options.KEY_P2P_NAME,
            Options.KEY_DATA_HANDLE_IDLE_TIMEOUT,
            Options.KEY_DATA_HANDLE_POOL_SCAN_INTERVAL,
            Options.KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD
        )
        for (key in keys) {
            assertTrue(key.isNotEmpty(), "empty key in the constant list")
            assertTrue(key.indexOf(' ') < 0, "key '$key' must not contain a space")
        }
        assertEquals(keys.size, keys.toSet().size, "two constants share a key")
    }

    test("each documented key reads back without throwing") {
        // A typo in a constant shows up as an empty read, so touching every key is a
        // cheap way to catch a renamed knob.
        val keys = listOf(
            Options.KEY_QUIET,
            Options.KEY_SHOW_THREAD_ID,
            Options.KEY_CONSOLE_OUTPUT,
            Options.KEY_OVERLAP_CONNECTION,
            Options.KEY_WAIT_CONNECTION_READY_OK,
            Options.KEY_WAIT_CONNECTION_TIMEOUT,
            Options.KEY_IPC_SERV_THREAD_COUNT,
            Options.KEY_IPC_SERV_MAX_QUEUE_LENGTH,
            Options.KEY_IPC_SERV_MAX_MSG_SIZE,
            Options.KEY_FIXED_SEQUENCED_TIME,
            Options.KEY_P2P_NAME,
            Options.KEY_DATA_HANDLE_IDLE_TIMEOUT,
            Options.KEY_DATA_HANDLE_POOL_SCAN_INTERVAL,
            Options.KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD
        )
        for (key in keys) {
            if (key == Options.KEY_P2P_NAME) continue // empty is its documented default
            val text = Options.getString(key)
            assertTrue(text.isNotEmpty(), "option '$key' read back empty (renamed?)")
        }
    }

    test("every boolean option flips and reads back") {
        val cases = listOf<Pair<String, Pair<() -> Unit, () -> Boolean>>>(
            Options.KEY_QUIET to Pair(
                { Options.setQuiet(false) },
                { Options.getQuiet() }
            ),
            Options.KEY_SHOW_THREAD_ID to Pair(
                { Options.setShowThreadId(true) },
                { Options.getShowThreadId() }
            ),
            Options.KEY_CONSOLE_OUTPUT to Pair(
                { Options.setConsoleOutput(false) },
                { Options.getConsoleOutput() }
            ),
            Options.KEY_OVERLAP_CONNECTION to Pair(
                { Options.setOverlapConnection(true) },
                { Options.getOverlapConnection() }
            ),
            Options.KEY_WAIT_CONNECTION_READY_OK to Pair(
                { Options.setWaitConnectionReadyOk(true) },
                { Options.getWaitConnectionReadyOk() }
            )
        )
        for ((key, pair) in cases) {
            pair.first.invoke()
            val actual = pair.second.invoke()
            val expected = Options.getString(key).trim().equals("True", ignoreCase = true)
            assertEquals(expected, actual, "option '$key'")
        }
    }

    test("numeric options round-trip distinctive values") {
        Options.setIpcServThreadCount(37)
        Options.setIpcServMaxQueueLength(9_999)
        Options.setIpcServMaxMsgSize(65_536)
        Options.setFixedSequencedTime(1L)
        Options.setDataHandleIdleTimeout(0L)
        Options.setDataHandlePoolScanInterval(999_999L)
        Options.setNoReponseCmdNullFlushThreshold(1)
        assertEquals(37, Options.getIpcServThreadCount(), "threads")
        assertEquals(9_999, Options.getIpcServMaxQueueLength(), "queue")
        assertEquals(65_536, Options.getIpcServMaxMsgSize(), "msg size")
        assertEquals(1L, Options.getFixedSequencedTime(), "sequenced window")
        assertEquals(0L, Options.getDataHandleIdleTimeout(), "idle timeout 0 means disabled")
        assertEquals(999_999L, Options.getDataHandlePoolScanInterval(), "scan interval")
        assertEquals(1, Options.getNoReponseCmdNullFlushThreshold(), "flush threshold")
    }

    test("a negative number is stored as an unsigned decimal") {
        // Measured: the setter parses the value into a 64-bit unsigned field, so -5
        // reads back as 2^64-5. The typed accessor then reports 0 because the text
        // no longer fits a signed Long. Pinned so nobody "fixes" only one half.
        Options.setFixedSequencedTime(-5L)
        assertEquals(
            "18446744073709551611",
            Options.getString(Options.KEY_FIXED_SEQUENCED_TIME),
            "unsigned echo"
        )
        assertEquals(0L, Options.getFixedSequencedTime(), "does not fit a signed Long")
        resetDefaults()
    }

    test("unparsable text is stored as zero, not kept verbatim") {
        // Measured: the setter parses immediately. A value it cannot parse becomes 0,
        // so a typo silently disables the knob instead of failing loudly. Pinned so
        // a reader knows to verify the read-back after configuring anything numeric.
        Options.setString(Options.KEY_IPC_SERV_THREAD_COUNT, "many")
        assertEquals("0", Options.getString(Options.KEY_IPC_SERV_THREAD_COUNT), "normalised to 0")
        assertEquals(0L, Options.getLong(Options.KEY_IPC_SERV_THREAD_COUNT), "numeric view")
        Options.setString(Options.KEY_IPC_SERV_THREAD_COUNT, "")
        assertEquals("0", Options.getString(Options.KEY_IPC_SERV_THREAD_COUNT), "empty is 0 too")
    }

    test("a lower-case boolean is normalised to True") {
        Options.setString(Options.KEY_QUIET, "true")
        assertEquals("True", Options.getString(Options.KEY_QUIET), "canonical spelling")
        assertTrue(Options.getBoolean(Options.KEY_QUIET), "case-insensitive reader")
        Options.setString(Options.KEY_QUIET, "False")
        assertFalse(Options.getBoolean(Options.KEY_QUIET), "False")
    }

    test("the passwd alias targets the same field as password") {
        Options.setString("passwd", "hunter2")
        val viaPassword = Options.getString(Options.KEY_PASSWORD)
        val viaAlias = Options.getString("passwd")
        assertEquals(viaPassword, viaAlias, "both spellings read the same slot")
        assertTrue(viaPassword.contains("*"), "the value is masked")
        assertFalse(viaPassword.contains("hunter2"), "the secret never comes back")
    }

    test("the p2p group name accepts UTF-8 and an empty value") {
        val name = "组-α-#1"
        Options.setP2pName(name)
        assertEquals(name, Options.getP2pName(), "unicode group name")
        Options.setP2pName("")
        assertEquals("", Options.getP2pName(), "empty means 'no group'")
    }

    test("writing an unknown key is silently ignored") {
        val key = "Definitely_Not_An_Option_" + System.nanoTime()
        Framework.setOption(key, "1") // must not throw
        assertEquals("", Framework.getOption(key), "still unknown")
    }

    test("a later write replaces an earlier one") {
        Options.setWaitConnectionTimeout(6_000L)
        Options.setWaitConnectionTimeout(7_000L)
        assertEquals(7_000L, Options.getWaitConnectionTimeout(), "last write wins")
    }

    test("the per-case reset restores the documented defaults") {
        // `beforeEach` runs before this body, so these assertions double as a check
        // that the reset function still matches the values the rest of the repository
        // assumes. A drift here would make later suites configure the library twice.
        assertEquals(30_000L, Options.getWaitConnectionTimeout(), "wait timeout")
        assertEquals(10, Options.getIpcServThreadCount(), "thread count")
        assertEquals(10_240, Options.getIpcServMaxQueueLength(), "queue length")
        assertEquals(32_768, Options.getIpcServMaxMsgSize(), "max msg size")
        assertEquals(20_000L, Options.getFixedSequencedTime(), "sequenced window")
        assertEquals(600_000L, Options.getDataHandleIdleTimeout(), "idle timeout")
        assertEquals(5_000L, Options.getDataHandlePoolScanInterval(), "scan interval")
        assertEquals(5_000, Options.getNoReponseCmdNullFlushThreshold(), "flush threshold")
        assertTrue(Options.getQuiet(), "quiet")
        assertTrue(Options.getConsoleOutput(), "console output")
        assertFalse(Options.getShowThreadId(), "thread id prefix")
        assertFalse(Options.getOverlapConnection(), "overlap")
        assertFalse(Options.getWaitConnectionReadyOk(), "ready-ok wait")
        assertEquals("", Options.getP2pName(), "no p2p group")
    }

    test("the key constants match the wire names exactly") {
        // These strings are the ABI. A silent rename ("Reponse" -> "Response") would
        // turn the option into a no-op, so they are pinned one by one.
        assertEquals("password", Options.KEY_PASSWORD, "password")
        assertEquals("debug", Options.KEY_DEBUG, "debug")
        assertEquals("Quiet", Options.KEY_QUIET, "quiet")
        assertEquals("ShowThreadID", Options.KEY_SHOW_THREAD_ID, "thread id")
        assertEquals("ConsoleOutput", Options.KEY_CONSOLE_OUTPUT, "console")
        assertEquals("Overlap_Connection", Options.KEY_OVERLAP_CONNECTION, "overlap")
        assertEquals("Wait_Connection_ReadyOk", Options.KEY_WAIT_CONNECTION_READY_OK, "ready-ok")
        assertEquals("Wait_Connection_Timeout", Options.KEY_WAIT_CONNECTION_TIMEOUT, "timeout")
        assertEquals("IPC_Serv_ThreadCount", Options.KEY_IPC_SERV_THREAD_COUNT, "threads")
        assertEquals("IPC_Serv_MaxQueueLength", Options.KEY_IPC_SERV_MAX_QUEUE_LENGTH, "queue")
        assertEquals("IPC_Serv_MaxMsgSize", Options.KEY_IPC_SERV_MAX_MSG_SIZE, "msg size")
        assertEquals("Fixed_Sequenced_Time", Options.KEY_FIXED_SEQUENCED_TIME, "sequenced")
        assertEquals("LF_P2P_name", Options.KEY_P2P_NAME, "p2p name")
        assertEquals("DataHandle_Idle_Timeout", Options.KEY_DATA_HANDLE_IDLE_TIMEOUT, "idle")
        assertEquals("DataHandle_Pool_Scan_Interval", Options.KEY_DATA_HANDLE_POOL_SCAN_INTERVAL, "scan")
        assertEquals(
            "No_Reponse_Cmd_NULL_Flush_Threshold",
            Options.KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD,
            "historical 'Reponse' spelling"
        )
    }

    test("zero is accepted for every numeric knob") {
        Options.setIpcServThreadCount(0)
        Options.setIpcServMaxQueueLength(0)
        Options.setIpcServMaxMsgSize(0)
        Options.setFixedSequencedTime(0L)
        Options.setDataHandlePoolScanInterval(0L)
        Options.setNoReponseCmdNullFlushThreshold(0)
        assertEquals(0, Options.getIpcServThreadCount(), "threads")
        assertEquals(0, Options.getIpcServMaxQueueLength(), "queue")
        assertEquals(0, Options.getIpcServMaxMsgSize(), "msg size")
        assertEquals(0L, Options.getFixedSequencedTime(), "sequenced")
        assertEquals(0L, Options.getDataHandlePoolScanInterval(), "scan")
        assertEquals(0, Options.getNoReponseCmdNullFlushThreshold(), "flush")
    }

    test("a 64-bit value above 2^32 round-trips, Long.MAX_VALUE saturates to 0") {
        Options.setDataHandleIdleTimeout(4_294_967_296L) // 2^32
        assertEquals(4_294_967_296L, Options.getDataHandleIdleTimeout(), "2^32 fits")
        assertEquals(
            "4294967296",
            Options.getString(Options.KEY_DATA_HANDLE_IDLE_TIMEOUT),
            "decimal text"
        )

        // Measured: Long.MAX_VALUE overflows the library's parser and lands as 0.
        // Recording it beats pretending the option can carry any long.
        Options.setDataHandleIdleTimeout(Long.MAX_VALUE)
        assertEquals("0", Options.getString(Options.KEY_DATA_HANDLE_IDLE_TIMEOUT), "overflow -> 0")
    }
}
