// -----------------------------------------------------------------------------
// LingoFuse.fs -- F# (.NET) binding for LingoFuse.
//
// Talks to LingoFuse64.dll through the flat C bridge (`lf_bridge.c`), compiled
// to `lf_bridge.dll` by build.ps1 and loaded from the application directory.
// Mirrors the V binding surface: DataHandle, AppHandle, Framework, typed
// little-endian wire helpers and a cooperative event pump.
// -----------------------------------------------------------------------------
module LingoFuse

open System
open System.Collections.Generic
open System.Runtime.InteropServices
open System.Text

module Native =
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_load(byte[] path)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_loaded()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_last_error()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_version()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_free(nativeint p)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_unload()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int64 lfx_now_ms()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_sleep_ms(int ms)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_poll(nativeint ev, int timeoutMs)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_event_reply(int eventId)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_event_release(int eventId)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_events_clear()

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_data_create(byte[] name)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_data_create_permanent(byte[] name)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_data_free(nativeint h)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_data_buffer(nativeint h)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int64 lfx_data_write(nativeint h, byte[] buf, int64 size)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int64 lfx_data_read(nativeint h, byte[] buf, int64 size)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int64 lfx_data_pos(nativeint h)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_data_setpos(nativeint h, int64 pos)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int64 lfx_data_size(nativeint h)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_data_setsize(nativeint h, int64 size)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_data_p2p_uid(nativeint h, byte[] out32)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_data_p2p_name(nativeint h, byte[] buf, int cap)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_i8(nativeint h, int v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_u8(nativeint h, uint32 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_i16(nativeint h, int v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_u16(nativeint h, uint32 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_i32(nativeint h, int v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_u32(nativeint h, uint32 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_i64(nativeint h, int64 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_u64(nativeint h, uint64 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_f32(nativeint h, float32 v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_f64(nativeint h, double v)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_string(nativeint h, byte[] utf8z)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_bytes_z(nativeint h, byte[] data, int len)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_write_uid(nativeint h, byte[] uid32)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_i8(nativeint h, int& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_u8(nativeint h, uint32& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_i16(nativeint h, int& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_u16(nativeint h, uint32& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_i32(nativeint h, int& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_u32(nativeint h, uint32& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_i64(nativeint h, int64& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_u64(nativeint h, uint64& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_f32(nativeint h, float32& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_f64(nativeint h, double& out)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_bytes_z(nativeint h, byte[] buf, int cap)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_read_uid(nativeint h, byte[] out32)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_read_string_alloc(nativeint h)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_app_create(byte[] name, byte[] desc)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_app_free(nativeint app)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_app_name(nativeint app, byte[] buf, int cap)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_generate_app_name(byte[] buf, int cap)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_bind_app(nativeint app)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_register_call(nativeint app, int handlerId, byte[] method, byte[] desc)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_register_notify(nativeint app, int handlerId, byte[] method, byte[] desc)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_unregister(nativeint app, byte[] method)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_register_p2p_call(int handlerId, byte[] method, byte[] desc)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_register_p2p_notify(int handlerId, byte[] method, byte[] desc)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_unregister_p2p(byte[] method)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_reset_prepare()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_prepare_service(byte[] listen, byte[] physics)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_prepare_client(byte[] physics, nativeint app)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_prepare_done()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_exit_main_thread()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_main_thread()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_shutdown()

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_call(byte[] app, nativeint param, uint64 timeoutMs)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_async_call(byte[] app, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_async_sequenced_call(byte[] app, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_notify(byte[] app, nativeint param)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_sequenced_notify(byte[] app, nativeint param)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_uid_call(byte[] uid, nativeint param, uint64 timeoutMs)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_uid_async_call(byte[] uid, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_uid_async_sequenced_call(byte[] uid, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_uid_notify(byte[] uid, nativeint param)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_uid_sequenced_notify(byte[] uid, nativeint param)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern nativeint lfx_p2pname_call(byte[] name, nativeint param, uint64 timeoutMs)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_p2pname_async_call(byte[] name, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_p2pname_async_sequenced_call(byte[] name, nativeint param, int tag)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_p2pname_notify(byte[] name, nativeint param)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_p2pname_sequenced_notify(byte[] name, nativeint param)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_app(byte[] name)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_api(byte[] app, byte[] api)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_uid(byte[] uid)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_uid_api(byte[] uid, byte[] api)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_p2pname(byte[] name)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_check_p2pname_api(byte[] name, byte[] api)

    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_set_option(byte[] option, byte[] value)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_get_option(byte[] option, byte[] buf, int cap)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_status_count()
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern int lfx_get_status(byte[] buf, int cap)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_post_status(byte[] status)
    [<DllImport("lf_bridge.dll", CallingConvention = CallingConvention.Cdecl)>]
    extern void lfx_set_network_event(int enable)

let utz (s: string) : byte[] =
    if isNull s then null
    else Encoding.UTF8.GetBytes(s + "\u0000")

let private fromBufZ (buf: byte[]) : string =
    let idx = Array.IndexOf(buf, 0uy)
    let n = if idx < 0 then buf.Length else idx
    Encoding.UTF8.GetString(buf, 0, n)

let private ptrToUtf8 (p: nativeint) : string =
    if p = 0n then "" else Marshal.PtrToStringUTF8(p)

let private ptrToAnsi (p: nativeint) : string =
    if p = 0n then "" else (Marshal.PtrToStringAnsi(p) |> string)

// ---- lifecycle ---------------------------------------------------------------

let bridgeVersion () = ptrToUtf8 (Native.lfx_version())
let lastError () = ptrToUtf8 (Native.lfx_last_error())
let loadRuntime (pathOrDir: string) : bool = Native.lfx_load(utz pathOrDir) = 1
let isLoaded () = Native.lfx_loaded() = 1
let unloadRuntime () =
    Native.lfx_events_clear() |> ignore
    Native.lfx_unload()
let nowMs () = Native.lfx_now_ms()
let sleepMs (ms: int) = Native.lfx_sleep_ms ms

// ---- options -----------------------------------------------------------------

let setOption (name: string) (value: string) = Native.lfx_set_option(utz name, utz value)
let getOption (name: string) : string =
    let buf = Array.zeroCreate<byte> 1024
    Native.lfx_get_option(utz name, buf, buf.Length) |> ignore
    fromBufZ buf
let setBoolOption (name: string) (value: bool) = setOption name (if value then "1" else "0")
let getBoolOption (name: string) : bool =
    let v = getOption name
    v.Length > 0 && v <> "0" && v.ToLowerInvariant() <> "false"
let setPassword (v: string) = setOption "password" v
let setQuiet (v: bool) = setBoolOption "Quiet" v
let setOverlapConnection (v: bool) = setBoolOption "Overlap_Connection" v
let setWaitConnectionReadyOk (v: bool) = setBoolOption "Wait_Connection_ReadyOk" v
let setWaitConnectionTimeout (ms: uint64) = setOption "Wait_Connection_Timeout" (ms.ToString())
let setP2pName (v: string) = setOption "LF_P2P_name" v
let applyStandardClientProfile (waitReady: bool) (timeoutMs: uint64) =
    setQuiet true
    setOverlapConnection true
    setWaitConnectionReadyOk waitReady
    setWaitConnectionTimeout timeoutMs

// ---- DataHandle --------------------------------------------------------------

type DataHandle(raw: nativeint, api: string, owned: bool) =
    member _.Raw = raw
    member _.Api = api
    member _.Owned = owned
    member _.IsNil = raw = 0n
    member _.Size = int (Native.lfx_data_size raw)
    member _.Pos = int (Native.lfx_data_pos raw)
    member _.SetPos(pos: int) = Native.lfx_data_setpos(raw, int64 pos)
    member _.SetSize(n: int) = Native.lfx_data_setsize(raw, int64 n)
    member _.Rewind() = Native.lfx_data_setpos(raw, 0L)
    member _.Buffer() = Native.lfx_data_buffer raw
    member _.Close() = if owned && raw <> 0n then Native.lfx_data_free raw

    member _.WriteI8(v: sbyte) = Native.lfx_write_i8(raw, int v) = 1
    member _.WriteU8(v: byte) = Native.lfx_write_u8(raw, uint32 v) = 1
    member _.WriteI16(v: int16) = Native.lfx_write_i16(raw, int v) = 1
    member _.WriteU16(v: uint16) = Native.lfx_write_u16(raw, uint32 v) = 1
    member _.WriteI32(v: int32) = Native.lfx_write_i32(raw, v) = 1
    member _.WriteU32(v: uint32) = Native.lfx_write_u32(raw, v) = 1
    member _.WriteI64(v: int64) = Native.lfx_write_i64(raw, v) = 1
    member _.WriteU64(v: uint64) = Native.lfx_write_u64(raw, v) = 1
    member _.WriteF32(v: float32) = Native.lfx_write_f32(raw, v) = 1
    member _.WriteF64(v: double) = Native.lfx_write_f64(raw, v) = 1
    member _.WriteString(v: string) = Native.lfx_write_string(raw, utz v) = 1
    member _.WriteBytesZ(data: byte[]) = Native.lfx_write_bytes_z(raw, data, data.Length) = 1
    member _.WriteBuffer(data: byte[]) = Native.lfx_data_write(raw, data, int64 data.Length) = int64 data.Length
    member _.ReadBuffer(n: int) : byte[] =
        if n <= 0 then [||]
        else
            let buf = Array.zeroCreate<byte> n
            let got = Native.lfx_data_read(raw, buf, int64 n)
            if got <= 0L then [||] else Array.sub buf 0 (int got)
    member _.WriteUid(uid: byte[]) = Native.lfx_write_uid(raw, uid) = 1

    member _.ReadI8() = let mutable v = 0 in Native.lfx_read_i8(raw, &v) |> ignore; sbyte v
    member _.ReadU8() = let mutable v = 0u in Native.lfx_read_u8(raw, &v) |> ignore; byte v
    member _.ReadI16() = let mutable v = 0 in Native.lfx_read_i16(raw, &v) |> ignore; int16 v
    member _.ReadU16() = let mutable v = 0u in Native.lfx_read_u16(raw, &v) |> ignore; uint16 v
    member _.ReadI32() = let mutable v = 0 in Native.lfx_read_i32(raw, &v) |> ignore; v
    member _.ReadU32() = let mutable v = 0u in Native.lfx_read_u32(raw, &v) |> ignore; v
    member _.ReadI64() = let mutable v = 0L in Native.lfx_read_i64(raw, &v) |> ignore; v
    member _.ReadU64() = let mutable v = 0UL in Native.lfx_read_u64(raw, &v) |> ignore; v
    member _.ReadF32() = let mutable v = 0.0f in Native.lfx_read_f32(raw, &v) |> ignore; v
    member _.ReadF64() = let mutable v = 0.0 in Native.lfx_read_f64(raw, &v) |> ignore; v
    member _.ReadString() =
        let p = Native.lfx_read_string_alloc raw
        if p = 0n then ""
        else
            let s = Marshal.PtrToStringUTF8 p
            Native.lfx_free p
            s
    member _.ReadBytesZ() =
        let rem = (Native.lfx_data_size raw) - (Native.lfx_data_pos raw)
        if rem <= 0L then [||]
        else
            let buf = Array.zeroCreate<byte> (int rem)
            let n = Native.lfx_read_bytes_z(raw, buf, buf.Length)
            if n <= 0 then [||] else buf.[0 .. n - 1]
    member _.ReadUid() =
        let u = Array.zeroCreate<byte> 32
        Native.lfx_read_uid(raw, u) |> ignore
        u
    member _.P2pUid() =
        let u = Array.zeroCreate<byte> 32
        Native.lfx_data_p2p_uid(raw, u) |> ignore
        u
    member _.P2pName() =
        let buf = Array.zeroCreate<byte> 512
        Native.lfx_data_p2p_name(raw, buf, buf.Length) |> ignore
        fromBufZ buf

let newDataHandle (api: string) = DataHandle(Native.lfx_data_create(utz api), api, true)
let newPermanentDataHandle (api: string) = DataHandle(Native.lfx_data_create_permanent(utz api), api, true)
let wrapBorrowed (raw: nativeint) (api: string) = DataHandle(raw, api, false)

// ---- AppHandle ---------------------------------------------------------------

type AppHandle(raw: nativeint, name: string) =
    member _.Raw = raw
    member _.Name = name
    member _.NameFromLib() =
        let buf = Array.zeroCreate<byte> 512
        Native.lfx_app_name(raw, buf, buf.Length) |> ignore
        fromBufZ buf
    member _.BindToClients() = Native.lfx_bind_app raw
    member _.Close() = if raw <> 0n then Native.lfx_app_free raw

// ---- Framework -----------------------------------------------------------------

type CallHandler = DataHandle -> DataHandle -> unit
type NotifyHandler = DataHandle -> unit
type AsyncHandler = int -> DataHandle -> unit
type NetworkHandler = string -> unit

type Framework() =
    let callHandlers = Dictionary<int, CallHandler>()
    let notifyHandlers = Dictionary<int, NotifyHandler>()
    let asyncHandlers = Dictionary<int, AsyncHandler>()
    let callByName = Dictionary<string, int>()
    let notifyByName = Dictionary<string, int>()
    let p2pCallByName = Dictionary<string, int>()
    let p2pNotifyByName = Dictionary<string, int>()
    let mutable onConnect: NetworkHandler option = None
    let mutable onDisconnect: NetworkHandler option = None
    let mutable nextHandlerId = 1

    member private _.AllocHandlerId() =
        let id = nextHandlerId
        nextHandlerId <- nextHandlerId + 1
        id

    member _.NewApp(name: string, desc: string) =
        AppHandle(Native.lfx_app_create(utz name, utz desc), name)

    member _.RegisterCall(app: AppHandle, methodName: string, desc: string, handler: CallHandler) =
        let id = nextHandlerId
        nextHandlerId <- nextHandlerId + 1
        if Native.lfx_register_call(app.Raw, id, utz methodName, utz desc) <> 1 then false
        else
            callHandlers.[id] <- handler
            callByName.[methodName.ToLowerInvariant()] <- id
            true

    member _.RegisterNotify(app: AppHandle, methodName: string, desc: string, handler: NotifyHandler) =
        let id = nextHandlerId
        nextHandlerId <- nextHandlerId + 1
        if Native.lfx_register_notify(app.Raw, id, utz methodName, utz desc) <> 1 then false
        else
            notifyHandlers.[id] <- handler
            notifyByName.[methodName.ToLowerInvariant()] <- id
            true

    member _.RegisterP2pCall(methodName: string, desc: string, handler: CallHandler) =
        let id = nextHandlerId
        nextHandlerId <- nextHandlerId + 1
        if Native.lfx_register_p2p_call(id, utz methodName, utz desc) <> 1 then false
        else
            callHandlers.[id] <- handler
            p2pCallByName.[methodName.ToLowerInvariant()] <- id
            true

    member _.RegisterP2pNotify(methodName: string, desc: string, handler: NotifyHandler) =
        let id = nextHandlerId
        nextHandlerId <- nextHandlerId + 1
        if Native.lfx_register_p2p_notify(id, utz methodName, utz desc) <> 1 then false
        else
            notifyHandlers.[id] <- handler
            p2pNotifyByName.[methodName.ToLowerInvariant()] <- id
            true

    member _.Unregister(app: AppHandle, methodName: string) =
        Native.lfx_unregister(app.Raw, utz methodName) = 1
    member _.UnregisterP2p(methodName: string) =
        Native.lfx_unregister_p2p(utz methodName) = 1

    member _.SetNetworkHandlers(conn: NetworkHandler option, disc: NetworkHandler option) =
        onConnect <- conn
        onDisconnect <- disc
        Native.lfx_set_network_event 1

    member _.LocalCall(app: AppHandle, param: DataHandle) : DataHandle =
        let _ = app
        let out = newDataHandle param.Api
        match callByName.TryGetValue(param.Api.ToLowerInvariant()) with
        | true, id ->
            match callHandlers.TryGetValue(id) with
            | true, h ->
                h param (wrapBorrowed out.Raw param.Api)
                out.SetPos 0
            | _ -> ()
        | _ -> ()
        out

    member _.LocalNotify(app: AppHandle, param: DataHandle) =
        let _ = app
        match notifyByName.TryGetValue(param.Api.ToLowerInvariant()) with
        | true, id ->
            match notifyHandlers.TryGetValue(id) with
            | true, h -> h param
            | _ -> ()
        | _ -> ()

    member _.PumpOnce(timeoutMs: int) : bool =
        let mem = Marshal.AllocHGlobal 512
        try
            for i in 0 .. 127 do Marshal.WriteInt32(mem, i * 4, 0)
            if Native.lfx_poll(mem, timeoutMs) <> 1 then false
            else
                let kind = Marshal.ReadInt32(mem, 0)
                let handler = Marshal.ReadInt32(mem, 4)
                let eventId = Marshal.ReadInt32(mem, 8)
                let status = Marshal.ReadInt32(mem, 12)
                let input = Marshal.ReadIntPtr(mem, 16)
                let output = Marshal.ReadIntPtr(mem, 24)
                match kind with
                | 1 ->
                    match callHandlers.TryGetValue(handler) with
                    | true, h -> h (wrapBorrowed input "") (wrapBorrowed output "")
                    | _ -> ()
                    Native.lfx_event_reply eventId |> ignore
                | 2 ->
                    match notifyHandlers.TryGetValue(handler) with
                    | true, h -> h (wrapBorrowed input "")
                    | _ -> ()
                    Native.lfx_event_release eventId |> ignore
                | 3 ->
                    match asyncHandlers.TryGetValue(handler) with
                    | true, h ->
                        if status <> 0 then h handler (wrapBorrowed input "") else h handler (wrapBorrowed 0n "")
                    | _ -> ()
                    Native.lfx_event_release eventId |> ignore
                | 4 | 5 ->
                    let addr = ptrToAnsi (mem + nativeint 40)
                    if kind = 4 then
                        match onConnect with Some h -> h addr | None -> ()
                    else
                        match onDisconnect with Some h -> h addr | None -> ()
                    Native.lfx_event_release eventId |> ignore
                | _ -> Native.lfx_event_release eventId |> ignore
                true
        finally
            Marshal.FreeHGlobal mem

    member this.PumpFor(seconds: float) =
        let endAt = nowMs () + int64 (seconds * 1000.0)
        while nowMs () < endAt do
            this.PumpOnce 50 |> ignore

    member this.PumpUntil(timeoutMs: int64, pred: unit -> bool) : bool =
        let endAt = nowMs () + timeoutMs
        let mutable res = false
        let mutable go = true
        while go do
            if pred () then res <- true; go <- false
            elif nowMs () >= endAt then res <- pred (); go <- false
            else this.PumpOnce 50 |> ignore
        res

    member _.SendAsync(appName: string, param: DataHandle, tag: int, handler: AsyncHandler) =
        asyncHandlers.[tag] <- handler
        Native.lfx_async_call(utz appName, param.Raw, tag)
    member _.SendAsyncSequenced(appName: string, param: DataHandle, tag: int, handler: AsyncHandler) =
        asyncHandlers.[tag] <- handler
        Native.lfx_async_sequenced_call(utz appName, param.Raw, tag)
    member _.SendUidAsync(uid: byte[], param: DataHandle, tag: int, handler: AsyncHandler) =
        if uid.Length < 32 then 0
        else
            asyncHandlers.[tag] <- handler
            Native.lfx_uid_async_call(uid, param.Raw, tag)
    member _.SendUidAsyncSequenced(uid: byte[], param: DataHandle, tag: int, handler: AsyncHandler) =
        if uid.Length < 32 then 0
        else
            asyncHandlers.[tag] <- handler
            Native.lfx_uid_async_sequenced_call(uid, param.Raw, tag)
    member _.SendP2pNameAsync(name: string, param: DataHandle, tag: int, handler: AsyncHandler) =
        asyncHandlers.[tag] <- handler
        Native.lfx_p2pname_async_call(utz name, param.Raw, tag)
    member _.SendP2pNameAsyncSequenced(name: string, param: DataHandle, tag: int, handler: AsyncHandler) =
        asyncHandlers.[tag] <- handler
        Native.lfx_p2pname_async_sequenced_call(utz name, param.Raw, tag)

// ---- framework-level operations ------------------------------------------------

let resetPrepare () = Native.lfx_reset_prepare()
let prepareService (listenAddr: string) (physicsAddr: string) =
    Native.lfx_prepare_service(utz listenAddr, utz physicsAddr)
let prepareClient (physicsAddr: string) (app: AppHandle) =
    Native.lfx_prepare_client(utz physicsAddr, app.Raw)
let prepareClientNoApp (physicsAddr: string) =
    Native.lfx_prepare_client(utz physicsAddr, 0n)
let prepareDone () = Native.lfx_prepare_done() = 1
let mainThreadActive () = Native.lfx_check_main_thread() = 1
let exitMainThread () = Native.lfx_exit_main_thread()
let shutdown () = Native.lfx_shutdown()

let generateAppName () =
    let buf = Array.zeroCreate<byte> 512
    Native.lfx_generate_app_name(buf, buf.Length) |> ignore
    fromBufZ buf

let checkApp (name: string) = Native.lfx_check_app(utz name) = 1
let checkApi (app: string) (api: string) = Native.lfx_check_api(utz app, utz api) = 1
let checkUid (uid: byte[]) = Native.lfx_check_uid(uid) = 1
let checkUidApi (uid: byte[]) (api: string) = Native.lfx_check_uid_api(uid, utz api) = 1
let checkP2pName (name: string) = Native.lfx_check_p2pname(utz name) = 1
let checkP2pNameApi (name: string) (api: string) = Native.lfx_check_p2pname_api(utz name, utz api) = 1

let waitForApi (app: string) (api: string) (timeoutMs: int) =
    let endAt = nowMs () + int64 timeoutMs
    let mutable ok = false
    let mutable go = true
    while go do
        if checkApi app api then ok <- true; go <- false
        elif nowMs () >= endAt then go <- false
        else sleepMs 100
    ok

let call (appName: string) (param: DataHandle) (timeoutMs: uint64) : DataHandle =
    DataHandle(Native.lfx_call(utz appName, param.Raw, timeoutMs), param.Api, true)
let notify (appName: string) (param: DataHandle) = Native.lfx_notify(utz appName, param.Raw)
let sequencedNotify (appName: string) (param: DataHandle) = Native.lfx_sequenced_notify(utz appName, param.Raw)
let uidCall (uid: byte[]) (param: DataHandle) (timeoutMs: uint64) : DataHandle =
    DataHandle(Native.lfx_uid_call(uid, param.Raw, timeoutMs), param.Api, true)
let uidNotify (uid: byte[]) (param: DataHandle) = Native.lfx_uid_notify(uid, param.Raw)
let uidSequencedNotify (uid: byte[]) (param: DataHandle) = Native.lfx_uid_sequenced_notify(uid, param.Raw)
let p2pNameCall (name: string) (param: DataHandle) (timeoutMs: uint64) : DataHandle =
    DataHandle(Native.lfx_p2pname_call(utz name, param.Raw, timeoutMs), param.Api, true)
let p2pNameNotify (name: string) (param: DataHandle) = Native.lfx_p2pname_notify(utz name, param.Raw)
let p2pNameSequencedNotify (name: string) (param: DataHandle) = Native.lfx_p2pname_sequenced_notify(utz name, param.Raw)

let statusCount () = Native.lfx_status_count()
let postStatus (msg: string) = Native.lfx_post_status(utz msg)
let getStatus () =
    let buf = Array.zeroCreate<byte> 1024
    Native.lfx_get_status(buf, buf.Length) |> ignore
    fromBufZ buf