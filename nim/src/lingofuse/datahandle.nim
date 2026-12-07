## ---------------------------------------------------------------------------
## lingofuse/datahandle.nim -- RAII-flavoured wrapper around TDataHnd.
##
## OWNERSHIP MODEL (mirrors the C contract exactly)
##
##   * A handle created with `newDataHandle` / `newPermanentDataHandle` is
##     owned by the CALLER and must be released with `close`.
##   * The handle returned by `call` / `localCall` is also caller-owned.
##   * The handle passed to an async result callback is FRAMEWORK-owned and
##     must be read inside the callback and never freed. This unit therefore
##     exposes `wrapBorrowed` for that case, whose `close` is a no-op.
##
## WHY A REF OBJECT AND NOT A VALUE OBJECT WITH `=destroy`
##
##   A value object with an `=destroy` hook would give automatic cleanup, but
##   it also forces us to either forbid copying (breaking `let x = y`, which
##   every Nim programmer expects to be legal) or implement deep-copy of a
##   shared C pointer (a double-free waiting to happen). A `ref object` plus
##   an explicit `close` matches what every other first-party binding does
##   (Go's `defer h.Close()`, Ruby's block form, C++'s RAII handle) and keeps
##   the ownership visible at the call site. `withData` below gives the
##   scope-bounded ergonomics without hiding the ownership rule.
##
## ERROR POLICY
##
##   Every typed reader/writer raises `LfIoError` on a short read/write.
##   A short read means the peer sent a different wire shape than we expected,
##   which is a real interop bug and must never be silently ignored: silently
##   returning 0 is how cross-language payload mismatches turn into wrong
##   business data instead of a loud failure.
## ---------------------------------------------------------------------------

import ./sys
import ./errors

export TP2P_UID

type
  DataHandle* = ref object
    ## Wrapper around an opaque TDataHnd. `ownsHandle` is false for handles
    ## borrowed from the framework (async result callbacks).
    hnd*: TDataHnd
    ownsHandle: bool
    apiName*: string

# ---------------------------------------------------------------------------
# Construction / destruction
# ---------------------------------------------------------------------------

proc newDataHandle*(apiName: string): DataHandle =
  ## Creates an auto-recycled handle bound to `apiName`.
  ## The name must match the API name the payload is addressed to; it is what
  ## the receiving side sees in diagnostics.
  let h = LF_CreateData(apiName.cstring)
  if h == nil:
    lfRaise LfHandleError, "LF_CreateData returned nil for api '" & apiName & "'"
  result = DataHandle(hnd: h, ownsHandle: true, apiName: apiName)

proc newPermanentDataHandle*(apiName: string): DataHandle =
  ## Creates a permanent handle: excluded from the 10-minute idle reclaimer and
  ## released synchronously by `close`. Use for long-lived templates/scratch
  ## buffers; use `newDataHandle` for one-shot payloads.
  let h = LF_CreateData_Permanent(apiName.cstring)
  if h == nil:
    lfRaise LfHandleError, "LF_CreateData_Permanent returned nil for api '" & apiName & "'"
  result = DataHandle(hnd: h, ownsHandle: true, apiName: apiName)

proc wrapBorrowed*(h: TDataHnd; apiName = ""): DataHandle =
  ## Wraps a framework-owned handle without taking ownership.
  ## Calling `close` on the result is a no-op by design, so an async callback
  ## cannot accidentally double-free the result the library is about to
  ## release itself.
  DataHandle(hnd: h, ownsHandle: false, apiName: apiName)

proc wrapOwned*(h: TDataHnd; apiName = ""): DataHandle =
  ## Wraps a CALLER-OWNED handle, e.g. the one returned by LF_Call /
  ## LF_LocalCall. `close` frees it. Kept separate from `wrapBorrowed` so the
  ## ownership decision is always explicit at the call site.
  DataHandle(hnd: h, ownsHandle: true, apiName: apiName)

proc close*(h: DataHandle) =
  ## Releases the handle when this wrapper owns it.
  ##
  ## IDEMPOTENT: calling it twice is harmless. This matters because `close`
  ## is typically invoked both explicitly and from a `defer`.
  ##
  ## NOTE: before the simulated main thread is running (i.e. before the first
  ## successful `prepareDone`) LF_FreeData is a documented no-op. The handle
  ## then lives until process exit; that is a library property, not a leak we
  ## introduce here.
  if h == nil or h.hnd == nil: return
  if h.ownsHandle:
    LF_FreeData(h.hnd)
  h.hnd = nil

