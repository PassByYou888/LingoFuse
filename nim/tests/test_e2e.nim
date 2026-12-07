## ---------------------------------------------------------------------------
## tests/test_e2e.nim -- full network path against a live node.
##
## Topology (components are started by test.ps1, this program is only the
## client):
##
##     cross_service  (coordinator, ipc:test_e2e)
##     cross_node     (worker,      ipc:test_e2e, app=demo)
##     test_e2e       (THIS, client, ipc:test_e2e)
##
## The assertions cover the two things a unit test cannot: that the mesh view
## propagates (waitForApi), and that a real request/response round trip over
## IPC preserves every byte for every type.
##
## Usage:
##   test_e2e --endpoint:ipc:test_e2e --app:demo
## ---------------------------------------------------------------------------

import std/[os, strutils]
import lingofuse
import ./testutil

proc argValue(key: string; fallback: string): string =
  for i in 1 ..< paramCount() + 1:
    let a = paramStr(i)
    if a.startsWith("--" & key & ":"):
      return a.substr(key.len + 3)
  fallback

proc main() =
  let endpoint = argValue("endpoint", "ipc:test_e2e")
  let appName = argValue("app", "demo")

  setQuiet(true)
  doAssert isLoaded(), "LingoFuse64.dll must be loadable"

  setOverlapConnection(true)
  setWaitConnectionReadyOk(true)
  setWaitConnectionTimeout(15000)
  resetPrepare()

  check(prepareClient(endpoint, nil) >= 0, "prepareClient accepted " & endpoint)
  check(prepareDone() or mainThreadActive(), "prepareDone started the framework")
  check(mainThreadActive(), "the simulated main thread is running")

  # --- the readiness trap --------------------------------------------
  check(waitForApi(appName, "add", 20000),
        "waitForApi saw '" & appName & ".add' (mesh view propagated)")
  check(checkApp(appName), "checkApp reports the target application")
  check(checkApi(appName, "add"), "checkApi reports the target API")

  # --- repeated round trips ------------------------------------------
  var okCount = 0
  for i in 1 .. 20:
    let p = newDataHandle("add")
    p.writeInt32(int32(i))
    p.writeInt32(int32(i * 10))
    let r = call(appName, p, 5000)
    if r.size == 4 and r.readInt32 == int32(i + i * 10):
      inc okCount
    r.close()
    p.close()
  checkEq(okCount, 20, "20/20 add requests returned the right sum")

  # --- every type in one payload --------------------------------------
  block:
    const S = "端到端-中文-ok"
    let p = newDataHandle("inv_seri")
    p.writeUInt8(0xFE'u8)
    p.writeUInt16(0xABCD'u16)
    p.writeUInt32(0xDEADBEEF'u32)
    p.writeUInt64(0x0123456789ABCDEF'u64)
    p.writeString(S)
    p.writeSingle(2.75'f32)

    let r = call(appName, p, 5000)
    check(r.size > 0, "inv_seri returned a payload")
    if r.size > 0:
      checkEq(r.readSingle, 2.75'f32, "inv_seri: float32 preserved")
      checkEq(r.readString, S, "inv_seri: UTF-8 string preserved")
      checkEq(r.readUInt64, 0x0123456789ABCDEF'u64, "inv_seri: uint64 preserved")
      checkEq(r.readUInt32, 0xDEADBEEF'u32, "inv_seri: uint32 preserved")
      checkEq(r.readUInt16, 0xABCD'u16, "inv_seri: uint16 preserved")
      checkEq(r.readUInt8, 0xFE'u8, "inv_seri: uint8 preserved")
    r.close()
    p.close()

  # --- an unreachable target must fail softly ------------------------
  block:
    let p = newDataHandle("add")
    p.writeInt32(1)
    p.writeInt32(2)
    let r = call("NoSuchApplication_XYZ", p, 1000)
    checkEq(int(r.size), 0, "a call to an unknown app returns an empty handle")
    check(not r.hasResult, "hasResult is false for a failed call")
    r.close()
    p.close()

  exitMainThread()
  shutdown()
  finishTestSuite("test_e2e")

main()
