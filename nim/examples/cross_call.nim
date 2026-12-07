## ---------------------------------------------------------------------------
## cross_call.nim -- load/correctness client of the cross-language demo.
##
## Verifies, against a node written in ANY other LingoFuse language:
##
##   * add       -- integer wire compatibility (int32 LE in, int32 LE out)
##   * inv_seri  -- mixed-type wire compatibility, including a UTF-8 string
##                  with a NUL terminator and an IEEE-754 float32
##
## and then runs a bounded load loop to produce a real number on this machine.
##
## This is deliberately NOT a pretty benchmark: the project's stated priority
## is stability, not peak throughput, so the loop measures how many calls
## actually returned a CORRECT payload.
##
## Usage:
##   cross_call --seconds:5
##   cross_call --rounds:200 --app:demo --endpoint:ipc:cross
## ---------------------------------------------------------------------------

import std/[os, strutils, times]
import lingofuse

proc argValue(key: string; fallback: string): string =
  for i in 1 ..< paramCount() + 1:
    let a = paramStr(i)
    if a.startsWith("--" & key & ":"):
      return a.substr(key.len + 3)
  fallback

proc callAdd(appName: string; a, b: int32): tuple[ok: bool, sum: int32] =
  ## One add() round trip. The handle is always released, even on failure,
  ## because LF_Call returns a valid (but empty) handle on timeout.
  let p = newDataHandle("add")
  try:
    p.writeInt32(a)
    p.writeInt32(b)
    let r = call(appName, p, 5000)
    try:
      if r.size != 4:
        return (false, 0'i32)
      let s = r.readInt32
      (s == a + b, s)
    finally:
      r.close()
  finally:
    p.close()

proc callInvSeri(appName: string): bool =
  ## Exercises every scalar width plus a string frame in one payload.
  const
    B = 255'u8
    W = 65535'u16
    C = 4294967295'u32
    U = 18446744073709551615'u64
    S = "跨语言-Nim-ok"
    F = 3.5'f32

  let p = newDataHandle("inv_seri")
  try:
    p.writeUInt8(B)
    p.writeUInt16(W)
    p.writeUInt32(C)
    p.writeUInt64(U)
    p.writeString(S)
    p.writeSingle(F)

    let r = call(appName, p, 5000)
    try:
      if r.size == 0:
        echo "[Call] inv_seri: empty result"
        return false
      # Response order is exactly reversed.
      let rf = r.readSingle
      let rs = r.readString
      let ru = r.readUInt64
      let rc = r.readUInt32
      let rw = r.readUInt16
      let rb = r.readUInt8

      let ok = rf == F and rs == S and ru == U and rc == C and rw == W and rb == B
      echo "[Call] inv_seri -> [", rf, ", \"", rs, "\", ", ru, ", ", rc, ", ",
           rw, ", ", rb, "]  ", (if ok: "OK" else: "MISMATCH")
      ok
    finally:
      r.close()
  finally:
    p.close()

proc main() =
  let endpoint = argValue("endpoint", "ipc:cross")
  let appName = argValue("app", "demo")
  let rounds = argValue("rounds", "0").parseInt
  let seconds = argValue("seconds", "5").parseFloat

  if not isLoaded():
    stderr.writeLine "[FATAL] cannot load ", lfDllName
    quit(2)

  echo "=== Cross Call (Client, Nim) ==="

  setQuiet(true)
  setOverlapConnection(true)
  setWaitConnectionReadyOk(true)
  setWaitConnectionTimeout(15000)
  resetPrepare()

  if prepareClient(endpoint, nil) < 0:
    stderr.writeLine "[FATAL] prepareClient rejected ", endpoint
    quit(1)
  if not prepareDone() and not mainThreadActive():
    stderr.writeLine "[FATAL] prepareDone failed and the main thread is not running"
    quit(1)

  # CRITICAL: wait for the API broadcast. A call issued before the mesh view
  # arrives returns an empty handle immediately and looks exactly like a
  # broken peer.
  if not waitForApi(appName, "add", 20000):
    stderr.writeLine "[FATAL] app '", appName, "' with api 'add' never became visible"
    quit(3)
  echo "[Call] target '", appName, "' is visible"

  # --- correctness phase -------------------------------------------------
  var wrong = 0
  for i in 1 .. 10:
    let (ok, s) = callAdd(appName, int32(i), int32(i * 2))
    if not ok:
      inc wrong
      echo "[Call] add(", i, ", ", i * 2, ") -> ", s, "  MISMATCH"
  if not callInvSeri(appName):
    inc wrong

  if wrong > 0:
    stderr.writeLine "[FATAL] ", wrong, " correctness failures"
    exitMainThread()
    shutdown()
    quit(4)
  echo "[Call] correctness phase passed (add x10 + inv_seri)"

  # --- load phase --------------------------------------------------------
  var sent, good = 0
  let t0 = epochTime()
  var i: int32 = 0
  block loadLoop:
    while true:
      if rounds > 0 and sent >= rounds:
        break loadLoop
      if rounds == 0 and (epochTime() - t0) >= seconds:
        break loadLoop
      let (ok, _) = callAdd(appName, i, 1'i32)
      inc sent
      if ok: inc good
      inc i
  let elapsed = max(epochTime() - t0, 1e-6)

  echo "[Call] load: ", sent, " calls, ", good, " correct, ",
       formatFloat(elapsed, ffDecimal, 3), " s, ",
       formatFloat(float(sent) / elapsed, ffDecimal, 0), " calls/s"

  exitMainThread()
  shutdown()
  echo "[Call] bye."
  if good != sent:
    quit(5)

main()
