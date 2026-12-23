import LingoFuse.Binding

open LingoFuse

def argVal (args : List String) (key : String) (fb : String) : String :=
  let pfx := "--" ++ key ++ ":"
  match args.find? (fun a => a.startsWith pfx) with
  | some a => (a.drop pfx.length).toString
  | none => fb

def main (args : List String) : IO Unit := do
  let endpoint := argVal args "endpoint" "ipc:cross"
  let appNameArg := argVal args "app" "demo"
  let rt ← IO.getEnv "LF_RUNTIME"
  let runtime := argVal args "runtime" (rt.getD "")
  if !(← loadRuntime runtime) then
    IO.eprintln s!"[FATAL] cannot load LingoFuse runtime: {← lastError}"
    IO.Process.exit 2
  IO.println "=== Cross Call (Client, Lean 4) ==="
  setQuiet true
  setOverlapConnection true
  setWaitConnectionReadyOk true
  setWaitConnectionTimeout 15000
  resetPrepare
  let st ← IO.mkRef ((0 : Nat), (0 : Nat))
  let check (cond : Bool) (name : String) : IO Unit := do
    if cond then
      IO.println s!"[PASS] {name}"
      st.modify fun (p, f) => (p + 1, f)
    else
      IO.println s!"[FAIL] {name}"
      st.modify fun (p, f) => (p, f + 1)
  let fw ← newFramework
  check ((← prepareClientNoApp endpoint) >= 0) "prepare_client accepted endpoint"
  check ((← prepareDone) || (← mainThreadActive)) "prepare_done started the framework"
  check (← mainThreadActive) "simulated main thread is running"
  check (← waitForApi appNameArg "add" 20000) "wait_for_api saw app.add"
  check (← checkApp appNameArg) "check_app reports the application"
  check (← checkApi appNameArg "add") "check_api reports the API"

  let mut okCount := 0
  for i in [1:21] do
    let p ← newData "add"
    let _ ← writeI32 p (Int32.ofNat i)
    let _ ← writeI32 p (Int32.ofNat (i * 10))
    let r ← call appNameArg p 5000
    let sz ← size r
    let v ← readI32 r
    if sz == 4 && v == some (Int32.ofNat (i + i * 10)) then okCount := okCount + 1
    destroy r; destroy p
  check (okCount == 20) "20/20 add requests returned the right sum"

  let s := "端到端-中文-ok"
  let p ← newData "inv_seri"
  let _ ← writeU8 p 0xFE
  let _ ← writeU16 p 0xABCD
  let _ ← writeU32 p 0xDEADBEEF
  let _ ← writeU64 p 0x0123456789ABCDEF
  let _ ← writeString p s
  let _ ← writeF32Bits p 0x40300000
  let r ← call appNameArg p 5000
  check ((← size r) > 0) "inv_seri returned a payload"
  if (← size r) > 0 then
    let fv ← readF32Bits r
    let sv ← readString r
    let uv ← readU64 r
    let cv ← readU32 r
    let wv ← readU16 r
    let bv ← readU8 r
    check (fv == some 0x40300000) "inv_seri: float32 preserved"
    check (sv == some s) "inv_seri: UTF-8 string preserved"
    check (uv == some 0x0123456789ABCDEF) "inv_seri: uint64 preserved"
    check (cv == some 0xDEADBEEF) "inv_seri: uint32 preserved"
    check (wv == some 0xABCD) "inv_seri: uint16 preserved"
    check (bv == some 0xFE) "inv_seri: uint8 preserved"
  destroy r; destroy p

  let pa ← newData "add"
  let _ ← writeI32 pa 100
  let _ ← writeI32 pa 23
  let astate ← IO.mkRef false
  let ah : AsyncHandler := fun tag res ok => do
    if tag == 77 && ok then
      match res with
      | some h =>
          if (← size h) == 4 && (← readI32 h) == some 123 then astate.set true
      | none => pure ()
  let submitted ← asyncCall fw appNameArg pa 77 ah
  check submitted "async call submitted"
  if submitted then
    let deadline := (← nowMs) + 5000
    let mut done := false
    while !done do
      let _ ← pumpOnce fw 50
      if (← astate.get) || (← nowMs) >= deadline then done := true
  check (← astate.get) "async add(100, 23) == 123 delivered via event queue"
  destroy pa

  let pu ← newData "add"
  let _ ← writeI32 pu 1
  let _ ← writeI32 pu 2
  let ru ← call "NoSuchApplication_XYZ" pu 800
  check ((← size ru) == 0) "call to unknown app returns an empty handle"
  destroy ru; destroy pu

  exitMainThread
  shutdown
  let (pass, fail) ← st.get
  IO.println s!"[RESULT] passed={pass} failed={fail}"
  if fail > 0 then IO.Process.exit 1 else pure ()