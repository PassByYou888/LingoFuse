## ---------------------------------------------------------------------------
## cross_node.nim -- worker node of the cross-language demo.
##
## Registers the two APIs every LingoFuse binding exposes in its Cross demo:
##
##   add      (int32 a, int32 b)                                  -> int32
##   inv_seri (uint8, uint16, uint32, uint64, string(NUL), float) -> reversed
##
## {!!!!!  WIRE FORMAT IS BYTE-FOR-BYTE IDENTICAL TO THE OTHER LANGUAGES  !!!!!}
##
##   request   add: [a:int32 LE][b:int32 LE]      response: [sum:int32 LE]
##   request   inv_seri:
##       [b:uint8][w:uint16 LE][c:uint32 LE][u64:uint64 LE][s:UTF-8+NUL][f:float32 LE]
##   response  inv_seri (reverse order):
##       [f:float32 LE][s:UTF-8+NUL][u64:uint64 LE][c:uint32 LE][w:uint16 LE][b:uint8]
##
## There is NO JSON on this channel: the point of the demo is to prove that the
## raw ABI bytes a Nim peer writes are the same bytes a C++/Pascal/Python peer
## reads. JSON is exercised separately in test_io.
##
## Usage:
##   cross_node --seconds:20
## ---------------------------------------------------------------------------

import std/[os, strutils, times]
import lingofuse

proc argValue(key: string; fallback: string): string =
  for i in 1 ..< paramCount() + 1:
    let a = paramStr(i)
    if a.startsWith("--" & key & ":"):
      return a.substr(key.len + 3)
  fallback

var gVerbose = true

proc addHandler(input: DataHandle; output: DataHandle) =
  ## add(int32, int32) -> int32
  let a = input.readInt32
  let b = input.readInt32
  output.writeInt32(a + b)
  if gVerbose:
    echo "[Node] add(", a, ", ", b, ") = ", a + b

proc invSeriHandler(input: DataHandle; output: DataHandle) =
  ## Reads a fixed typed sequence, writes it back in reverse order.
  let b = input.readUInt8
  let w = input.readUInt16
  let c = input.readUInt32
  let u64 = input.readUInt64
  let s = input.readString
  let f = input.readSingle

  if gVerbose:
    echo "[Node] inv_seri received: [", b, ", ", w, ", ", c, ", ", u64,
         ", \"", s, "\", ", f, "]"

  output.writeSingle(f)
  output.writeString(s)
  output.writeUInt64(u64)
  output.writeUInt32(c)
  output.writeUInt16(w)
  output.writeUInt8(b)

  if gVerbose:
    echo "[Node] inv_seri replied:  [", f, ", \"", s, "\", ", u64, ", ", c,
         ", ", w, ", ", b, "]"

proc main() =
  let endpoint = argValue("endpoint", "ipc:cross")
  let appName = argValue("app", "demo")
  let seconds = argValue("seconds", "0").parseFloat
  gVerbose = argValue("verbose", "1") != "0"

  if not isLoaded():
    stderr.writeLine "[FATAL] cannot load ", lfDllName
    quit(2)

  echo "=== Cross Node (Worker, Nim) ==="

  setQuiet(true)
  # A node is a client. Several nodes may share the host, so overlapping
  # tunnels must be allowed; and a node may start before the coordinator, so
  # PrepareDone must not block waiting for it.
  setOverlapConnection(true)
  setWaitConnectionReadyOk(false)
  resetPrepare()

  # Register BEFORE preparing the client, so the App is visible on the mesh
  # the moment the client comes online.
  let app = newAppHandle(appName, "Nim worker node")
  app.registerCall("add", "add(int32 a, int32 b) -> int32", addHandler)
  app.registerCall("inv_seri", "inv_seri() -> reversed typed sequence", invSeriHandler)

  if prepareClient(endpoint, app) < 0:
    stderr.writeLine "[FATAL] prepareClient rejected ", endpoint
    quit(1)
  if not prepareDone() and not mainThreadActive():
    stderr.writeLine "[FATAL] prepareDone failed and the main thread is not running"
    quit(1)

  echo "[Node] registered 'add' and 'inv_seri' under application '", appName, "'"
  echo "[Node] online on ", endpoint, ". Press Ctrl+C to stop."

  if seconds > 0:
    echo "[Node] auto-exit after ", seconds, " s"
    sleep(int(seconds * 1000))
  else:
    while mainThreadActive():
      sleep(200)

  echo "[Node] shutting down..."
  # Documented cleanup order: exitMainThread -> freeApp -> shutdown.
  exitMainThread()
  app.close()
  shutdown()
  echo "[Node] bye."

main()
