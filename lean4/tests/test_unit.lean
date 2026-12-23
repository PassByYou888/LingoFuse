import LingoFuse.Binding

open LingoFuse

def check (st : IO.Ref (Nat × Nat)) (cond : Bool) (name : String) : IO Unit := do
  if cond then
    IO.println s!"[PASS] {name}"
    st.modify fun (p, f) => (p + 1, f)
  else
    IO.println s!"[FAIL] {name}"
    st.modify fun (p, f) => (p, f + 1)

def looksLike (o : Option α) : Bool := o.isSome

def main : IO Unit := do
  IO.println "=== LingoFuse Lean 4 binding -- unit tests ==="
  let st ← IO.mkRef ((0 : Nat), (0 : Nat))
  let env ← IO.getEnv "LF_RUNTIME"
  let rt := env.getD ""
  let loaded ← loadRuntime rt
  check st loaded "runtime loads"
  if !loaded then
    IO.println s!"[RESULT] passed=0 failed=1"
    return
  let ver ← bridgeVersion
  check st (ver.length > 0) "bridge version reported"
  check st (← isLoaded) "isLoaded is true"

  -- typed round trip
  let h ← newData "types"
  let _ ← writeI8 h (-8)
  let _ ← writeU8 h 0xFE
  let _ ← writeI16 h (-12345)
  let _ ← writeU16 h 0xABCD
  let _ ← writeI32 h (-123456789)
  let _ ← writeU32 h 0xDEADBEEF
  let _ ← writeI64 h (-123456789012345)
  let _ ← writeU64 h 0x0123456789ABCDEF
  let _ ← writeF32Bits h 0x40300000      -- 2.75f
  let _ ← writeF64Bits h 0x400921FB54442D18 -- pi
  let text := "hello-中文-lf"
  let _ ← writeString h text
  let expected : Int64 := 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + Int64.ofNat text.toUTF8.size + 1
  let sz ← size h
  check st (sz == expected) "payload size matches byte count"
  setPos h 0
  let v8 ← readI8 h
  check st (v8 == some (-8)) "read i8"
  let u8 ← readU8 h
  check st (u8 == some 0xFE) "read u8"
  let v16 ← readI16 h
  check st (v16 == some (-12345)) "read i16"
  let u16 ← readU16 h
  check st (u16 == some 0xABCD) "read u16"
  let v32 ← readI32 h
  check st (v32 == some (-123456789)) "read i32"
  let u32 ← readU32 h
  check st (u32 == some 0xDEADBEEF) "read u32"
  let v64 ← readI64 h
  check st (v64 == some (-123456789012345)) "read i64"
  let u64 ← readU64 h
  check st (u64 == some 0x0123456789ABCDEF) "read u64"
  let f32 ← readF32Bits h
  check st (f32 == some 0x40300000) "read f32 bits (2.75)"
  let f64 ← readF64Bits h
  check st (f64 == some 0x400921FB54442D18) "read f64 bits (pi)"
  let rstr ← readString h
  check st (rstr == some text) "read string (UTF-8 preserved)"
  let p ← pos h
  check st (p == expected) "cursor at the end after reads"
  destroy h

  -- empty string is a single NUL byte
  let e ← newData "empty"
  let _ ← writeString e ""
  check st ((← size e) == 1) "empty string is a single NUL byte"
  setPos e 0
  let es ← readString e
  check st (es == some "") "read empty string"
  destroy e

  -- app, registration, local dispatch
  let fw ← newFramework
  let app ← newApp fw "lean_unit_app" "Lean unit test app"
  check st (app != 0) "app handle created"
  let an ← appName app
  check st (an == "lean_unit_app") "app name read back"
  let addH : CallHandler := fun inp out => do
    let a := (← readI32 inp).getD 0
    let b := (← readI32 inp).getD 0
    let _ ← writeI32 out (a + b)
    pure ()
  check st (← registerCall fw app "add" "a+b" addH) "register call add"
  check st (!(← registerCall fw app "add" "dup" addH)) "duplicate registration rejected"
  let nstate ← IO.mkRef (0 : Int32)
  let pingH : NotifyHandler := fun inp => do
    nstate.set ((← readI32 inp).getD 0)
  check st (← registerNotify fw app "ping" "one-way" pingH) "register notify ping"
  let p1 ← newData "add"
  let _ ← writeI32 p1 5
  let _ ← writeI32 p1 7
  setPos p1 0
  let r1 ← localCall fw app p1 "add"
  check st ((← size r1) == 4 && (← readI32 r1) == some 12) "local_call add(5, 7) == 12"
  destroy r1; destroy p1
  let n1 ← newData "ping"
  let _ ← writeI32 n1 99
  setPos n1 0
  localNotify fw n1 "ping"
  check st ((← nstate.get) == 99) "local_notify delivered value 99"
  destroy n1
  let p2 ← newData "ADD"
  let _ ← writeI32 p2 1
  let _ ← writeI32 p2 2
  setPos p2 0
  let r2 ← localCall fw app p2 "ADD"
  check st ((← readI32 r2) == some 3) "local_call is case-insensitive on API name"
  destroy r2; destroy p2
  check st (← unregister app "ping") "unregister ping succeeds"
  let p2pH : CallHandler := fun _ out => do let _ ← writeI32 out 7; pure ()
  check st (← registerP2PCall fw "lean_p2p_probe" "p2p probe" p2pH) "registerP2PCall accepted"
  check st (← unregisterP2P "lean_p2p_probe") "unregisterP2P succeeds"

  -- options
  setQuiet true
  check st (← getBoolOption "Quiet") "Quiet option round trip (true)"
  setOverlapConnection true
  check st (← getBoolOption "Overlap_Connection") "Overlap_Connection option round trip"
  setWaitConnectionTimeout 12345
  let wt ← getOption "Wait_Connection_Timeout"
  check st (wt == "12345") "Wait_Connection_Timeout option round trip"
  setP2PName "lean-unit-p2p"
  let pn ← getOption "LF_P2P_name"
  check st (pn == "lean-unit-p2p") "LF_P2P_name option round trip"

  -- queries on an unprepared process
  check st (!(← checkApp "definitely_not_there")) "checkApp false for unknown app"
  check st (!(← waitForApi "definitely_not_there" "add" 300)) "waitForApi times out on unknown app"

  closeApp app
  shutdown
  let (pass, fail) ← st.get
  IO.println s!"[RESULT] passed={pass} failed={fail}"
  if fail > 0 then IO.Process.exit 1 else pure ()