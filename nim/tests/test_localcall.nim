## ---------------------------------------------------------------------------
## tests/test_localcall.nim -- single-process dispatch, no network involved.
##
## Local execution is the documented way to exercise a handler without a mesh,
## and it is also the only place where a bug in the trampoline can be isolated
## from a bug in the network layer. Everything here runs in one process with no
## prepare() call.
## ---------------------------------------------------------------------------

import std/strutils
import lingofuse
import ./testutil

var gNotifyHits = 0
var gNotifyPayload = 0'i32

proc main() =
  setQuiet(true)
  doAssert isLoaded()

  let app = newAppHandle("LocalTestApp", "local dispatch tests")

  # --- a normal Call API ------------------------------------------------
  app.registerCall("add", "int32 + int32", proc (input, output: DataHandle) =
    output.writeInt32(input.readInt32 + input.readInt32))

  block:
    let p = newDataHandle("add")
    p.writeInt32(20)
    p.writeInt32(22)
    let r = app.localCall(p)
    checkEq(int(r.size), 4, "localCall returns a 4-byte result")
    checkEq(r.readInt32, 42'i32, "localCall computes 20+22=42")
    r.close()
    p.close()

  # --- a Notify API -----------------------------------------------------
  app.registerNotify("ping", "one-way", proc (input: DataHandle) =
    inc gNotifyHits
    gNotifyPayload = input.readInt32)

  block:
    let p = newDataHandle("ping")
    p.writeInt32(99)
    app.localNotify(p)
    checkEq(gNotifyHits, 1, "localNotify invoked the handler once")
    checkEq(gNotifyPayload, 99'i32, "localNotify delivered the payload")
    p.close()

  # --- a handler that raises must not escape into C ---------------------
  app.registerCall("boom", "always fails", proc (input, output: DataHandle) =
    raise newException(ValueError, "intentional handler failure"))

  block:
    # Clear counters first so the assertion below is unambiguous.
    discard takeCallbackErrors()
    let p = newDataHandle("boom")
    let r = app.localCall(p)
    # The trampoline swallows the exception: the caller sees an empty result,
    # not a crash and not a Nim exception escaping through the C frame.
    checkEq(int(r.size), 0, "a raising handler yields an empty result")
    let errs = takeCallbackErrors()
    checkEq(errs.count, 1, "the raising handler was reported exactly once")
    check(errs.last.contains("intentional handler failure"),
          "the reported error carries the handler message")
    r.close()
    p.close()

  # --- duplicate registration is rejected -------------------------------
  block:
    var raised = false
    try:
      app.registerCall("add", "duplicate", proc (input, output: DataHandle) = discard)
    except LfRegistrationError:
      raised = true
    check(raised, "registering the same API twice raises LfRegistrationError")
    checkEq(app.tryRegisterCall("add", "duplicate",
              proc (input, output: DataHandle) = discard), false,
            "tryRegisterCall returns false instead of raising")

  # --- unregister -------------------------------------------------------
  block:
    check(app.unregister("ping"), "unregister of a registered API returns true")
    checkEq(app.unregister("ping"), false, "unregister of an unknown API returns false")
    let before = gNotifyHits
    let p = newDataHandle("ping")
    p.writeInt32(1)
    app.localNotify(p)
    checkEq(gNotifyHits, before, "after unregister the handler is not called")
    p.close()

  # --- app name round trip ---------------------------------------------
  block:
    checkEq(app.name, "LocalTestApp", "app.name() returns the created name")

  app.close()
  check(app.isNil, "close marks the AppHandle as gone")

  finishTestSuite("test_localcall")

main()
