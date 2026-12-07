package lingofuse.ffi

import java.lang.foreign.FunctionDescriptor
import java.lang.invoke.MethodHandle

/**
 * One [MethodHandle] per C ABI export of the LingoFuse library.
 *
 * This is the ONLY file in the binding that knows symbol names and C
 * signatures. Everything above it (handles, framework, demos, tests) speaks
 * Kotlin and never mentions a symbol.
 *
 * ## Fail fast on version drift
 *
 * Every symbol is resolved eagerly while this object is initialised. A
 * mismatch between this binding and the deployed DLL therefore surfaces as one
 * clear `LingoFuse symbol not found: LF_...` at the first touch of the binding,
 * instead of a null function pointer at some later call site.
 *
 * ## Exports versus helpers
 *
 * The C header `cpp/LingoFuse.h` also documents helpers such as
 * `LF_WriteInt32`, `LF_WriteString`, `LF_ReadUid` and the `LF_Set_Opt_*`
 * family. Those are IMPLEMENTED IN C on top of the primitives below and are
 * NOT exported from the DLL (see the `exports` clause of `LingoFuse.lpr`).
 * The Kotlin binding therefore re-implements them in Kotlin, byte for byte,
 * instead of trying to resolve them as symbols - resolving them would fail at
 * startup on every platform.
 *
 * ## Threading
 *
 * A `MethodHandle` produced by `Linker.downcallHandle` is immutable and
 * thread-safe; concurrent invocation from any number of threads is allowed and
 * matches the native library's documented thread-safety contract.
 */
object NativeMethods {

    /** Number of exported symbols this binding expects. Kept in sync by tests. */
    const val EXPORT_COUNT: Int = 59

    private fun resolve(name: String, descriptor: FunctionDescriptor): MethodHandle {
        val symbol = LibraryLoader.lookup.find(name).orElse(null)
            ?: NativeTypes.missingSymbol(name)
        return NativeTypes.LINKER.downcallHandle(symbol, descriptor)
    }

    // ------------------------------------------------------------------
    // Data handles (12)
    // ------------------------------------------------------------------

