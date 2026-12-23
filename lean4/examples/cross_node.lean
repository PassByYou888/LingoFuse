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
  let seconds := (argVal args "seconds" "0").toNat!
  let verbose := argVal args "verbose" "1" != "0"
  let rt ← IO.getEnv "LF_RUNTIME"
  let runtime := argVal args "runtime" (rt.getD "")
  if !(← loadRuntime runtime) then
    IO.eprintln s!"[FATAL] cannot load LingoFuse runtime: {← lastError}"
    IO.Process.exit 2
  IO.println "=== Cross Node (Worker, Lean 4) ==="
  setQuiet true
  setOverlapConnection true
  setWaitConnectionReadyOk false
  setWaitConnectionTimeout 15000
  resetPrepare
  let fw ← newFramework
  let app ← newApp fw appNameArg "Lean 4 worker node"
  let addH : CallHandler := fun inp out => do
    let a := (← readI32 inp).getD 0
    let b := (← readI32 inp).getD 0
    let _ ← writeI32 out (a + b)
    if verbose then IO.println s!"[Node] add({a}, {b}) = {a + b}"
  let invH : CallHandler := fun inp out => do
    let b := (← readU8 inp).getD 0
    let w := (← readU16 inp).getD 0
    let c := (← readU32 inp).getD 0
    let uv := (← readU64 inp).getD 0
    let s := (← readString inp).getD ""
    let fbits := (← readF32Bits inp).getD 0
    if verbose then IO.println s!"[Node] inv_seri received u8={b} u16={w} u32={c} u64={uv} str={s} f32bits={fbits}"
    let _ ← writeF32Bits out fbits
    let _ ← writeString out s
    let _ ← writeU64 out uv
    let _ ← writeU32 out c
    let _ ← writeU16 out w
    let _ ← writeU8 out b
    pure ()
  if !(← registerCall fw app "add" "add(int32 a, int32 b) -> int32" addH) then
    IO.eprintln "[FATAL] registerCall add failed"; IO.Process.exit 1
  if !(← registerCall fw app "inv_seri" "inv_seri() -> reversed typed sequence" invH) then
    IO.eprintln "[FATAL] registerCall inv_seri failed"; IO.Process.exit 1
  let rc ← prepareClient endpoint app
  if rc < 0 then
    IO.eprintln s!"[FATAL] prepareClient rejected {endpoint}"; IO.Process.exit 1
  if !(← prepareDone) && !(← mainThreadActive) then
    IO.eprintln "[FATAL] prepareDone failed"; IO.Process.exit 1
  IO.println s!"[Node] registered 'add' and 'inv_seri' under application '{appNameArg}'"
  IO.println s!"[Node] online on {endpoint}"
  if seconds > 0 then
    pumpFor fw seconds
  else
    while (← mainThreadActive) do
      let _ ← pumpOnce fw 100
      pure ()
  IO.println "[Node] shutting down..."
  exitMainThread
  closeApp app
  shutdown
  IO.println "[Node] bye."