## ---------------------------------------------------------------------------
## lingofuse/framework.nim -- process-level facade: prepare, call, shut down.
##
## This unit is the "whole process" API. An application normally touches only
## these procs plus AppHandle:
##
##     applyStandardClientProfile(...)
##     resetPrepare()
##     discard prepareClient("ipc:myapp", app)
##     doAssert prepareDone()
##     discard waitForApi("MyApp", "add")      # <-- see the note below
##     let r = call("MyApp", payload)
##     ...
##     exitMainThread(); shutdown()
##
## THE RULE THAT COSTS EVERY NEW BINDING A DAY OF DEBUGGING
##
## LF_PrepareDone() returning 1 means "the simulated main thread started and
## the tunnels are up". It does NOT mean "the API information broadcast has
## reached this process". The mesh view propagates in roughly 3 seconds
## (documented in LingoFuse.h, QUERIES). A remote call issued inside that
## window has no route and LF_Call returns an EMPTY handle IMMEDIATELY --
## not after the timeout. This was reproduced during the development of this
## binding: ten calls, ten empty handles, and a mesh that was perfectly fine.
##
## `waitForApi` / `waitForApp` exist so that callers never have to rediscover
## that: they poll the cached mesh view until the target appears.
##
## LF_PREPAREDONE RETURNS 1 ONLY ONCE per process (until LF_Shutdown). A second
## call returns 0 even though the framework is running; that 0 is not a
## failure. `prepareDone` below returns the raw boolean so callers can decide,
## and the docs on it spell the nuance out.
## ---------------------------------------------------------------------------

import std/[os, times]
import ./sys
import ./errors
import ./datahandle
import ./apphandle
import ./options

export options

# ---------------------------------------------------------------------------
# Preparation
# ---------------------------------------------------------------------------

proc resetPrepare*() =
  ## Clears queued prepare commands. Does not stop already running services
  ## or clients; it only empties the pending queue. Call it before building a
  ## new prepare set so a previous run's leftovers cannot interfere.
  LF_ResetPrepare()

proc prepareService*(listeningAddr, physicsAddr: string): int =
  ## Queues (or immediately starts) a C4 service.
  ##
  ##   listeningAddr -- what the service binds to. Either "ipc:<name>" for a
  ##                    same-machine endpoint or a TCP form the library
  ##                    understands.
  ##   physicsAddr   -- what peers dial. All first-party demos pass the same
  ##                    string for both.
  ##
  ## Returns a tag id, or -1 when the address is a duplicate/invalid.
  result = int(LF_PrepareService(listeningAddr.cstring, physicsAddr.cstring))

proc prepareClient*(physicsAddr: string; app: AppHandle): int =
  ## Queues a client that dials `physicsAddr` and attaches `app`.
  ## Pass nil for a pure caller (no hosted API).
  ##
  ## IMPORTANT: one physical address supports ONE client unless the
  ## `Overlap_Connection` option is set before this call -- which is exactly
  ## what `applyStandardClientProfile` does.
  let h = if app == nil: nil else: app.rawHandle
  result = int(LF_PrepareClient(physicsAddr.cstring, h))

proc prepareDone*(): bool =
  ## Starts the framework (and, when Wait_Connection_ReadyOk is on, blocks
  ## until prepared clients are online).
  ##
  ## Returns true on the FIRST successful call. A later call in the same
  ## process returns false while the framework keeps running -- treat that as
  ## "already started", not as an error. Use `checkMainThread` to confirm the
  ## process is genuinely alive.
  LF_PrepareDone() == 1

proc mainThreadActive*(): bool =
  ## True while the simulated main thread is running.
  LF_CheckMainThread() == 1

proc generateAppName*(): string =
  ## Generates a globally unique application name from the active C4 tunnel
  ## addresses, the process name (with PID) and a high-resolution timestamp.
  ##
  ## MUST be called after `prepareDone` succeeded, otherwise the name has no
  ## tunnel information and may not be unique. The library returns a transient
  ## buffer valid for ~5 s; it is copied immediately here.
  let p = LF_Generate_AppName()
  if p != nil: $p else: ""

proc checkMainThread*(): bool = mainThreadActive()

proc exitMainThread*() =
  ## Asks the simulated main thread to stop.
  ## PITFALL: this also flushes the data handle pool, releasing EVERY
  ## outstanding handle including permanent ones. No handle may be used
  ## afterwards.
  LF_ExitMainThread()

proc shutdown*() =
  ## Graceful full teardown: clears network events, stops sequenced notification
  ## threads, frees remaining handles, exits the main thread, clears the global
  ## application pool and unloads the IPC library.
  ##
  ## Safe to call more than once, and safe to call after `exitMainThread`.
  ## Documented cleanup order: exitMainThread -> freeApp -> shutdown.
  LF_Shutdown()

# ---------------------------------------------------------------------------
# Mesh queries
# ---------------------------------------------------------------------------

proc checkApp*(appName: string): bool =
  ## True when an application with that name is present in the CACHED mesh
  ## view. False negatives are normal for ~3 s after a registration, false
  ## positives for ~3 s after an unregistration. Probe, do not rely on it.
  LF_CheckApp(appName.cstring) == 1

proc checkApi*(appName, apiName: string): bool =
  ## Same caching caveat as `checkApp`.
  LF_CheckApi(appName.cstring, apiName.cstring) == 1

proc checkUid*(uid: TP2P_UID): bool =
  LF_Check_UID(uid) == 1

proc checkUidApi*(uid: TP2P_UID; apiName: string): bool =
  LF_Check_UID_Api(uid, apiName.cstring) == 1

proc checkP2PName*(p2pName: string): bool =
  LF_Check_P2PNAME(p2pName.cstring) == 1