proc isNil*(h: DataHandle): bool {.inline.} =
  h == nil or h.hnd == nil

template withData*(apiName: string; body: untyped) =
  ## Scope-bounded helper:
  ##   withData "add":
  ##     h.writeInt32 1
  ##     h.writeInt32 2
  ## The handle is always released, even when `body` raises.
  block:
    let h {.inject.} = newDataHandle(apiName)
    try:
      body
    finally:
      h.close()

# ---------------------------------------------------------------------------
# Raw buffer state
# ---------------------------------------------------------------------------

proc check*(h: DataHandle) {.inline.} =
  if h.isNil:
    lfRaise LfHandleError, "operation on a nil or already-closed DataHandle"

proc pos*(h: DataHandle): int64 =
  h.check
  LF_GetPos(h.hnd)

proc `pos=`*(h: DataHandle; value: int64) =
  h.check
  LF_SetPos(h.hnd, value)

proc size*(h: DataHandle): int64 =
  h.check
  LF_GetSize(h.hnd)

proc `size=`*(h: DataHandle; value: int64) =
  h.check
  LF_SetSize(h.hnd, value)

proc buffer*(h: DataHandle): pointer =
  ## Internal buffer pointer. Valid until the handle is resized or closed.
  h.check
  LF_GetBuffer(h.hnd)

proc writeBuffer*(h: DataHandle; src: pointer; count: int) =
  ## Raw append of `count` bytes at the current position.
  h.check
  if count <= 0: return
  if LF_WriteBuffer(h.hnd, src, int64(count)) != int64(count):
    lfRaise LfIoError, "WriteBuffer short write (" & $count & " bytes)"

proc readBuffer*(h: DataHandle; dst: pointer; count: int): int =
  ## Raw read of at most `count` bytes from the current position.
  ## Returns the number of bytes actually read, so callers that need
  ## "read whatever is left" semantics do not need to know the size first.
  h.check
  if count <= 0: return 0
  int(LF_ReadBuffer(h.hnd, dst, int64(count)))

proc resetCursor*(h: DataHandle) =
  ## Rewinds to the start without touching the payload.
  h.pos = 0

# ---------------------------------------------------------------------------
# Typed writers
# ---------------------------------------------------------------------------

proc writeInt8*(h: DataHandle; v: int8) =
  h.check
  if not lfWriteInt8(h.hnd, v): lfRaise LfIoError, "writeInt8 failed"

proc writeUInt8*(h: DataHandle; v: uint8) =
  h.check
  if not lfWriteUInt8(h.hnd, v): lfRaise LfIoError, "writeUInt8 failed"

proc writeInt16*(h: DataHandle; v: int16) =
  h.check
  if not lfWriteInt16(h.hnd, v): lfRaise LfIoError, "writeInt16 failed"

proc writeUInt16*(h: DataHandle; v: uint16) =
  h.check
  if not lfWriteUInt16(h.hnd, v): lfRaise LfIoError, "writeUInt16 failed"

proc writeInt32*(h: DataHandle; v: int32) =
  h.check
  if not lfWriteInt32(h.hnd, v): lfRaise LfIoError, "writeInt32 failed"

proc writeUInt32*(h: DataHandle; v: uint32) =
  h.check
  if not lfWriteUInt32(h.hnd, v): lfRaise LfIoError, "writeUInt32 failed"

proc writeInt64*(h: DataHandle; v: int64) =
  h.check
  if not lfWriteInt64(h.hnd, v): lfRaise LfIoError, "writeInt64 failed"

proc writeUInt64*(h: DataHandle; v: uint64) =
  h.check
  if not lfWriteUInt64(h.hnd, v): lfRaise LfIoError, "writeUInt64 failed"

proc writeSingle*(h: DataHandle; v: float32) =
  h.check
  if not lfWriteSingle(h.hnd, v): lfRaise LfIoError, "writeSingle failed"

proc writeDouble*(h: DataHandle; v: float64) =
  h.check
  if not lfWriteDouble(h.hnd, v): lfRaise LfIoError, "writeDouble failed"

proc writeString*(h: DataHandle; v: string) =
  ## UTF-8 + one trailing NUL. Empty string still writes the NUL.
  h.check
  if not lfWriteString(h.hnd, v): lfRaise LfIoError, "writeString failed"

proc writeStringBytes*(h: DataHandle; data: pointer; length: int) =
  ## Raw bytes + one trailing NUL; embedded NUL bytes are preserved.
  h.check
  if not lfWriteStringBytes(h.hnd, data, length):
    lfRaise LfIoError, "writeStringBytes failed"

