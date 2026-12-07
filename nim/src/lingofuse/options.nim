## ---------------------------------------------------------------------------
## lingofuse/options.nim -- typed wrappers around LF_SetOption / LF_GetOption.
##
## The C ABI exposes options as stringly-typed key/value pairs. That is fine
## for a C caller but produces silent typos in higher-level code, so every key
## documented in LingoFuse.h gets a typed accessor here. The names mirror the
## C helper names (LF_Set_Opt_Quiet <-> setQuiet) so a reader can cross-check
## any of the two sides without a lookup table.
##
## BOOLEANS: the library expects "1"/"0" (it also accepts true/false). Every
## accessor here writes the canonical 1/0 and reads anything non-empty,
## non-"0" as true -- the same tolerance the other bindings have.
##
## UNKNOWN OPTIONS: LF_SetOption silently ignores an unknown key, and
## LF_GetOption returns "" for one. The typed getters therefore return their
## documented default instead of raising: a missing option is not an error,
## it is simply the default. Call `getOption` directly when you need to
## distinguish "unset" from "set to zero".
##
## NOT PERSISTED: every option resets on LF_Shutdown. A process that restarts
## the framework must reapply its options.
## ---------------------------------------------------------------------------

import ./sys
import std/strutils

proc setOption*(option, value: string) =
  ## Raw setter. Unknown keys are ignored by the library.
  LF_SetOption(option.cstring, value.cstring)

proc getOption*(option: string): string =
  ## Raw getter. The library returns a transient buffer valid for ~5 s; it is
  ## copied into a Nim string immediately, which is what makes the pointer's
  ## short lifetime irrelevant to the caller.
  let p = LF_GetOption(option.cstring)
  if p != nil: $p else: ""

proc boolValue(b: bool): string {.inline.} = (if b: "1" else: "0")
proc parseBool(s: string): bool {.inline.} =
  s.len > 0 and s != "0" and s.toLowerAscii != "false"

# --- Authentication -------------------------------------------------------

proc setPassword*(value: string) =
  ## C4 mesh join credential. Processes with different passwords live in
  ## physically isolated meshes -- they cannot even see each other.
  ## Must be set BEFORE prepareService / prepareClient.
  setOption("password", value)

proc password*(): string =
  ## Always returns the mask "********" by design; the library never hands the
  ## real value back.
  getOption("password")

# --- Logging / diagnostics ------------------------------------------------

proc setQuiet*(value: bool) = setOption("Quiet", boolValue(value))
proc quiet*(): bool = parseBool(getOption("Quiet"))

proc setShowThreadID*(value: bool) = setOption("ShowThreadID", boolValue(value))
proc showThreadID*(): bool = parseBool(getOption("ShowThreadID"))

proc setConsoleOutput*(value: bool) = setOption("ConsoleOutput", boolValue(value))
proc consoleOutput*(): bool = parseBool(getOption("ConsoleOutput"))

proc debugCommand*(value: string) =
  ## Executes a C4 console debug command ("service", "tunnel", "ZNet_Info",
  ## "HPC_Thread_Info", "Instance_Info"). Write-only and allocates a transient
  ## helper object per call, so never call it in a hot loop.
  setOption("debug", value)

# --- Connection readiness -------------------------------------------------

proc setOverlapConnection*(value: bool) = setOption("Overlap_Connection", boolValue(value))
proc overlapConnection*(): bool = parseBool(getOption("Overlap_Connection"))

proc setWaitConnectionReadyOk*(value: bool) = setOption("Wait_Connection_ReadyOk", boolValue(value))
proc waitConnectionReadyOk*(): bool = parseBool(getOption("Wait_Connection_ReadyOk"))

proc setWaitConnectionTimeout*(ms: uint64) = setOption("Wait_Connection_Timeout", $ms)
proc waitConnectionTimeout*(): uint64 =
  ## Default 30000. The library raises anything below 5000 to 5000 when the
  ## wait actually happens.
  let s = getOption("Wait_Connection_Timeout")
  try: parseBiggestUInt(s).uint64 except CatchableError: 0'u64