proc checkP2PNameApi*(p2pName, apiName: string): bool =
  LF_Check_P2PNAME_Api(p2pName.cstring, apiName.cstring) == 1

# ---------------------------------------------------------------------------
# Readiness waiting
# ---------------------------------------------------------------------------

proc waitForApi*(appName, apiName: string; timeoutMs = 15000; pollMs = 100): bool =
  ## Polls the mesh view until `appName` exposes `apiName`.
  ##
  ## Returns true as soon as the API is visible, false if the timeout expires.
  ## This is the supported way to avoid the "empty handle on the first call"
  ## trap; it is bounded, cheap (a cached lookup per poll) and needs no network
  ## traffic of its own.
  if checkApi(appName, apiName): return true
  let deadline = epochTime() + float(timeoutMs) / 1000.0
  while epochTime() < deadline:
    sleep(pollMs)
    if checkApi(appName, apiName): return true
  false

proc waitForApp*(appName: string; timeoutMs = 15000; pollMs = 100): bool =
  ## Same as `waitForApi` but only requires the application to be visible.
  if checkApp(appName): return true
  let deadline = epochTime() + float(timeoutMs) / 1000.0
  while epochTime() < deadline:
    sleep(pollMs)
    if checkApp(appName): return true
  false

proc waitForUid*(uid: TP2P_UID; timeoutMs = 15000; pollMs = 100): bool =
  if checkUid(uid): return true
  let deadline = epochTime() + float(timeoutMs) / 1000.0
  while epochTime() < deadline:
    sleep(pollMs)
    if checkUid(uid): return true
  false

# ---------------------------------------------------------------------------
# Remote invocation
# ---------------------------------------------------------------------------
#
# Routing note: app-name and UID addressing are LOCAL-FIRST (a process that
# hosts a matching app services the call itself without touching the network).
# P2PName addressing is NOT: it always goes through the server dispatcher so
# that load balancing can pick a target.

proc wrapResult(r: TDataHnd; apiName: string): DataHandle =
  ## LF_Call always returns a valid handle (never nil), even on timeout; the
  ## failure is signalled by size 0. Defensive nil handling is kept anyway so
  ## a future library change cannot turn into a nil dereference here.
  if r == nil:
    lfRaise LfCallError, "call returned a nil handle (library contract violated)"
  wrapOwned(r, apiName)

proc call*(appName: string; param: DataHandle; timeoutMs: uint64 = 5000): DataHandle =
  ## Synchronous call. The returned handle is caller-owned; `size == 0` means
  ## timeout / unroutable target, NOT an exception.
  wrapResult(LF_Call(appName.cstring, param.hnd, timeoutMs), param.apiName)

proc hasResult*(h: DataHandle): bool =
  ## Convenience predicate: true when a call produced a non-empty payload.
  h != nil and not h.isNil and h.size > 0

proc notify*(appName: string; param: DataHandle) =
  ## One-way notification; delivery order is not guaranteed.
  LF_Notify(appName.cstring, param.hnd)

proc sequencedNotify*(appName: string; param: DataHandle) =
  ## One-way notification with FIFO ordering per (app, api) pair.
  LF_Sequenced_Notify(appName.cstring, param.hnd)

proc callUid*(uid: TP2P_UID; param: DataHandle; timeoutMs: uint64 = 5000): DataHandle =
  ## Call by 32-byte peer UID. Reaches app-bound AND process-wide P2P APIs.
  ## The UID is regenerated on every reconnect, so a cached UID must be
  ## re-probed after a link loss.
  wrapResult(LF_UID_Call(uid, param.hnd, timeoutMs), param.apiName)

proc notifyUid*(uid: TP2P_UID; param: DataHandle) =
  LF_UID_Notify(uid, param.hnd)

proc sequencedNotifyUid*(uid: TP2P_UID; param: DataHandle) =
  LF_UID_Sequenced_Notify(uid, param.hnd)

proc callP2PName*(p2pName: string; param: DataHandle; timeoutMs: uint64 = 5000): DataHandle =
  ## Call by P2P group name. The server dispatcher load-balances across the
  ## group (Cycle_Anchor round-robin with a sticky window of
  ## Fixed_Sequenced_Time, default 20 s).
  wrapResult(LF_P2PNAME_Call(p2pName.cstring, param.hnd, timeoutMs), param.apiName)

proc notifyP2PName*(p2pName: string; param: DataHandle) =
  LF_P2PNAME_Notify(p2pName.cstring, param.hnd)

proc sequencedNotifyP2PName*(p2pName: string; param: DataHandle) =
  LF_P2PNAME_Sequenced_Notify(p2pName.cstring, param.hnd)

# ---------------------------------------------------------------------------
# Status queue
# ---------------------------------------------------------------------------
#
# The library keeps a bounded (1000 message) log queue. It is drained by the
# simulated main thread, so it is only meaningful after prepareDone.

proc statusCount*(): int =
  int(LF_GetStatusCount())

proc getStatus*(): string =
  ## Pops one message. Returns "" when the queue is empty.
  ## The library returns a pointer into an internal static buffer valid only
  ## until the next call, so it is copied immediately.
  let p = LF_GetStatus()
  if p != nil: $p else: ""

proc postStatus*(msg: string) =
  ## Injects a custom message into the status queue.
  LF_PostStatus(msg.cstring)

proc drainStatus*(maxMessages = 1000): seq[string] =
  ## Pops up to `maxMessages` messages, newest last.
  result = @[]
  var n = statusCount()
  if n > maxMessages: n = maxMessages
  for _ in 0 ..< n:
    let s = getStatus()
    if s.len == 0: break
    result.add s
