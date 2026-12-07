## ---------------------------------------------------------------------------
## lingofuse/sys.nim -- the raw C ABI layer.
##
## This unit is the ONLY place in the Nim binding that talks to
## LingoFuse64.dll directly. Everything above it (DataHandle, AppHandle,
## framework, io, async...) is written in terms of this unit.
##
## DESIGN NOTES
##
## 1. Lazy loading.
##    Every proc uses `{.dynlib.}`, so the DLL is resolved by the OS the first
##    time a proc is invoked, not when the program starts. On Windows the
##    loader searches (a) the directory of the running executable and
##    (b) the system search path, which is exactly the resolution order the
##    official C wrapper uses. No import library and no absolute path is
##    required: dropping LingoFuse64.dll next to the .exe, or adding the
##    LingoFuse `Binary` directory to PATH, is enough.
##
##    Consequence: if the DLL is missing, the failure surfaces at the FIRST
##    call as a Nim `LibraryError`, not at process start. `isLoaded()` below
##    turns that into a clean boolean so callers can print a proper message.
##
## 2. Nim keyword collision.
##    The C parameter is called `method_name`. `method` is a Nim keyword, so
##    the Nim-side parameter is `methodName`. `importc` keeps the real C
##    symbol name, so the ABI is unaffected.
##
## 3. Helper functions are NOT exported by the DLL.
##    The C header (`LingoFuse.h`) implements LF_WriteInt32 / LF_ReadString /
##    LF_WriteUid and friends as a C wrapper on top of LF_WriteBuffer /
##    LF_ReadBuffer. Those symbols therefore do NOT exist inside the DLL and
##    must be re-implemented here, with byte-for-byte identical semantics.
##    See the "Typed I/O helpers" section at the bottom of this file.
##
## 4. Endianness.
##    The wire format is little-endian for every multi-byte scalar and UTF-8
##    with a single trailing NUL for every string. The helpers below encode
##    explicitly through `std/endians` rather than relying on the host being
##    little-endian, so a big-endian host would still emit a correct wire.
## ---------------------------------------------------------------------------

import std/endians

const
  ## Overridable at compile time with `-d:lfDllName=liblingofuse.so`.
  ## The default matches the Windows x64 prebuilt shipped in `Binary/`.
  lfDllName* {.strdefine.} = "LingoFuse64.dll"

# ===========================================================================
# Opaque handle types and wire-level value types
# ===========================================================================

type
  ## Opaque data handle: a binary buffer tagged with an API name.
  TDataHnd* = pointer
  ## Opaque application handle: groups a set of registered APIs.
  TAppHnd* = pointer

  ## 32-byte peer identity.
  ##
  ## ABI CRITICAL: this value plays TWO different roles in the C ABI and they
  ## must not be conflated (see LingoFuse.h, "UID TYPE"):
  ##   * ARGUMENT role  -- passed BY VALUE (LF_UID_Call, LF_Check_UID, ...).
  ##     On x86-64 a >16-byte aggregate is passed on the stack, and both FPC
  ##     and GCC classify a 32-byte struct the same way, so `{.bycopy.}`
  ##     reproduces the Pascal `array[0..31] of Byte` layout exactly.
  ##   * RETURN role    -- LF_Get_P2P_UID returns a POINTER to this struct,
  ##     owned by the library and auto-freed after ~5 seconds.
  TP2P_UID* {.bycopy.} = object
    bytes*: array[32, uint8]

  ## Call-mode callback (request/response).
  ## Runs on a C4 worker thread; MUST NOT call blocking LF functions.
  LfCallFunc* = proc (trigger: pointer; input: TDataHnd; output: TDataHnd) {.cdecl.}

  ## Notify-mode callback (one-way).
  LfNotifyFunc* = proc (trigger: pointer; input: TDataHnd) {.cdecl.}

  ## Connect/disconnect callback. The endpoint string is valid only during
  ## the call. (`addr` is a Nim keyword, hence `endpointAddr`.)
  LfNetworkEventFunc* = proc (endpointAddr: cstring) {.cdecl.}

  ## Async result callback. `result` is OWNED BY THE FRAMEWORK and is
  ## released immediately after the callback returns.
  LfAsyncCallOnResult* = proc (data: pointer; result: TDataHnd) {.cdecl.}

# ===========================================================================
# Exported C ABI (59 functions)
# ===========================================================================

# --- Data handles (12) -----------------------------------------------------

