## ---------------------------------------------------------------------------
## lingofuse/apphandle.nim -- App handle, API registration, callback bridge.
##
## THE CALLBACK PROBLEM, AND HOW NIM SOLVES IT
##
## The C ABI takes a bare function pointer plus an opaque `trigger` pointer:
##
##     LF_RegisterCall(app, "add", "...", trigger, fnptr)
##
## A Nim closure cannot be passed as a C function pointer, so the binding uses
## the classic two-part trampoline:
##
##     * one STATIC `{.cdecl.}` proc (compiled once, address is stable) is what
##       the DLL actually calls;
##     * the `trigger` pointer carries a heap-allocated binding object that
##       holds the user's closure;
##     * the trampoline casts `trigger` back to the binding and invokes the
##       closure.
##
## The binding object is owned by the AppHandle (kept in a `Table`), which is
## what keeps it alive for as long as the API is registered. Nim's ARC/ORC
## never moves objects, so the address handed to C stays valid.
##
## THREE RULES THAT PREVENT MOST REAL-WORLD CRASHES
##
##   1. NEVER let an exception cross the C boundary. The trampoline catches
##      `CatchableError` and reports it; letting one escape would unwind into
##      C++/Pascal frames that have no idea how to run Nim's cleanup, which
##      aborts the process.
##   2. The `input` handle is read-only and the `output` handle is writable.
##      Both are wrapped with `wrapBorrowed`, so a handler that calls `close`
##      on them cannot double-free memory the framework owns.
##   3. Handlers run on C4 worker threads. Blocking LF calls (LF_Call,
##      LF_Notify, LF_PrepareDone, LF_Shutdown) from inside a handler can
##      deadlock the pool. The C header states this explicitly.
## ---------------------------------------------------------------------------

import std/[tables, strutils]
import ./sys
import ./errors
import ./datahandle

export DataHandle

type
  ## User handler for a Call (request/response) API.
  ## `input` carries the request; write the response into `output`.
  LfHandler* = proc (input: DataHandle; output: DataHandle) {.closure.}

  ## User handler for a Notify (one-way) API.
  LfNotifyHandler* = proc (input: DataHandle) {.closure.}

  CallBinding = ref object
    apiName: string
    handler: LfHandler

  NotifyBinding = ref object
    apiName: string
    handler: LfNotifyHandler

  AppHandle* = ref object
    ## Owns one TAppHnd and every binding registered through it.
    hnd: TAppHnd
    appName*: string
    calls: Table[string, CallBinding]
    notifies: Table[string, NotifyBinding]

# ---------------------------------------------------------------------------
# Error reporting from inside a callback
# ---------------------------------------------------------------------------
#
# An exception raised by a user handler cannot be propagated (rule 1 above).
# The binding therefore records the last failure and bumps a counter, so the
# application can surface it from its own main loop -- exactly the pattern the
# other bindings use (Ruby's CallbackErrorReporter, C#'s CallbackDispatcher).

var gCallbackErrors*: int = 0
var gLastCallbackError*: string = ""

proc reportCallbackError*(msg: string) =
  inc gCallbackErrors
  gLastCallbackError = msg

proc takeCallbackErrors*(): tuple[count: int, last: string] =
  ## Reads and clears the callback error counters. Call this from the main
  ## loop to turn silent handler failures into visible diagnostics.
  result = (gCallbackErrors, gLastCallbackError)
  gCallbackErrors = 0
  gLastCallbackError = ""

# ---------------------------------------------------------------------------
# Trampolines (static, cdecl, address-stable)
# ---------------------------------------------------------------------------

proc callTrampoline(trigger: pointer; input, output: TDataHnd) {.cdecl.} =
  if trigger == nil: return
  let b = cast[CallBinding](trigger)
  try:
    b.handler(wrapBorrowed(input, b.apiName), wrapBorrowed(output, b.apiName))
  except CatchableError as e:
    # Report, never propagate. The output handle is left empty, which the
    # caller observes as size 0 -- a loud, detectable failure on the far side.
    reportCallbackError("handler '" & b.apiName & "' raised: " & e.msg)