# --- IPC ------------------------------------------------------------------

proc setIpcServThreadCount*(n: int) = setOption("IPC_Serv_ThreadCount", $n)
proc ipcServThreadCount*(): int =
  try: parseInt(getOption("IPC_Serv_ThreadCount")) except CatchableError: 0

proc setIpcServMaxQueueLength*(n: int) = setOption("IPC_Serv_MaxQueueLength", $n)
proc ipcServMaxQueueLength*(): int =
  try: parseInt(getOption("IPC_Serv_MaxQueueLength")) except CatchableError: 0

proc setIpcServMaxMsgSize*(n: int) = setOption("IPC_Serv_MaxMsgSize", $n)
proc ipcServMaxMsgSize*(): int =
  try: parseInt(getOption("IPC_Serv_MaxMsgSize")) except CatchableError: 0

# --- Sequenced notifications ---------------------------------------------

proc setFixedSequencedTime*(ms: uint64) = setOption("Fixed_Sequenced_Time", $ms)
proc fixedSequencedTime*(): uint64 =
  let s = getOption("Fixed_Sequenced_Time")
  try: parseBiggestUInt(s).uint64 except CatchableError: 20000'u64

# --- P2P identity ---------------------------------------------------------

proc setP2PName*(name: string) =
  ## This process's P2P group name. It is what peers see via LF_Get_P2P_Name
  ## on inbound requests, and what P2PNAME_* addressing routes by.
  ## NOT the same as reading a sender's name from an input handle.
  setOption("LF_P2P_name", name)

proc p2pName*(): string = getOption("LF_P2P_name")

# --- Data handle pool -----------------------------------------------------

proc setDataHandleIdleTimeout*(ms: uint64) = setOption("DataHandle_Idle_Timeout", $ms)
proc dataHandleIdleTimeout*(): uint64 =
  let s = getOption("DataHandle_Idle_Timeout")
  try: parseBiggestUInt(s).uint64 except CatchableError: 600000'u64

proc setDataHandlePoolScanInterval*(ms: uint64) =
  setOption("DataHandle_Pool_Scan_Interval", $ms)
proc dataHandlePoolScanInterval*(): uint64 =
  let s = getOption("DataHandle_Pool_Scan_Interval")
  try: parseBiggestUInt(s).uint64 except CatchableError: 5000'u64

# --- One-way notify flush ------------------------------------------------

proc setNoReponseCmdNullFlushThreshold*(n: int) =
  ## NOTE: the key really is spelled "Reponse" (one 's') in the library.
  ## Preserved verbatim so the option actually takes effect.
  setOption("No_Reponse_Cmd_NULL_Flush_Threshold", $n)

proc noReponseCmdNullFlushThreshold*(): int =
  try: parseInt(getOption("No_Reponse_Cmd_NULL_Flush_Threshold"))
  except CatchableError: 0

# --- Composite convenience -----------------------------------------------

proc applyStandardClientProfile*(endpoint: string; waitReady = true; timeoutMs = 15000) =
  ## The option set every first-party binding applies before connecting as a
  ## client. Kept in one place so the cross-language demos stay identical:
  ##   * Quiet                 -- the library's own banner flood is noise here;
  ##   * Overlap_Connection    -- several clients may share one endpoint
  ##                              (this is what lets Node + Call + Service
  ##                              coexist on a single IPC name);
  ##   * Wait_Connection_ReadyOk -- PrepareDone blocks until the tunnel is up;
  ##   * Wait_Connection_Timeout -- bounded, so a missing coordinator fails in
  ##                              15 s instead of hanging forever.
  setQuiet(true)
  setOverlapConnection(true)
  setWaitConnectionReadyOk(waitReady)
  setWaitConnectionTimeout(uint64(timeoutMs))
  discard endpoint  # kept in the signature for call-site symmetry