proc LF_CreateData*(methodName: cstring): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_CreateData".}
proc LF_CreateData_Permanent*(methodName: cstring): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_CreateData_Permanent".}
proc LF_FreeData*(hnd: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_FreeData".}
proc LF_GetBuffer*(hnd: TDataHnd): pointer {.cdecl, dynlib: lfDllName, importc: "LF_GetBuffer".}
proc LF_WriteBuffer*(hnd: TDataHnd; buff: pointer; size: int64): int64 {.cdecl, dynlib: lfDllName, importc: "LF_WriteBuffer".}
proc LF_ReadBuffer*(hnd: TDataHnd; buff: pointer; size: int64): int64 {.cdecl, dynlib: lfDllName, importc: "LF_ReadBuffer".}
proc LF_GetPos*(hnd: TDataHnd): int64 {.cdecl, dynlib: lfDllName, importc: "LF_GetPos".}
proc LF_SetPos*(hnd: TDataHnd; pos: int64) {.cdecl, dynlib: lfDllName, importc: "LF_SetPos".}
proc LF_GetSize*(hnd: TDataHnd): int64 {.cdecl, dynlib: lfDllName, importc: "LF_GetSize".}
proc LF_SetSize*(hnd: TDataHnd; size: int64) {.cdecl, dynlib: lfDllName, importc: "LF_SetSize".}
proc LF_Get_P2P_UID*(hnd: TDataHnd): ptr TP2P_UID {.cdecl, dynlib: lfDllName, importc: "LF_Get_P2P_UID".}
proc LF_Get_P2P_Name*(hnd: TDataHnd): cstring {.cdecl, dynlib: lfDllName, importc: "LF_Get_P2P_Name".}

# --- Application handles (5) ----------------------------------------------

proc LF_CreateApp*(appName, desc: cstring): TAppHnd {.cdecl, dynlib: lfDllName, importc: "LF_CreateApp".}
proc LF_FreeApp*(appHnd: TAppHnd) {.cdecl, dynlib: lfDllName, importc: "LF_FreeApp".}
proc LF_Generate_AppName*(): cstring {.cdecl, dynlib: lfDllName, importc: "LF_Generate_AppName".}
proc LF_Get_AppName*(appHnd: TAppHnd): cstring {.cdecl, dynlib: lfDllName, importc: "LF_Get_AppName".}
proc LF_BindApp*(appHnd: TAppHnd): cint {.cdecl, dynlib: lfDllName, importc: "LF_BindApp".}

# --- API registration, app bound (3) --------------------------------------

proc LF_RegisterCall*(appHnd: TAppHnd; methodName, desc: cstring; trigger: pointer; onCall: LfCallFunc): cint {.cdecl, dynlib: lfDllName, importc: "LF_RegisterCall".}
proc LF_RegisterNotify*(appHnd: TAppHnd; methodName, desc: cstring; trigger: pointer; onNotify: LfNotifyFunc): cint {.cdecl, dynlib: lfDllName, importc: "LF_RegisterNotify".}
proc LF_Unregister*(appHnd: TAppHnd; methodName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_Unregister".}

# --- API registration, process-wide P2P (3) -------------------------------

proc LF_Register_P2P_Call*(methodName, desc: cstring; trigger: pointer; onCall: LfCallFunc): cint {.cdecl, dynlib: lfDllName, importc: "LF_Register_P2P_Call".}
proc LF_Register_P2P_Notify*(methodName, desc: cstring; trigger: pointer; onNotify: LfNotifyFunc): cint {.cdecl, dynlib: lfDllName, importc: "LF_Register_P2P_Notify".}
proc LF_Unregister_P2P*(methodName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_Unregister_P2P".}

# --- Local execution (2) --------------------------------------------------

proc LF_LocalCall*(appHnd: TAppHnd; param: TDataHnd): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_LocalCall".}
proc LF_LocalNotify*(appHnd: TAppHnd; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_LocalNotify".}

# --- Network preparation (5) ----------------------------------------------

proc LF_PrepareService*(listeningAddr, physicsAddr: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_PrepareService".}
proc LF_PrepareClient*(physicsAddr: cstring; appHnd: TAppHnd): cint {.cdecl, dynlib: lfDllName, importc: "LF_PrepareClient".}
proc LF_ResetPrepare*() {.cdecl, dynlib: lfDllName, importc: "LF_ResetPrepare".}
proc LF_PrepareDone*(): cint {.cdecl, dynlib: lfDllName, importc: "LF_PrepareDone".}
proc LF_ExitMainThread*() {.cdecl, dynlib: lfDllName, importc: "LF_ExitMainThread".}

# --- Remote invocation by app name (5) ------------------------------------

proc LF_Call*(appName: cstring; param: TDataHnd; timeoutMs: uint64): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_Call".}
proc LF_Async_Call*(appName: cstring; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_Async_Call".}
proc LF_Async_Sequenced_Call*(appName: cstring; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_Async_Sequenced_Call".}
proc LF_Notify*(appName: cstring; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_Notify".}
proc LF_Sequenced_Notify*(appName: cstring; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_Sequenced_Notify".}

# --- Remote invocation by UID (5) -----------------------------------------

proc LF_UID_Call*(uid: TP2P_UID; param: TDataHnd; timeoutMs: uint64): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_UID_Call".}
proc LF_UID_Async_Call*(uid: TP2P_UID; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_UID_Async_Call".}
proc LF_UID_Async_Sequenced_Call*(uid: TP2P_UID; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_UID_Async_Sequenced_Call".}
proc LF_UID_Notify*(uid: TP2P_UID; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_UID_Notify".}
proc LF_UID_Sequenced_Notify*(uid: TP2P_UID; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_UID_Sequenced_Notify".}

# --- Remote invocation by P2P group name (5) ------------------------------

proc LF_P2PNAME_Call*(p2pName: cstring; param: TDataHnd; timeoutMs: uint64): TDataHnd {.cdecl, dynlib: lfDllName, importc: "LF_P2PNAME_Call".}
proc LF_P2PNAME_Async_Call*(p2pName: cstring; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_P2PNAME_Async_Call".}
proc LF_P2PNAME_Async_Sequenced_Call*(p2pName: cstring; param: TDataHnd; data: pointer; onResult: LfAsyncCallOnResult): cint {.cdecl, dynlib: lfDllName, importc: "LF_P2PNAME_Async_Sequenced_Call".}
proc LF_P2PNAME_Notify*(p2pName: cstring; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_P2PNAME_Notify".}
proc LF_P2PNAME_Sequenced_Notify*(p2pName: cstring; param: TDataHnd) {.cdecl, dynlib: lfDllName, importc: "LF_P2PNAME_Sequenced_Notify".}

# --- Queries (7) ----------------------------------------------------------

proc LF_CheckMainThread*(): cint {.cdecl, dynlib: lfDllName, importc: "LF_CheckMainThread".}
proc LF_CheckApp*(appName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_CheckApp".}
proc LF_CheckApi*(appName, apiName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_CheckApi".}
proc LF_Check_UID*(uid: TP2P_UID): cint {.cdecl, dynlib: lfDllName, importc: "LF_Check_UID".}
proc LF_Check_UID_Api*(uid: TP2P_UID; apiName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_Check_UID_Api".}
proc LF_Check_P2PNAME*(p2pName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_Check_P2PNAME".}
proc LF_Check_P2PNAME_Api*(p2pName, apiName: cstring): cint {.cdecl, dynlib: lfDllName, importc: "LF_Check_P2PNAME_Api".}

# --- Options (2) ----------------------------------------------------------

proc LF_SetOption*(option, value: cstring) {.cdecl, dynlib: lfDllName, importc: "LF_SetOption".}
proc LF_GetOption*(option: cstring): cstring {.cdecl, dynlib: lfDllName, importc: "LF_GetOption".}

# --- Status (3) -----------------------------------------------------------

proc LF_GetStatusCount*(): cint {.cdecl, dynlib: lfDllName, importc: "LF_GetStatusCount".}
proc LF_GetStatus*(): cstring {.cdecl, dynlib: lfDllName, importc: "LF_GetStatus".}
proc LF_PostStatus*(status: cstring) {.cdecl, dynlib: lfDllName, importc: "LF_PostStatus".}

# --- Network events (1) ---------------------------------------------------

proc LF_Set_Network_Event*(onConnect, onDisconnect: LfNetworkEventFunc) {.cdecl, dynlib: lfDllName, importc: "LF_Set_Network_Event".}

# --- Shutdown (1) ---------------------------------------------------------

proc LF_Shutdown*() {.cdecl, dynlib: lfDllName, importc: "LF_Shutdown".}

# ===========================================================================
# Library presence probe
# ===========================================================================

proc isLoaded*(): bool =
  ## Returns true when the dynamic library can be resolved and a trivial
  ## export is callable.
  ##
  ## LF_CheckMainThread is used as the probe because it has no side effects
  ## and is safe to invoke before any preparation has happened. Without this
  ## wrapper the very first real call would raise `LibraryError` from inside
  ## a deeply nested context, which is a poor failure mode for a CLI tool.
  try:
    discard LF_CheckMainThread()
    result = true
  except LibraryError:
    result = false

# ===========================================================================
# Typed I/O helpers (mirrors LingoFuse.h; NOT exported by the DLL)
# ===========================================================================
#
# Every helper writes/reads at the handle's current position and advances it,
# exactly like LF_WriteBuffer / LF_ReadBuffer. Return value convention follows
# the C wrapper: 1 on success, 0 on failure, so that callers can chain checks
# without exceptions on the hot path.

proc lfWriteRaw(hnd: TDataHnd; src: pointer; size: int): bool {.inline.} =
  ## Single funnel for every write helper: writes exactly `size` bytes at the
  ## current position. A short write means the handle is invalid.
  LF_WriteBuffer(hnd, src, int64(size)) == int64(size)

proc lfReadRaw(hnd: TDataHnd; dst: pointer; size: int): bool {.inline.} =
  ## Single funnel for every read helper. A short read leaves the handle in an
  ## undefined position, so the caller must treat it as a hard failure.
  LF_ReadBuffer(hnd, dst, int64(size)) == int64(size)

# --- integer / float writers ----------------------------------------------

proc lfWriteInt8*(hnd: TDataHnd; value: int8): bool =
  var b = value
  lfWriteRaw(hnd, addr b, 1)

proc lfWriteUInt8*(hnd: TDataHnd; value: uint8): bool =
  var b = value
  lfWriteRaw(hnd, addr b, 1)

proc lfWriteInt16*(hnd: TDataHnd; value: int16): bool =
  var b: uint16
  littleEndian16(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 2)

proc lfWriteUInt16*(hnd: TDataHnd; value: uint16): bool =
  var b: uint16
  littleEndian16(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 2)

proc lfWriteInt32*(hnd: TDataHnd; value: int32): bool =
  var b: uint32
  littleEndian32(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 4)

proc lfWriteUInt32*(hnd: TDataHnd; value: uint32): bool =
  var b: uint32
  littleEndian32(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 4)

proc lfWriteInt64*(hnd: TDataHnd; value: int64): bool =
  var b: uint64
  littleEndian64(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 8)

proc lfWriteUInt64*(hnd: TDataHnd; value: uint64): bool =
  var b: uint64
  littleEndian64(addr b, unsafeAddr value)
  lfWriteRaw(hnd, addr b, 8)

proc lfWriteSingle*(hnd: TDataHnd; value: float32): bool =
  ## IEEE-754 binary32, little-endian. Reinterpreting through uint32 avoids
  ## any dependency on the host float byte order.
  var bits: uint32
  copyMem(addr bits, unsafeAddr value, 4)
  var b: uint32
  littleEndian32(addr b, addr bits)
  lfWriteRaw(hnd, addr b, 4)

proc lfWriteDouble*(hnd: TDataHnd; value: float64): bool =
  var bits: uint64
  copyMem(addr bits, unsafeAddr value, 8)
  var b: uint64
  littleEndian64(addr b, addr bits)
  lfWriteRaw(hnd, addr b, 8)

# --- integer / float readers ----------------------------------------------

proc lfReadInt8*(hnd: TDataHnd; dst: ptr int8): bool =
  var b: int8
  if not lfReadRaw(hnd, addr b, 1): return false
  dst[] = b
  true

proc lfReadUInt8*(hnd: TDataHnd; dst: ptr uint8): bool =
  var b: uint8
  if not lfReadRaw(hnd, addr b, 1): return false
  dst[] = b
  true

proc lfReadInt16*(hnd: TDataHnd; dst: ptr int16): bool =
  var b: uint16
  if not lfReadRaw(hnd, addr b, 2): return false
  littleEndian16(cast[ptr uint16](dst), addr b)
  true

proc lfReadUInt16*(hnd: TDataHnd; dst: ptr uint16): bool =
  var b: uint16
  if not lfReadRaw(hnd, addr b, 2): return false
  littleEndian16(cast[ptr uint16](dst), addr b)
  true

proc lfReadInt32*(hnd: TDataHnd; dst: ptr int32): bool =
  var b: uint32
  if not lfReadRaw(hnd, addr b, 4): return false
  littleEndian32(cast[ptr uint32](dst), addr b)
  true

proc lfReadUInt32*(hnd: TDataHnd; dst: ptr uint32): bool =
  var b: uint32
  if not lfReadRaw(hnd, addr b, 4): return false
  littleEndian32(cast[ptr uint32](dst), addr b)
  true

proc lfReadInt64*(hnd: TDataHnd; dst: ptr int64): bool =
  var b: uint64
  if not lfReadRaw(hnd, addr b, 8): return false
  littleEndian64(cast[ptr uint64](dst), addr b)
  true

proc lfReadUInt64*(hnd: TDataHnd; dst: ptr uint64): bool =
  var b: uint64
  if not lfReadRaw(hnd, addr b, 8): return false
  littleEndian64(cast[ptr uint64](dst), addr b)
  true

proc lfReadSingle*(hnd: TDataHnd; dst: ptr float32): bool =
  var b: uint32
  if not lfReadRaw(hnd, addr b, 4): return false
  var bits: uint32
  littleEndian32(addr bits, addr b)
  copyMem(dst, addr bits, 4)
  true

proc lfReadDouble*(hnd: TDataHnd; dst: ptr float64): bool =
  var b: uint64
  if not lfReadRaw(hnd, addr b, 8): return false
  var bits: uint64
  littleEndian64(addr bits, addr b)
  copyMem(dst, addr bits, 8)
  true

# --- string writers -------------------------------------------------------

proc lfWriteString*(hnd: TDataHnd; value: string): bool =
  ## Writes `value` as UTF-8 followed by exactly one NUL byte.
  ## An empty string therefore writes a single 0x00 byte, which is what the
  ## wire contract requires (an empty string is NOT a zero-byte payload).
  let n = value.len
  if n > 0 and not lfWriteRaw(hnd, unsafeAddr value[0], n):
    return false
  var zero: uint8 = 0
  lfWriteRaw(hnd, addr zero, 1)

proc lfWriteStringBytes*(hnd: TDataHnd; data: pointer; length: int): bool =
  ## Writes exactly `length` raw bytes plus one NUL. Unlike lfWriteString this
  ## does not stop at embedded NUL bytes, matching LF_WriteStringBytes.
  if length > 0 and not lfWriteRaw(hnd, data, length):
    return false
  var zero: uint8 = 0
  lfWriteRaw(hnd, addr zero, 1)

proc lfWriteUid*(hnd: TDataHnd; uid: TP2P_UID): bool =
  ## Fixed 32-byte write, no terminator (matches Pascal
  ## `m64.WritePtr(@UID, SizeOf(TP2P_UID___))`).
  var u = uid
  lfWriteRaw(hnd, addr u.bytes[0], 32)

# --- string / uid readers -------------------------------------------------

proc lfReadStringBytes*(hnd: TDataHnd): seq[byte] =
  ## Reads up to the first NUL and returns the raw bytes.
  ##
  ## FAULT-TOLERANT CONTRACT (identical to Pascal LF_ReadString):
  ##   * if a NUL is found, return the bytes before it and advance past it;
  ##   * if no NUL exists before the end of the buffer, return ALL remaining
  ##     bytes and advance the cursor to (size + 1) -- one byte past the end.
  ##     This is what makes HTTP-bridge style payloads (raw JSON with no
  ##     terminator) readable at all; the library silently grows the buffer to
  ##     accommodate the +1 position.
  ##   * if the cursor is already at/after the end, return an empty seq.
  ##
  ## Implementation note: the scan is done in 4 KiB slices through
  ## LF_ReadBuffer so that the function never guesses the payload length and
  ## never reads outside the buffer it was given.
  result = @[]
  const Slice = 4096
  var chunk: array[Slice, byte]
  while true:
    let startPos = LF_GetPos(hnd)
    let total = LF_GetSize(hnd)
    if startPos >= total:
      break
    var want = total - startPos
    if want > Slice: want = Slice
    let got = LF_ReadBuffer(hnd, addr chunk[0], want)
    if got <= 0:
      break
    for i in 0 ..< int(got):
      if chunk[i] == 0'u8:
        # NUL found: rewind the handle to just past the terminator, because
        # the slice read may have consumed bytes beyond it.
        LF_SetPos(hnd, startPos + int64(i) + 1)
        return
      result.add chunk[i]
    if got < want:
      break
    if startPos + int64(got) >= total:
      # End of buffer with no NUL: reproduce the +1 advance explicitly.
      LF_SetPos(hnd, total + 1)
      break

proc lfReadString*(hnd: TDataHnd): string =
  ## String flavour of lfReadStringBytes. Bytes are copied verbatim; UTF-8 is
  ## NOT validated here (the C wrapper does not validate either).
  let raw = lfReadStringBytes(hnd)
  result = newString(raw.len)
  if raw.len > 0:
    copyMem(addr result[0], unsafeAddr raw[0], raw.len)

proc lfReadUid*(hnd: TDataHnd; dst: ptr TP2P_UID): bool =
  ## Fixed 32-byte read, symmetric with lfWriteUid.
  lfReadRaw(hnd, addr dst[].bytes[0], 32)
