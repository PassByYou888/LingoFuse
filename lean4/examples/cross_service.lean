import LingoFuse.Binding

open LingoFuse

def argVal (args : List String) (key : String) (fb : String) : String :=
  let pfx := "--" ++ key ++ ":"
  match args.find? (fun a => a.startsWith pfx) with
  | some a => (a.drop pfx.length).toString
  | none => fb

def main (args : List String) : IO Unit := do
  let endpoint := argVal args "endpoint" "ipc:cross"
  let seconds := (argVal args "seconds" "30").toNat!
  let rt ← IO.getEnv "LF_RUNTIME"
  let runtime := argVal args "runtime" (rt.getD "")
  if !(← loadRuntime runtime) then
    IO.eprintln s!"[FATAL] cannot load LingoFuse runtime: {← lastError}"
    IO.Process.exit 2
  IO.println "=== Cross Service (Coordinator, Lean 4) ==="
  setQuiet true
  resetPrepare
  let rc ← prepareService endpoint endpoint
  if rc < 0 then
    IO.eprintln s!"[FATAL] prepareService rejected {endpoint}"
    IO.Process.exit 1
  if !(← prepareDone) && !(← mainThreadActive) then
    IO.eprintln "[FATAL] prepareDone failed"
    IO.Process.exit 1
  IO.println s!"[Service] listening on {endpoint}"
  let fw ← newFramework
  pumpFor fw seconds
  IO.println "[Service] shutting down..."
  exitMainThread
  shutdown
  IO.println "[Service] bye."