proc notifyTrampoline(trigger: pointer; input: TDataHnd) {.cdecl.} =
  if trigger == nil: return
  let b = cast[NotifyBinding](trigger)
  try:
    b.handler(wrapBorrowed(input, b.apiName))
  except CatchableError as e:
    reportCallbackError("notify handler '" & b.apiName & "' raised: " & e.msg)

# Process-wide P2P namespace: independent of any App, alive until shutdown.
# Kept at module scope so the bindings outlive the registering call frame.
var gP2pCalls: Table[string, CallBinding] = initTable[string, CallBinding]()
var gP2pNotifies: Table[string, NotifyBinding] = initTable[string, NotifyBinding]()

# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

proc newAppHandle*(appName, desc: string): AppHandle =
  ## Creates an application handle. The name must be unique on the mesh;
  ## matching is case-insensitive on the library side.
  let h = LF_CreateApp(appName.cstring, desc.cstring)
  if h == nil:
    lfRaise LfHandleError, "LF_CreateApp returned nil for '" & appName & "'"
  result = AppHandle(
    hnd: h,
    appName: appName,
    calls: initTable[string, CallBinding](),
    notifies: initTable[string, NotifyBinding]())

proc rawHandle*(a: AppHandle): TAppHnd {.inline.} =
  ## Escape hatch for the framework unit (prepare/bind need the raw pointer).
  if a == nil or a.hnd == nil:
    lfRaise LfHandleError, "operation on a nil or already-closed AppHandle"
  a.hnd

proc isNil*(a: AppHandle): bool {.inline.} = a == nil or a.hnd == nil

proc close*(a: AppHandle) =
  ## Detaches the app from its clients and stops its sequenced-notify threads.
  ## The library keeps the underlying object in its global pool until
  ## LF_Shutdown, but this handle must not be used afterwards.
  ##
  ## Bindings are intentionally NOT destroyed here: an in-flight callback may
  ## still be executing on a worker thread, and freeing its binding under it
  ## would be a use-after-free. They are released by GC once unreachable,
  ## which is safe because LF_FreeApp guarantees no further dispatch.
  if a == nil or a.hnd == nil: return
  LF_FreeApp(a.hnd)
  a.hnd = nil
  a.calls.clear()
  a.notifies.clear()

proc name*(a: AppHandle): string =
  ## The app name as the library sees it. The library returns a transient
  ## buffer valid for ~5 s, so it is copied immediately.
  let p = LF_Get_AppName(a.rawHandle)
  if p != nil: $p else: a.appName

# ---------------------------------------------------------------------------
# Registration
# ---------------------------------------------------------------------------

proc tryRegisterCall*(a: AppHandle; apiName, desc: string; handler: LfHandler): bool =
  ## Registers a Call API. Returns false when the library rejects it
  ## (typically a duplicate name, or an app handle that is no longer bound).
  if a == nil or a.hnd == nil: return false
  let key = apiName.toLowerAscii
  let b = CallBinding(apiName: apiName, handler: handler)
  let rc = LF_RegisterCall(a.hnd, apiName.cstring, desc.cstring,
                           cast[pointer](b), callTrampoline)
  if rc != 1: return false
  a.calls[key] = b
  true

proc registerCall*(a: AppHandle; apiName, desc: string; handler: LfHandler) =
  ## Raising variant of `tryRegisterCall`. A duplicate API name is a
  ## programming error far more often than a runtime condition, so the default
  ## surface fails loudly instead of silently exposing the wrong handler.
  if not a.tryRegisterCall(apiName, desc, handler):
    lfRaise LfRegistrationError,
      "RegisterCall('" & apiName & "') was rejected (duplicate name?)"

proc tryRegisterNotify*(a: AppHandle; apiName, desc: string; handler: LfNotifyHandler): bool =
  ## Registers a one-way Notify API.
  if a == nil or a.hnd == nil: return false
  let key = apiName.toLowerAscii
  let b = NotifyBinding(apiName: apiName, handler: handler)
  let rc = LF_RegisterNotify(a.hnd, apiName.cstring, desc.cstring,
                             cast[pointer](b), notifyTrampoline)
  if rc != 1: return false
  a.notifies[key] = b
  true

