module TestUnit

open System
open LingoFuse

let mutable passed = 0
let mutable failed = 0

let check (cond: bool) (name: string) =
    if cond then
        printfn "[PASS] %s" name
        passed <- passed + 1
    else
        printfn "[FAIL] %s" name
        failed <- failed + 1

[<EntryPoint>]
let main _ =
    let runtime = Environment.GetEnvironmentVariable("LF_RUNTIME")
    printfn "=== LingoFuse F# binding -- unit tests ==="

    check (loadRuntime runtime) (sprintf "runtime loads (%s)" (lastError ()))
    check (bridgeVersion().Length > 0) "bridge version reported"
    check (isLoaded ()) "is_loaded is true"

    // --- typed data handle round trip ----------------------------------------
    let h = newDataHandle "types"
    check (h.WriteI8(-8y)) "write i8"
    check (h.WriteU8(0xFEuy)) "write u8"
    check (h.WriteI16(-12345s)) "write i16"
    check (h.WriteU16(0xABCDus)) "write u16"
    check (h.WriteI32(-123456789)) "write i32"
    check (h.WriteU32(0xDEADBEEFu)) "write u32"
    check (h.WriteI64(-123456789012345L)) "write i64"
    check (h.WriteU64(0x0123456789ABCDEFUL)) "write u64"
    check (h.WriteF32(2.75f)) "write f32"
    check (h.WriteF64(3.141592653589793)) "write f64"
    let text = "hello-中文-lf"
    check (h.WriteString(text)) "write string"
    let uid = Array.init 32 (fun i -> byte (i + 1))
    check (h.WriteUid(uid)) "write uid"
    let expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + System.Text.Encoding.UTF8.GetByteCount(text) + 1 + 32
    check (h.Size = expected) (sprintf "payload size is exactly %d bytes (got %d)" expected h.Size)
    check (h.Pos = expected) "position advanced to the end"
    h.SetPos 0
    check (h.ReadI8() = -8y) "read i8"
    check (h.ReadU8() = 0xFEuy) "read u8"
    check (h.ReadI16() = -12345s) "read i16"
    check (h.ReadU16() = 0xABCDus) "read u16"
    check (h.ReadI32() = -123456789) "read i32"
    check (h.ReadU32() = 0xDEADBEEFu) "read u32"
    check (h.ReadI64() = -123456789012345L) "read i64"
    check (h.ReadU64() = 0x0123456789ABCDEFUL) "read u64"
    check (h.ReadF32() = 2.75f) "read f32"
    check (h.ReadF64() = 3.141592653589793) "read f64"
    check (h.ReadString() = text) "read string (UTF-8 preserved)"
    let back = h.ReadUid()
    check (back.Length = 32 && Array.forall2 (=) back uid) "read uid"
    check (h.Pos = expected) "cursor at the end after reads"
    h.Close()

    // --- wire format corner cases --------------------------------------------
    let he = newDataHandle "empty"
    check (he.WriteString("")) "write empty string"
    check (he.Size = 1) "empty string is a single NUL byte"
    he.SetPos 0
    check (he.ReadString() = "") "read empty string"
    he.Close()

    let hn = newDataHandle "nul"
    check (hn.WriteBytesZ([| 0x4Auy; 0x53uy; 0x4Fuy; 0x4Euy |])) "write 4 non-NUL bytes"
    hn.SetSize 4
    hn.SetPos 0
    let s = hn.ReadString()
    check (s = "JSON") (sprintf "fault tolerant read without NUL returns remaining bytes (%s)" s)
    check (hn.Pos = 5) "cursor moved to size + 1"
    hn.Close()

    let hs = newDataHandle "seq"
    hs.WriteString "first" |> ignore
    hs.WriteString "second" |> ignore
    hs.SetPos 0
    check (hs.ReadString() = "first") "first of two strings"
    check (hs.ReadString() = "second") "second of two strings"
    hs.Close()

    let hp = newPermanentDataHandle "perm"
    hp.WriteI32 42 |> ignore
    hp.SetPos 0
    check (hp.ReadI32() = 42) "permanent handle round trip"
    hp.Close()

    let hs2 = newDataHandle "side"
    check (hs2.P2pUid() |> Array.forall ((=) 0uy)) "p2p_uid on a non-input handle is zero-filled"
    check (hs2.P2pName() = "") "p2p_name on a non-input handle is empty"
    hs2.Close()

    // --- app handle, registration, local dispatch -----------------------------
    let fw = Framework()
    let app = fw.NewApp("fsharp_unit_app", "F# unit test app")
    check (app.Raw <> 0n) "app handle created"
    check (app.NameFromLib() = "fsharp_unit_app") "app name read back"
    check (fw.RegisterCall(app, "add", "a+b", fun inp out ->
        let a = inp.ReadI32()
        let b = inp.ReadI32()
        out.WriteI32(a + b) |> ignore)) "register call add"
    check (not (fw.RegisterCall(app, "add", "duplicate", fun _ _ -> ()))) "duplicate registration rejected"

    let notifyValue = ref 0
    check (fw.RegisterNotify(app, "ping", "one-way", fun inp -> notifyValue := inp.ReadI32())) "register notify ping"

    let p = newDataHandle "add"
    p.WriteI32 5 |> ignore
    p.WriteI32 7 |> ignore
    p.SetPos 0
    let r = fw.LocalCall(app, p)
    check (r.Size = 4 && r.ReadI32() = 12) "local_call add(5, 7) == 12"
    r.Close()
    p.Close()

    let n = newDataHandle "ping"
    n.WriteI32 99 |> ignore
    n.SetPos 0
    fw.LocalNotify(app, n)
    check (notifyValue.Value = 99) "local_notify delivered value 99"
    n.Close()

    let p2 = newDataHandle "ADD"
    p2.WriteI32 1 |> ignore
    p2.WriteI32 2 |> ignore
    p2.SetPos 0
    let r2 = fw.LocalCall(app, p2)
    check (r2.ReadI32() = 3) "local_call is case-insensitive on API name"
    r2.Close()
    p2.Close()

    check (fw.Unregister(app, "ping")) "unregister ping succeeds"
    check (fw.RegisterP2pCall("fsharp_p2p_probe", "p2p probe", fun _ out -> out.WriteI32 7 |> ignore)) "register_p2p_call accepted"
    check (fw.UnregisterP2p("fsharp_p2p_probe")) "unregister_p2p succeeds"

    // --- options ---------------------------------------------------------------
    setQuiet true
    check (getBoolOption "Quiet") "Quiet option round trip (true)"
    setOverlapConnection true
    check (getBoolOption "Overlap_Connection") "Overlap_Connection option round trip"
    setWaitConnectionTimeout 12345UL
    check (getOption "Wait_Connection_Timeout" = "12345") "Wait_Connection_Timeout option round trip"
    setP2pName "fsharp-unit-p2p"
    check (getOption "LF_P2P_name" = "fsharp-unit-p2p") "LF_P2P_name option round trip"

    // --- queries on an unprepared process --------------------------------------
    check (not (checkApp "definitely_not_there")) "check_app false for unknown app"
    check (not (waitForApi "definitely_not_there" "add" 300)) "wait_for_api times out on unknown app"
    check (not (checkUid(Array.zeroCreate<byte> 32))) "check_uid false for null uid"

    app.Close()
    shutdown ()

    printfn "[RESULT] passed=%d failed=%d" passed failed
    if failed > 0 then 1 else 0