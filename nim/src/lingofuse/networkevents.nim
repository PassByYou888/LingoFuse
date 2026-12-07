## ---------------------------------------------------------------------------
## lingofuse/networkevents.nim -- process-global connect / disconnect events.
##
## SEMANTICS (from LingoFuse.h -- worth restating because both are surprising)
##
##   "Connect"    fires the FIRST time a client receives a service API-info
##                broadcast. That is NOT the TCP/IPC handshake; it is the
##                earliest moment at which the client can actually route a
##                remote call. It fires at most once per connection lifecycle,
##                and fires again after an automatic reconnect.
##
##   "Disconnect" fires once per physical link loss. An automatic reconnect
##                attempt does not emit its own Disconnect.
##
## THREADING CONTRACT
##
##   The callbacks run on a background worker thread. The endpoint string is
##   valid ONLY during the invocation, so it is copied into a Nim string
##   before it reaches user code. Blocking LF calls from inside these
##   callbacks can deadlock the pool.
##
##   Both handlers are process-global; there is no per-client variant.
##   Passing nil for either clears that event.
## ---------------------------------------------------------------------------

import ./sys
import ./apphandle

type
  ## Endpoint string of the peer that connected or disconnected.
  NetworkEventHandler* = proc (endpoint: string) {.closure.}

# Module-level strong references. Without them the closures would be collected
# while the DLL still holds their trampoline, and the first event after a GC
# cycle would call into freed memory.
var gOnConnect: NetworkEventHandler = nil
var gOnDisconnect: NetworkEventHandler = nil

proc onConnectTrampoline(endpointAddr: cstring) {.cdecl.} =
  if gOnConnect == nil: return
  let ep = if endpointAddr == nil: "" else: $endpointAddr
  try:
    gOnConnect(ep)
  except CatchableError as e:
    reportCallbackError("onConnect handler raised: " & e.msg)

proc onDisconnectTrampoline(endpointAddr: cstring) {.cdecl.} =
  if gOnDisconnect == nil: return
  let ep = if endpointAddr == nil: "" else: $endpointAddr
  try:
    gOnDisconnect(ep)
  except CatchableError as e:
    reportCallbackError("onDisconnect handler raised: " & e.msg)

proc setNetworkEvents*(onConnect: NetworkEventHandler = nil;
                       onDisconnect: NetworkEventHandler = nil) =
  ## Installs or replaces the global handlers. Passing nil disables that
  ## particular event. `LF_Shutdown` clears both automatically.
  gOnConnect = onConnect
  gOnDisconnect = onDisconnect
  LF_Set_Network_Event(
    if onConnect == nil: nil else: onConnectTrampoline,
    if onDisconnect == nil: nil else: onDisconnectTrampoline)

proc clearNetworkEvents*() =
  ## Removes both handlers.
  setNetworkEvents(nil, nil)

proc hasConnectHandler*(): bool = gOnConnect != nil
proc hasDisconnectHandler*(): bool = gOnDisconnect != nil