proc registerNotify*(a: AppHandle; apiName, desc: string; handler: LfNotifyHandler) =
  if not a.tryRegisterNotify(apiName, desc, handler):
    lfRaise LfRegistrationError,
      "RegisterNotify('" & apiName & "') was rejected (duplicate name?)"

proc unregister*(a: AppHandle; apiName: string): bool =
  ## Removes an API by name. Local effect is immediate; remote peers stop
  ## seeing it within ~3 s (broadcast propagation).
  let rc = LF_Unregister(a.rawHandle, apiName.cstring) == 1
  if rc:
    a.calls.del(apiName.toLowerAscii)
    a.notifies.del(apiName.toLowerAscii)
  rc

# ---------------------------------------------------------------------------
# Process-wide P2P registration
# ---------------------------------------------------------------------------
#
# P2P APIs live outside any App. They are reachable ONLY by UID or P2P group
# name -- never by app name, even if the names collide. Typical use:
# health probes and capability discovery that any mesh member may call without
# knowing the target's app name.

proc tryRegisterP2PCall*(apiName, desc: string; handler: LfHandler): bool =
  let key = apiName.toLowerAscii
  let b = CallBinding(apiName: apiName, handler: handler)
  if LF_Register_P2P_Call(apiName.cstring, desc.cstring,
                          cast[pointer](b), callTrampoline) != 1:
    return false
  gP2pCalls[key] = b
  true

proc registerP2PCall*(apiName, desc: string; handler: LfHandler) =
  if not tryRegisterP2PCall(apiName, desc, handler):
    lfRaise LfRegistrationError,
      "Register_P2P_Call('" & apiName & "') was rejected"

proc tryRegisterP2PNotify*(apiName, desc: string; handler: LfNotifyHandler): bool =
  let key = apiName.toLowerAscii
  let b = NotifyBinding(apiName: apiName, handler: handler)
  if LF_Register_P2P_Notify(apiName.cstring, desc.cstring,
                            cast[pointer](b), notifyTrampoline) != 1:
    return false
  gP2pNotifies[key] = b
  true

proc registerP2PNotify*(apiName, desc: string; handler: LfNotifyHandler) =
  if not tryRegisterP2PNotify(apiName, desc, handler):
    lfRaise LfRegistrationError,
      "Register_P2P_Notify('" & apiName & "') was rejected"

proc unregisterP2P*(apiName: string): bool =
  ## Removes a process-wide P2P API. Does not touch app-bound APIs of the
  ## same name.
  let rc = LF_Unregister_P2P(apiName.cstring) == 1
  if rc:
    gP2pCalls.del(apiName.toLowerAscii)
    gP2pNotifies.del(apiName.toLowerAscii)
  rc

# ---------------------------------------------------------------------------
# Local execution (no network, no C4 route)
# ---------------------------------------------------------------------------
#
# `LF_Call` is not reentrant: calling it from a handler deadlocks, and calling
# it before a mesh route exists returns an empty handle. Local execution
# dispatches straight into the handler table, which makes single-process
# self-tests possible and is the documented way to exercise an API without a
# network at all.

proc localCall*(a: AppHandle; param: DataHandle): DataHandle =
  ## Invokes a registered Call API in-process.
  ## The returned handle is CALLER-OWNED and must be closed.
  let r = LF_LocalCall(a.rawHandle, param.hnd)
  if r == nil:
    lfRaise LfCallError, "LF_LocalCall returned nil"
  result = wrapOwned(r, param.apiName)

proc localNotify*(a: AppHandle; param: DataHandle) =
  ## Invokes a registered Notify API in-process.
  LF_LocalNotify(a.rawHandle, param.hnd)

proc bindToClients*(a: AppHandle): int =
  ## Binds this app to every currently unbound client (each client hosts at
  ## most one app). Must be called after a successful `prepareDone`.
  ## Returns the number of clients bound; 0 means none were free.
  int(LF_BindApp(a.rawHandle))