    /** `TDataHnd LF_CreateData(const char* method_name)` - auto-recycled handle. */
    val LF_CreateData: MethodHandle =
        resolve("LF_CreateData", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `TDataHnd LF_CreateData_Permanent(const char* method_name)` - never idle-reclaimed. */
    val LF_CreateData_Permanent: MethodHandle =
        resolve("LF_CreateData_Permanent", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    /**
     * `void LF_FreeData(TDataHnd)`.
     *
     * For an auto-recycled handle this only marks the handle deleted; the pool
     * releases it on its next scan. For a permanent handle the release is
     * synchronous. The call is a NO-OP while the simulated main thread is not
     * running.
     */
    val LF_FreeData: MethodHandle =
        resolve("LF_FreeData", FunctionDescriptor.ofVoid(NativeTypes.POINTER))

    /** `void* LF_GetBuffer(TDataHnd)` - invalidated by any resize. */
    val LF_GetBuffer: MethodHandle =
        resolve("LF_GetBuffer", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `int64_t LF_WriteBuffer(TDataHnd, const void*, int64_t)` - returns bytes written. */
    val LF_WriteBuffer: MethodHandle =
        resolve(
            "LF_WriteBuffer",
            FunctionDescriptor.of(NativeTypes.C_INT64, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.C_INT64)
        )

    /** `int64_t LF_ReadBuffer(TDataHnd, void*, int64_t)` - returns bytes read. */
    val LF_ReadBuffer: MethodHandle =
        resolve(
            "LF_ReadBuffer",
            FunctionDescriptor.of(NativeTypes.C_INT64, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.C_INT64)
        )

    /** `int64_t LF_GetPos(TDataHnd)` */
    val LF_GetPos: MethodHandle =
        resolve("LF_GetPos", FunctionDescriptor.of(NativeTypes.C_INT64, NativeTypes.POINTER))

    /** `void LF_SetPos(TDataHnd, int64_t)` - grows the buffer when past the end. */
    val LF_SetPos: MethodHandle =
        resolve("LF_SetPos", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.C_INT64))

    /** `int64_t LF_GetSize(TDataHnd)` */
    val LF_GetSize: MethodHandle =
        resolve("LF_GetSize", FunctionDescriptor.of(NativeTypes.C_INT64, NativeTypes.POINTER))

    /** `void LF_SetSize(TDataHnd, int64_t)` */
    val LF_SetSize: MethodHandle =
        resolve("LF_SetSize", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.C_INT64))

    /**
     * `const TP2P_UID* LF_Get_P2P_UID(TDataHnd)`.
     *
     * Return-role UID: a framework-owned pointer released after ~5 s. The
     * binding copies the 32 bytes immediately (see [NativeTypes.readReturnedUid]).
     * Only meaningful on an INPUT handle, because the value comes from the
     * sender's payload header (side data), not from the handle itself.
     */
    val LF_Get_P2P_UID: MethodHandle =
        resolve("LF_Get_P2P_UID", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `const char* LF_Get_P2P_Name(TDataHnd)` - side data, copy immediately. */
    val LF_Get_P2P_Name: MethodHandle =
        resolve("LF_Get_P2P_Name", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Application handles (5)
    // ------------------------------------------------------------------

    /** `TAppHnd LF_CreateApp(const char* name, const char* desc)` */
    val LF_CreateApp: MethodHandle =
        resolve("LF_CreateApp", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER))

    /** `void LF_FreeApp(TAppHnd)` - stage one of the two-stage destruction. */
    val LF_FreeApp: MethodHandle =
        resolve("LF_FreeApp", FunctionDescriptor.ofVoid(NativeTypes.POINTER))

    /** `const char* LF_Generate_AppName(void)` - valid only after PrepareDone. */
    val LF_Generate_AppName: MethodHandle =
        resolve("LF_Generate_AppName", FunctionDescriptor.of(NativeTypes.POINTER))

    /** `const char* LF_Get_AppName(TAppHnd)` - 5-second validity window. */
    val LF_Get_AppName: MethodHandle =
        resolve("LF_Get_AppName", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `int LF_BindApp(TAppHnd)` - bound client count, 0 when none available. */
    val LF_BindApp: MethodHandle =
        resolve("LF_BindApp", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // API registration, app-bound namespace (3)
    // ------------------------------------------------------------------

    /** `int LF_RegisterCall(TAppHnd, const char*, const char*, void*, LF_CallFunc)` */
    val LF_RegisterCall: MethodHandle =
        resolve(
            "LF_RegisterCall",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER,
                NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_RegisterNotify(TAppHnd, const char*, const char*, void*, LF_NotifyFunc)` */
    val LF_RegisterNotify: MethodHandle =
        resolve(
            "LF_RegisterNotify",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER,
                NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_Unregister(TAppHnd, const char*)` */
    val LF_Unregister: MethodHandle =
        resolve("LF_Unregister", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // API registration, process-wide P2P namespace (3)
    // ------------------------------------------------------------------

    /** `int LF_Register_P2P_Call(const char*, const char*, void*, LF_CallFunc)` */
    val LF_Register_P2P_Call: MethodHandle =
        resolve(
            "LF_Register_P2P_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_Register_P2P_Notify(const char*, const char*, void*, LF_NotifyFunc)` */
    val LF_Register_P2P_Notify: MethodHandle =
        resolve(
            "LF_Register_P2P_Notify",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_Unregister_P2P(const char*)` */
    val LF_Unregister_P2P: MethodHandle =
        resolve("LF_Unregister_P2P", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Local execution (2)
    // ------------------------------------------------------------------

    /** `TDataHnd LF_LocalCall(TAppHnd, TDataHnd)` - bypasses the network. */
    val LF_LocalCall: MethodHandle =
        resolve("LF_LocalCall", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER))

    /** `void LF_LocalNotify(TAppHnd, TDataHnd)` */
    val LF_LocalNotify: MethodHandle =
        resolve("LF_LocalNotify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Network preparation (5)
    // ------------------------------------------------------------------

    /** `void LF_ResetPrepare(void)` */
    val LF_ResetPrepare: MethodHandle =
        resolve("LF_ResetPrepare", FunctionDescriptor.ofVoid())

    /** `int LF_PrepareService(const char* listening, const char* physics)` */
    val LF_PrepareService: MethodHandle =
        resolve("LF_PrepareService", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER))

    /** `int LF_PrepareClient(const char* physics, TAppHnd)` */
    val LF_PrepareClient: MethodHandle =
        resolve("LF_PrepareClient", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER))

    /**
     * `int LF_PrepareDone(void)`.
     *
     * Returns 1 only ONCE per process (without an intervening LF_Shutdown); a
     * second call returns 0 even though the framework is already running.
     */
    val LF_PrepareDone: MethodHandle =
        resolve("LF_PrepareDone", FunctionDescriptor.of(NativeTypes.C_INT))

    /** `void LF_ExitMainThread(void)` - also flushes the data-handle pool. */
    val LF_ExitMainThread: MethodHandle =
        resolve("LF_ExitMainThread", FunctionDescriptor.ofVoid())

    // ------------------------------------------------------------------
    // Remote invocation, app-name addressing (5)
    // ------------------------------------------------------------------

    /** `TDataHnd LF_Call(const char* app, TDataHnd, uint64_t timeout_ms)` */
    val LF_Call: MethodHandle =
        resolve(
            "LF_Call",
            FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.C_UINT64)
        )

    /** `int LF_Async_Call(const char*, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_Async_Call: MethodHandle =
        resolve(
            "LF_Async_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_Async_Sequenced_Call(const char*, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_Async_Sequenced_Call: MethodHandle =
        resolve(
            "LF_Async_Sequenced_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `void LF_Notify(const char*, TDataHnd)` - no ordering guarantee. */
    val LF_Notify: MethodHandle =
        resolve("LF_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `void LF_Sequenced_Notify(const char*, TDataHnd)` - FIFO per (app, api). */
    val LF_Sequenced_Notify: MethodHandle =
        resolve("LF_Sequenced_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Remote invocation, UID addressing (5)
    // ------------------------------------------------------------------

    /** `TDataHnd LF_UID_Call(TP2P_UID, TDataHnd, uint64_t)` - UID passed as ADDRESS. */
    val LF_UID_Call: MethodHandle =
        resolve(
            "LF_UID_Call",
            FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.C_UINT64)
        )

    /** `int LF_UID_Async_Call(TP2P_UID, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_UID_Async_Call: MethodHandle =
        resolve(
            "LF_UID_Async_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_UID_Async_Sequenced_Call(TP2P_UID, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_UID_Async_Sequenced_Call: MethodHandle =
        resolve(
            "LF_UID_Async_Sequenced_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `void LF_UID_Notify(TP2P_UID, TDataHnd)` */
    val LF_UID_Notify: MethodHandle =
        resolve("LF_UID_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `void LF_UID_Sequenced_Notify(TP2P_UID, TDataHnd)` */
    val LF_UID_Sequenced_Notify: MethodHandle =
        resolve("LF_UID_Sequenced_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Remote invocation, P2P group name addressing (5)
    // ------------------------------------------------------------------

    /** `TDataHnd LF_P2PNAME_Call(const char*, TDataHnd, uint64_t)` - NOT local-first. */
    val LF_P2PNAME_Call: MethodHandle =
        resolve(
            "LF_P2PNAME_Call",
            FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.C_UINT64)
        )

    /** `int LF_P2PNAME_Async_Call(const char*, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_P2PNAME_Async_Call: MethodHandle =
        resolve(
            "LF_P2PNAME_Async_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `int LF_P2PNAME_Async_Sequenced_Call(const char*, TDataHnd, void*, LF_AsyncCallOnResult)` */
    val LF_P2PNAME_Async_Sequenced_Call: MethodHandle =
        resolve(
            "LF_P2PNAME_Async_Sequenced_Call",
            FunctionDescriptor.of(
                NativeTypes.C_INT,
                NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER, NativeTypes.POINTER
            )
        )

    /** `void LF_P2PNAME_Notify(const char*, TDataHnd)` */
    val LF_P2PNAME_Notify: MethodHandle =
        resolve("LF_P2PNAME_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `void LF_P2PNAME_Sequenced_Notify(const char*, TDataHnd)` */
    val LF_P2PNAME_Sequenced_Notify: MethodHandle =
        resolve("LF_P2PNAME_Sequenced_Notify", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Queries (7)
    // ------------------------------------------------------------------

    /** `int LF_CheckMainThread(void)` */
    val LF_CheckMainThread: MethodHandle =
        resolve("LF_CheckMainThread", FunctionDescriptor.of(NativeTypes.C_INT))

    /** `int LF_CheckApp(const char*)` */
    val LF_CheckApp: MethodHandle =
        resolve("LF_CheckApp", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER))

    /** `int LF_CheckApi(const char*, const char*)` */
    val LF_CheckApi: MethodHandle =
        resolve("LF_CheckApi", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER))

    /** `int LF_Check_UID(TP2P_UID)` */
    val LF_Check_UID: MethodHandle =
        resolve("LF_Check_UID", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER))

    /** `int LF_Check_UID_Api(TP2P_UID, const char*)` */
    val LF_Check_UID_Api: MethodHandle =
        resolve("LF_Check_UID_Api", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER))

    /** `int LF_Check_P2PNAME(const char*)` */
    val LF_Check_P2PNAME: MethodHandle =
        resolve("LF_Check_P2PNAME", FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER))

    /** `int LF_Check_P2PNAME_Api(const char*, const char*)` */
    val LF_Check_P2PNAME_Api: MethodHandle =
        resolve(
            "LF_Check_P2PNAME_Api",
            FunctionDescriptor.of(NativeTypes.C_INT, NativeTypes.POINTER, NativeTypes.POINTER)
        )

    // ------------------------------------------------------------------
    // Runtime options (2)
    // ------------------------------------------------------------------

    /** `void LF_SetOption(const char*, const char*)` - unknown keys are ignored. */
    val LF_SetOption: MethodHandle =
        resolve("LF_SetOption", FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER))

    /** `const char* LF_GetOption(const char*)` - 5-second validity window. */
    val LF_GetOption: MethodHandle =
        resolve("LF_GetOption", FunctionDescriptor.of(NativeTypes.POINTER, NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Status and diagnostics (3)
    // ------------------------------------------------------------------

    /** `int LF_GetStatusCount(void)` - queue caps at 1000 messages. */
    val LF_GetStatusCount: MethodHandle =
        resolve("LF_GetStatusCount", FunctionDescriptor.of(NativeTypes.C_INT))

    /** `const char* LF_GetStatus(void)` - static buffer, overwritten by the next call. */
    val LF_GetStatus: MethodHandle =
        resolve("LF_GetStatus", FunctionDescriptor.of(NativeTypes.POINTER))

    /** `void LF_PostStatus(const char*)` - injects a custom log line. */
    val LF_PostStatus: MethodHandle =
        resolve("LF_PostStatus", FunctionDescriptor.ofVoid(NativeTypes.POINTER))

    // ------------------------------------------------------------------
    // Network events (1)
    // ------------------------------------------------------------------

    /** `void LF_Set_Network_Event(LF_NetworkEventFunc, LF_NetworkEventFunc)` */
    val LF_Set_Network_Event: MethodHandle =
        resolve(
            "LF_Set_Network_Event",
            FunctionDescriptor.ofVoid(NativeTypes.POINTER, NativeTypes.POINTER)
        )

    // ------------------------------------------------------------------
    // Shutdown (1)
    // ------------------------------------------------------------------

    /** `void LF_Shutdown(void)` - idempotent full reset of the framework. */
    val LF_Shutdown: MethodHandle =
        resolve("LF_Shutdown", FunctionDescriptor.ofVoid())

    /**
     * Every export name, in the order they appear in the `exports` clause of
     * `LingoFuse.lpr`. Used by `check_env` to prove that the deployed library
     * matches the binding without calling anything.
     */
    val ALL_SYMBOL_NAMES: List<String> = listOf(
        // data handles
        "LF_CreateData", "LF_CreateData_Permanent", "LF_FreeData", "LF_GetBuffer",
        "LF_WriteBuffer", "LF_ReadBuffer", "LF_GetPos", "LF_SetPos", "LF_GetSize", "LF_SetSize",
        "LF_Get_P2P_UID", "LF_Get_P2P_Name",
        // application handles
        "LF_CreateApp", "LF_FreeApp", "LF_Generate_AppName", "LF_Get_AppName", "LF_BindApp",
        // registration, app-bound
        "LF_RegisterCall", "LF_RegisterNotify", "LF_Unregister",
        // registration, process-wide P2P
        "LF_Register_P2P_Call", "LF_Register_P2P_Notify", "LF_Unregister_P2P",
        // local execution
        "LF_LocalCall", "LF_LocalNotify",
        // network preparation
        "LF_ResetPrepare", "LF_PrepareService", "LF_PrepareClient", "LF_PrepareDone",
        "LF_ExitMainThread",
        // app-name invocation
        "LF_Call", "LF_Async_Call", "LF_Async_Sequenced_Call", "LF_Notify", "LF_Sequenced_Notify",
        // UID invocation
        "LF_UID_Call", "LF_UID_Async_Call", "LF_UID_Async_Sequenced_Call",
        "LF_UID_Notify", "LF_UID_Sequenced_Notify",
        // P2P-name invocation
        "LF_P2PNAME_Call", "LF_P2PNAME_Async_Call", "LF_P2PNAME_Async_Sequenced_Call",
        "LF_P2PNAME_Notify", "LF_P2PNAME_Sequenced_Notify",
        // queries
        "LF_CheckMainThread", "LF_CheckApp", "LF_CheckApi", "LF_Check_UID", "LF_Check_UID_Api",
        "LF_Check_P2PNAME", "LF_Check_P2PNAME_Api",
        // options
        "LF_SetOption", "LF_GetOption",
        // status
        "LF_GetStatusCount", "LF_GetStatus", "LF_PostStatus",
        // network events
        "LF_Set_Network_Event",
        // shutdown
        "LF_Shutdown"
    )

    /**
     * Resolves every symbol name individually and returns the ones the loaded
     * library does not export. An empty list means the library matches.
     */
    fun missingSymbols(): List<String> =
        ALL_SYMBOL_NAMES.filter { LibraryLoader.lookup.find(it).isEmpty }
}
