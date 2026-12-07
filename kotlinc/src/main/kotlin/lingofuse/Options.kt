package lingofuse

/**
 * Typed access to the runtime options of the LingoFuse library.
 *
 * The C ABI exposes a single stringly-typed pair (`LF_SetOption` /
 * `LF_GetOption`) and silently ignores unknown keys. That is forgiving at the
 * wire level and dangerous in application code: a typo in an option name simply
 * does nothing, and the resulting misconfiguration looks like a network problem.
 * This object hard-codes every documented key and every value encoding, so a
 * typo becomes a compile error.
 *
 * ## Value encodings
 *
 *  - boolean: `"True"` / `"False"`. The library's parser also accepts the lower
 *    case and upper case forms, but the canonical writer form is capitalised.
 *  - integer and millisecond values: decimal text.
 *  - string values: raw UTF-8.
 *
 * ## Lifetime
 *
 * Every option resets to its built-in default on [Framework.shutdown]. A process
 * that restarts the framework must reapply its options.
 */
object Options {

    // ------------------------------------------------------------------
    // Documented option keys
    // ------------------------------------------------------------------

    /** C4 P2PVM authentication token. Alias `passwd` is also accepted. */
    const val KEY_PASSWORD: String = "password"

    /** Write-only C4 console debug command (`service`, `tunnel`, ...). */
    const val KEY_DEBUG: String = "debug"

    /** Suppresses most internal informational logging. */
    const val KEY_QUIET: String = "Quiet"

    /** Prefixes every status line with the producing thread id. */
    const val KEY_SHOW_THREAD_ID: String = "ShowThreadID"

    /** Mirrors status messages to stdout. */
    const val KEY_CONSOLE_OUTPUT: String = "ConsoleOutput"

    /** Allows several client tunnels to the same physical address. */
    const val KEY_OVERLAP_CONNECTION: String = "Overlap_Connection"

    /** Makes `prepareDone` wait until every prepared client is online. */
    const val KEY_WAIT_CONNECTION_READY_OK: String = "Wait_Connection_ReadyOk"

    /** Timeout for the above wait, in milliseconds (floor 5000 ms). */
    const val KEY_WAIT_CONNECTION_TIMEOUT: String = "Wait_Connection_Timeout"

    /** IPC server thread pool size; must be set before the server starts. */
    const val KEY_IPC_SERV_THREAD_COUNT: String = "IPC_Serv_ThreadCount"

    /** IPC inbound queue length; must be set before the server starts. */
    const val KEY_IPC_SERV_MAX_QUEUE_LENGTH: String = "IPC_Serv_MaxQueueLength"

    /** Maximum IPC message size in bytes; must be set before the server starts. */
    const val KEY_IPC_SERV_MAX_MSG_SIZE: String = "IPC_Serv_MaxMsgSize"

    /** Sticky-affinity window for P2PName dispatch, in milliseconds. */
    const val KEY_FIXED_SEQUENCED_TIME: String = "Fixed_Sequenced_Time"

    /** This process's P2P group name; empty means "no group". */
    const val KEY_P2P_NAME: String = "LF_P2P_name"

    /** Idle-reclaim threshold for auto-recycled handles, in milliseconds. */
    const val KEY_DATA_HANDLE_IDLE_TIMEOUT: String = "DataHandle_Idle_Timeout"

    /** Minimum interval between handle-pool scans, in milliseconds. */
    const val KEY_DATA_HANDLE_POOL_SCAN_INTERVAL: String = "DataHandle_Pool_Scan_Interval"

    /**
     * Null-flush threshold for one-way commands.
     *
     * The key keeps the historical spelling `Reponse` (one `s`). It is spelled
     * that way in the Pascal helper name and on the wire; "fixing" it would make
     * the option silently ineffective.
     */
    const val KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD: String = "No_Reponse_Cmd_NULL_Flush_Threshold"

    // ------------------------------------------------------------------
    // Authentication
    // ------------------------------------------------------------------

    /** Sets the shared C4 authentication token. Must match on both sides. */
    fun setPassword(value: String) = setString(KEY_PASSWORD, value)

    /** Returns the masked password (`********`), never the real value. */
    fun getPassword(): String = getString(KEY_PASSWORD)

    // ------------------------------------------------------------------
    // Logging and diagnostics
    // ------------------------------------------------------------------

    /** Runs a C4 console debug command. Intended for interactive diagnostics. */
    fun setDebug(command: String) = setString(KEY_DEBUG, command)

    /** Returns a placeholder: the `debug` option is write-only. */
    fun getDebug(): String = getString(KEY_DEBUG)

    /** Suppresses most internal logging when [value] is true. */
    fun setQuiet(value: Boolean) = setBoolean(KEY_QUIET, value)

    fun getQuiet(): Boolean = getBoolean(KEY_QUIET)

    fun setShowThreadId(value: Boolean) = setBoolean(KEY_SHOW_THREAD_ID, value)

    fun getShowThreadId(): Boolean = getBoolean(KEY_SHOW_THREAD_ID)

    fun setConsoleOutput(value: Boolean) = setBoolean(KEY_CONSOLE_OUTPUT, value)

    fun getConsoleOutput(): Boolean = getBoolean(KEY_CONSOLE_OUTPUT)

