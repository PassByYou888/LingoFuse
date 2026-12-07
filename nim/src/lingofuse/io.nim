## ---------------------------------------------------------------------------
## lingofuse/io.nim -- unified JSON / string / byte I/O on top of DataHandle.
##
## WHY THIS UNIT EXISTS
##
## LingoFuse does not serialize anything for you: a payload is a byte buffer and
## every binding is free to put whatever it likes there. In practice almost all
## first-party bindings offer the same two conventions, and cross-language
## payloads only interoperate if both sides agree on them:
##
##   * JSON mode   -- a compact UTF-8 JSON document, terminated by one NUL.
##   * binary mode -- a fixed little-endian field sequence (see the Cross demo).
##
## This unit implements the JSON convention with exactly the properties the
## other bindings produce, so a Nim peer can talk to Python / C++ / Pascal
## without a translation layer:
##
##   1. COMPACT. No spaces or newlines. (`$JsonNode` in `std/json` is already
##      compact -- `pretty` is opt-in.)
##   2. NO \uXXXX ESCAPES. Non-ASCII characters stay as raw UTF-8 bytes.
##      `std/json` escapes only ", \\ and control characters (< 0x20), which is
##      precisely the contract; it never emits \u for a CJK character.
##   3. ONE TRAILING NUL when written as a string frame.
##   4. FAULT-TOLERANT READ. A payload without the trailing NUL (for example a
##      raw HTTP-bridge POST body) is still readable; see lfReadStringBytes.
##
## `validateWireJson` exists because a broken JSON mode is the single most
## common cross-language defect: someone writes pretty-printed JSON, or a
## different library escapes non-ASCII, and the failure only shows up as a
## parse error on the far side. The check catches it at the source.
## ---------------------------------------------------------------------------

import std/json
import ./datahandle
import ./errors

export json

const
  ## Wire-format constants, kept here so tests and user code share one source.
  LfNulByte* = 0'u8
  LfEncoding* = "UTF-8"

# ---------------------------------------------------------------------------
# String-level JSON helpers
# ---------------------------------------------------------------------------

proc dumps*(node: JsonNode): string =
  ## Compact JSON, matching what every other binding puts on the wire.
  ## `$` on a JsonNode is the compact form; do not use `pretty` here.
  result = $node

proc loads*(text: string): JsonNode =
  ## Strict parse. Raises `JsonParsingError` on malformed input -- a
  ## deliberately different failure mode from `tryLoads`, because a caller
  ## that uses `loads` wants to know that the peer sent garbage.
  result = parseJson(text)

proc tryLoads*(text: string): tuple[ok: bool, node: JsonNode] =
  ## Non-raising parse, for tolerant paths (probing a peer, draining a queue).
  try:
    result = (true, parseJson(text))
  except JsonParsingError:
    result = (false, nil)

# ---------------------------------------------------------------------------
# Wire-shape validation
# ---------------------------------------------------------------------------

proc validateWireJson*(text: string): tuple[ok: bool, reason: string] =
  ## Checks the two invariants that break cross-language JSON interop.
  ##
  ## Scans the document and reports:
  ##   * `\u` escape sequences outside of a JSON string context -- these
  ##     indicate a serializer that escapes non-ASCII (e.g. some Python
  ##     `ensure_ascii=True` configurations) and the C4 side will still parse
  ##     it, but the resulting string differs byte-for-byte from what a
  ##     native-UTF-8 peer produced, which breaks signature/hash comparisons;
  ##   * a NUL byte embedded in the text.
  ##
  ## Returns ok=true when the document is clean. It does NOT validate JSON
  ## syntax -- use `loads` for that.
  var inString = false
  var i = 0
  while i < text.len:
    let c = text[i]
    if inString:
      if c == '\\':
        if i + 1 < text.len and text[i + 1] == 'u':
          return (false, "\\uXXXX escape at offset " & $i &
            " (peer escaped a non-ASCII character; expected raw UTF-8)")
        inc i, 2
        continue
      elif c == '"':
        inString = false
    else:
      if c == '"':
        inString = true
      elif c == '\0':
        return (false, "embedded NUL byte at offset " & $i)
    inc i
  (true, "")

# ---------------------------------------------------------------------------
# Handle-level JSON I/O
# ---------------------------------------------------------------------------

proc writeJson*(h: DataHandle; node: JsonNode) =
  ## Writes a compact JSON document as a NUL-terminated UTF-8 string frame.
  ## This is the form every other binding reads with its `read_json`.
  h.writeString(dumps(node))

proc writeJsonText*(h: DataHandle; text: string) =
  ## Writes an already-serialized JSON document verbatim (plus the NUL frame).
  ## Useful when the caller owns its own serializer or has to preserve an
  ## exact byte layout produced elsewhere.
  h.writeString(text)

proc writeJsonBytes*(h: DataHandle; text: string) =
  ## Writes JSON as RAW bytes with NO trailing NUL. Use this only when the
  ## receiving side is known to read a fixed byte count (the HTTP bridge does
  ## this); NUL-framed readers also accept it thanks to the fault-tolerant
  ## read path, but the extra byte is cheaper than the ambiguity.
  if text.len > 0:
    h.writeBuffer(unsafeAddr text[0], text.len)

proc readJsonText*(h: DataHandle): string =
  ## Reads the frame as bytes up to the first NUL (or the end of the buffer)
  ## and returns it as text. UTF-8 is not validated here; `readJson` does the
  ## parse and therefore catches malformed input.
  h.readString

proc readJson*(h: DataHandle): JsonNode =
  ## Reads a JSON payload and parses it.
  ## Raises `LfIoError` -- not `JsonParsingError` -- when the payload is not
  ## valid JSON, because from the caller's point of view the failure is a
  ## wire/protocol problem on the RPC boundary, not a local syntax mistake.
  let text = h.readString
  try:
    result = parseJson(text)
  except JsonParsingError as e:
    lfRaise LfIoError, "payload is not valid JSON (" & e.msg & "); first 80 bytes: " &
      text[0 ..< min(80, text.len)]

proc tryReadJson*(h: DataHandle): tuple[ok: bool, node: JsonNode] =
  ## Tolerant variant: returns ok=false instead of raising.
  let text = h.readString
  tryLoads(text)

# ---------------------------------------------------------------------------
# Byte-frame helpers
# ---------------------------------------------------------------------------

proc writeBytes*(h: DataHandle; data: openArray[byte]) =
  ## Raw append of a byte sequence, no terminator.
  if data.len > 0:
    h.writeBuffer(unsafeAddr data[0], data.len)

proc writeByteString*(h: DataHandle; data: openArray[byte]) =
  ## Byte sequence followed by one NUL (the `LF_WriteStringBytes` contract).
  ## Unlike a string frame, embedded NUL bytes inside `data` survive.
  if data.len > 0:
    h.writeStringBytes(unsafeAddr data[0], data.len)
  else:
    h.writeStringBytes(nil, 0)

proc readBytes*(h: DataHandle): seq[byte] =
  ## Reads everything from the current position to the end of the buffer.
  ## This is the natural counterpart of `writeBytes` when the payload length
  ## is not known to the reader, which is the normal case for binary frames.
  result = newSeq[byte](0)
  var chunk: array[4096, byte]
  while true:
    let n = h.readBuffer(addr chunk[0], chunk.len)
    if n <= 0: break
    let base = result.len
    result.setLen(base + n)
    copyMem(addr result[base], addr chunk[0], n)
