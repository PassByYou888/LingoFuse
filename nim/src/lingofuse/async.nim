## ---------------------------------------------------------------------------
## lingofuse/async.nim -- asynchronous calls (fire and forget the wait, not the
## data).
##
## The C ABI's async family takes an opaque `data` pointer and a callback:
##
##     int LF_Async_Call(app, param, void* data, LF_AsyncCallOnResult onResult);
##
## `data` is echoed back verbatim and is NOT owned or freed by the library, so
## the binding uses it to carry the heap-allocated closure binding, exactly as
## the call/notify trampolines do -- but with one extra twist:
##
## OWNERSHIP OF THE RESULT HANDLE
##
## The `result` handle handed to the async callback is OWNED BY THE FRAMEWORK
## and is released the moment the callback returns. The wrapper given to user
## code is therefore a BORROWED handle (`wrapBorrowed`); calling `close` on it
## is a no-op. If a user needs the bytes after the callback, they must copy
## them out. Mixing this with the synchronous rule (caller owns, must free) is
## a use-after-free and a double-free at the same time.
##
## LIFETIME OF THE PENDING BINDING
##
## A queued call takes ownership of its binding until the callback fires. On
## timeout the library does NOT invoke the callback, so the binding would leak
## silently; it is therefore parked in a module-level table and released by
## `clearPendingAsync` during shutdown. The table also keeps the closure alive
## for the whole in-flight window, which is what prevents a collected closure
## from being invoked by a worker thread.
## ---------------------------------------------------------------------------

import std/tables
import ./sys
import ./errors
import ./datahandle
import ./apphandle

type
  ## User handler for an async result. The handle is borrowed: read/copy
  ## inside the handler and do not retain it.
  AsyncResultHandler* = proc (result: DataHandle) {.closure.}

  AsyncBinding = ref object
    handler: AsyncResultHandler
    label: string

const LibName = "LingoFuse64.dll"

# Pending bindings, keyed by the pointer handed to C. Cleared on callback or
# on shutdown, whichever comes first.
var gPending: Table[pointer, AsyncBinding] = initTable[pointer, AsyncBinding]()

proc asyncTrampoline(data: pointer; result: TDataHnd) {.cdecl.} =
  if data == nil: return
  var binding: AsyncBinding
  if gPending.hasKey(data):
    binding = gPending[data]
    gPending.del(data)
  else:
    return
  try:
    binding.handler(wrapBorrowed(result, binding.label))
  except CatchableError as e:
    reportCallbackError("async handler '" & binding.label & "' raised: " & e.msg)

proc clearPendingAsync*(): int =
  ## Drops every binding whose callback never fired (timeout). Returns the
  ## number of entries released. Safe to call at any time; call it during
  ## shutdown so a long-running process that issues many timed-out async calls
  ## does not accumulate closures.
  result = gPending.len
  gPending.clear()

proc asyncCall*(appName: string; param: DataHandle; handler: AsyncResultHandler): bool =
  ## Queues an async call addressed by app name.
  ## Returns true when the library accepted the request, false otherwise.
  ## There is no ordering guarantee; use `asyncSequencedCall` for FIFO per
  ## (app, api).
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_Async_Call(appName.cstring, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc asyncSequencedCall*(appName: string; param: DataHandle; handler: AsyncResultHandler): bool =
  ## Async call with FIFO ordering per (app, api).
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_Async_Sequenced_Call(appName.cstring, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc asyncCallUid*(uid: TP2P_UID; param: DataHandle; handler: AsyncResultHandler): bool =
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_UID_Async_Call(uid, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc asyncSequencedCallUid*(uid: TP2P_UID; param: DataHandle; handler: AsyncResultHandler): bool =
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_UID_Async_Sequenced_Call(uid, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc asyncCallP2PName*(p2pName: string; param: DataHandle; handler: AsyncResultHandler): bool =
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_P2PNAME_Async_Call(p2pName.cstring, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc asyncSequencedCallP2PName*(p2pName: string; param: DataHandle; handler: AsyncResultHandler): bool =
  let b = AsyncBinding(handler: handler, label: param.apiName)
  gPending[cast[pointer](b)] = b
  let rc = LF_P2PNAME_Async_Sequenced_Call(p2pName.cstring, param.hnd, cast[pointer](b), asyncTrampoline)
  if rc != 1:
    gPending.del(cast[pointer](b))
    return false
  true

proc pendingAsyncCount*(): int =
  ## Number of queued calls whose callback has not fired yet. A steadily
  ## growing number under a healthy mesh means the callers are not checking
  ## their return values.
  gPending.len