proc writeUid*(h: DataHandle; uid: TP2P_UID) =
  ## Fixed 32 bytes, no terminator.
  h.check
  if not lfWriteUid(h.hnd, uid): lfRaise LfIoError, "writeUid failed"

# ---------------------------------------------------------------------------
# Typed readers
# ---------------------------------------------------------------------------

proc readInt8*(h: DataHandle): int8 =
  h.check
  if not lfReadInt8(h.hnd, addr result): lfRaise LfIoError, "readInt8 failed"

proc readUInt8*(h: DataHandle): uint8 =
  h.check
  if not lfReadUInt8(h.hnd, addr result): lfRaise LfIoError, "readUInt8 failed"

proc readInt16*(h: DataHandle): int16 =
  h.check
  if not lfReadInt16(h.hnd, addr result): lfRaise LfIoError, "readInt16 failed"

proc readUInt16*(h: DataHandle): uint16 =
  h.check
  if not lfReadUInt16(h.hnd, addr result): lfRaise LfIoError, "readUInt16 failed"

proc readInt32*(h: DataHandle): int32 =
  h.check
  if not lfReadInt32(h.hnd, addr result): lfRaise LfIoError, "readInt32 failed"

proc readUInt32*(h: DataHandle): uint32 =
  h.check
  if not lfReadUInt32(h.hnd, addr result): lfRaise LfIoError, "readUInt32 failed"

proc readInt64*(h: DataHandle): int64 =
  h.check
  if not lfReadInt64(h.hnd, addr result): lfRaise LfIoError, "readInt64 failed"

proc readUInt64*(h: DataHandle): uint64 =
  h.check
  if not lfReadUInt64(h.hnd, addr result): lfRaise LfIoError, "readUInt64 failed"

proc readSingle*(h: DataHandle): float32 =
  h.check
  if not lfReadSingle(h.hnd, addr result): lfRaise LfIoError, "readSingle failed"

proc readDouble*(h: DataHandle): float64 =
  h.check
  if not lfReadDouble(h.hnd, addr result): lfRaise LfIoError, "readDouble failed"

proc readString*(h: DataHandle): string =
  ## Reads up to the first NUL (fault-tolerant, see lfReadStringBytes).
  h.check
  lfReadString(h.hnd)

proc readStringBytes*(h: DataHandle): seq[byte] =
  h.check
  lfReadStringBytes(h.hnd)

proc readUid*(h: DataHandle): TP2P_UID =
  h.check
  if not lfReadUid(h.hnd, addr result): lfRaise LfIoError, "readUid failed"

# ---------------------------------------------------------------------------
# Connection identity carried into every inbound request
# ---------------------------------------------------------------------------
#
# IMPORTANT: these two read SIDE DATA stamped by the SENDER's transport layer.
# They are only meaningful on an INPUT handle (the `input` argument of a
# callback, or a locally dispatched request). On a handle we created ourselves
# or on an OUTPUT handle they return a zero UID / empty string, because there
# is no sender. See LingoFuse.h, "SIDE-DATA SEMANTICS".

proc callerUid*(h: DataHandle): TP2P_UID =
  ## 32-byte identity of the peer that sent this request.
  ## The library returns a transient pointer, so the bytes are copied here
  ## immediately, before the ~5 s auto-free window can expire.
  h.check
  # `result` is already zero-initialised by Nim; only overwrite it when the
  # library actually produced a pointer, so a failure keeps the documented
  # null UID instead of leaving whatever was on the stack.
  let p = LF_Get_P2P_UID(h.hnd)
  if p != nil:
    copyMem(addr result.bytes[0], p, 32)

proc callerName*(h: DataHandle): string =
  ## P2P group name of the sender, or "" when the sender has none.
  ## Copied immediately for the same transient-buffer reason as above.
  h.check
  let p = LF_Get_P2P_Name(h.hnd)
  if p != nil: $p else: ""

proc isZero*(uid: TP2P_UID): bool =
  ## True when every octet is zero (the "null UID" the library returns when
  ## there is no sender side data).
  for b in uid.bytes:
    if b != 0'u8: return false
  true

proc toHex*(uid: TP2P_UID): string =
  ## Canonical uppercase hex rendering, handy for logs and test output.
  const Hex = "0123456789ABCDEF"
  result = newString(64)
  for i in 0 ..< 32:
    result[i * 2] = Hex[int(uid.bytes[i]) shr 4]
    result[i * 2 + 1] = Hex[int(uid.bytes[i]) and 0x0F]

proc `$`*(uid: TP2P_UID): string = uid.toHex