    // ------------------------------------------------------------------
    // Connection readiness
    // ------------------------------------------------------------------

    /** Allows multiple client tunnels per physical address. Set before preparing. */
    fun setOverlapConnection(value: Boolean) = setBoolean(KEY_OVERLAP_CONNECTION, value)

    fun getOverlapConnection(): Boolean = getBoolean(KEY_OVERLAP_CONNECTION)

    /** Makes `prepareDone` block until every prepared client is online. */
    fun setWaitConnectionReadyOk(value: Boolean) = setBoolean(KEY_WAIT_CONNECTION_READY_OK, value)

    fun getWaitConnectionReadyOk(): Boolean = getBoolean(KEY_WAIT_CONNECTION_READY_OK)

    /** Bound for the `prepareDone` wait, in milliseconds. Values below 5000 are raised. */
    fun setWaitConnectionTimeout(valueMs: Long) = setLong(KEY_WAIT_CONNECTION_TIMEOUT, valueMs)

    fun getWaitConnectionTimeout(): Long = getLong(KEY_WAIT_CONNECTION_TIMEOUT)

    // ------------------------------------------------------------------
    // IPC
    // ------------------------------------------------------------------

    fun setIpcServThreadCount(value: Int) = setLong(KEY_IPC_SERV_THREAD_COUNT, value.toLong())

    fun getIpcServThreadCount(): Int = getLong(KEY_IPC_SERV_THREAD_COUNT).toInt()

    fun setIpcServMaxQueueLength(value: Int) = setLong(KEY_IPC_SERV_MAX_QUEUE_LENGTH, value.toLong())

    fun getIpcServMaxQueueLength(): Int = getLong(KEY_IPC_SERV_MAX_QUEUE_LENGTH).toInt()

    fun setIpcServMaxMsgSize(value: Int) = setLong(KEY_IPC_SERV_MAX_MSG_SIZE, value.toLong())

    fun getIpcServMaxMsgSize(): Int = getLong(KEY_IPC_SERV_MAX_MSG_SIZE).toInt()

    // ------------------------------------------------------------------
    // Sequenced notifications and P2P identity
    // ------------------------------------------------------------------

    fun setFixedSequencedTime(valueMs: Long) = setLong(KEY_FIXED_SEQUENCED_TIME, valueMs)

    fun getFixedSequencedTime(): Long = getLong(KEY_FIXED_SEQUENCED_TIME)

    /** Sets this process's P2P group name. May be changed at any time. */
    fun setP2pName(value: String) = setString(KEY_P2P_NAME, value)

    fun getP2pName(): String = getString(KEY_P2P_NAME)

    // ------------------------------------------------------------------
    // Data handle pool
    // ------------------------------------------------------------------

    /** Idle threshold in ms; 0 disables idle reclamation completely. */
    fun setDataHandleIdleTimeout(valueMs: Long) = setLong(KEY_DATA_HANDLE_IDLE_TIMEOUT, valueMs)

    fun getDataHandleIdleTimeout(): Long = getLong(KEY_DATA_HANDLE_IDLE_TIMEOUT)

    /** Scan rate limit in ms; 0 disables the rate limiter (CPU heavy). */
    fun setDataHandlePoolScanInterval(valueMs: Long) = setLong(KEY_DATA_HANDLE_POOL_SCAN_INTERVAL, valueMs)

    fun getDataHandlePoolScanInterval(): Long = getLong(KEY_DATA_HANDLE_POOL_SCAN_INTERVAL)

    // ------------------------------------------------------------------
    // Command flushing
    // ------------------------------------------------------------------

    fun setNoReponseCmdNullFlushThreshold(value: Int) =
        setLong(KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD, value.toLong())

    fun getNoReponseCmdNullFlushThreshold(): Int = getLong(KEY_NO_REPONSE_CMD_NULL_FLUSH_THRESHOLD).toInt()

    // ------------------------------------------------------------------
    // Encodings
    // ------------------------------------------------------------------

    /** Writes a raw string option. */
    fun setString(key: String, value: String) = Framework.setOption(key, value)

    /** Reads a raw string option; `""` for an unknown key. */
    fun getString(key: String): String = Framework.getOption(key)

    /** Writes a boolean option in the canonical `True` / `False` form. */
    fun setBoolean(key: String, value: Boolean) =
        Framework.setOption(key, if (value) "True" else "False")

    /**
     * Reads a boolean option.
     *
     * The comparison is case-insensitive and trimmed, because the library echoes
     * back whatever spelling was stored, including values written by a peer
     * binding that used `true` / `1`.
     */
    fun getBoolean(key: String): Boolean = Framework.getOption(key).trim().equals("true", ignoreCase = true)

    /** Writes a numeric option as decimal text. */
    fun setLong(key: String, value: Long) = Framework.setOption(key, value.toString())

    /**
     * Reads a numeric option.
     *
     * Returns 0 for an unknown key or an unparsable value - the same fallback the
     * C helpers document. A caller that must distinguish "unset" from "0" should
     * call [getString] and inspect the text.
     */
    fun getLong(key: String): Long = Framework.getOption(key).trim().toLongOrNull() ?: 0L
}
