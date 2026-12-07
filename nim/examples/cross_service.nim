## ---------------------------------------------------------------------------
## cross_service.nim -- coordinator of the cross-language demo.
##
## Creates the IPC endpoint and holds the mesh together. It registers NO API
## and creates NO client: a process that hosts both a service and a client on
## the same endpoint breaks discovery (reproduced during development -- the
## node's App never became visible). Every first-party LingoFuse demo keeps
## these roles in separate processes for exactly that reason.
##
## The default endpoint "ipc:cross" matches the C++ / C# / Go / Rust / Python /
## Pascal counterparts, so any language can play any role.
##
## Usage:
##   cross_service
##   cross_service --endpoint:ipc:cross --seconds:20
## ---------------------------------------------------------------------------

import std/[os, strutils, times]
import lingofuse

proc argValue(key: string; fallback: string): string =
  ## Minimal "--key:value" parser. Using a parser instead of a CLI library
  ## keeps the demo runnable with nothing but the standard library, which is
  ## what the other language demos do as well.
  for i in 1 ..< paramCount() + 1:
    let a = paramStr(i)
    if a.startsWith("--" & key & ":"):
      return a.substr(key.len + 3)
  fallback

proc main() =
  let endpoint = argValue("endpoint", "ipc:cross")
  let seconds = argValue("seconds", "0").parseFloat

  if not isLoaded():
    stderr.writeLine "[FATAL] cannot load ", lfDllName,
      " -- put it next to this exe or add the LingoFuse Binary dir to PATH"
    quit(2)

  echo "=== Cross Service (Coordinator, Nim) ==="
  echo "[Service] library: ", lfDllName

  # Match the option set of the C++/Go/C#/Rust/JS coordinators exactly.
  setQuiet(true)
  setOverlapConnection(true)
  setWaitConnectionReadyOk(true)
  setWaitConnectionTimeout(10000)
  resetPrepare()

  let tag = prepareService(endpoint, endpoint)
  if tag < 0:
    stderr.writeLine "[FATAL] prepareService rejected ", endpoint
    quit(1)
  echo "[Service] prepared endpoint ", endpoint, " (tag=", tag, ")"

  if not prepareDone():
    # A false here is only fatal when the main thread really is not running.
    if not mainThreadActive():
      stderr.writeLine "[FATAL] prepareDone failed and the main thread is not running"
      quit(1)

  echo "[Service] online. Press Ctrl+C to stop."
  if seconds > 0:
    echo "[Service] auto-exit after ", seconds, " s"
    sleep(int(seconds * 1000))
  else:
    while mainThreadActive():
      sleep(200)

  echo "[Service] shutting down..."
  exitMainThread()
  shutdown()
  echo "[Service] bye."

main()
