## ---------------------------------------------------------------------------
## tests/test_io.nim -- the JSON wire contract shared with other languages.
##
## A JSON-mode defect is the most common cross-language break, and it never
## shows up as an exception on the producing side: it shows up as a parse error
## on the consuming side hours later. These assertions pin the three properties
## that matter:
##
##   1. compact output (no pretty whitespace),
##   2. raw UTF-8 for non-ASCII (no \uXXXX escapes),
##   3. one trailing NUL on a string frame, and a tolerant read for payloads
##      that arrive without one.
## ---------------------------------------------------------------------------

import std/json
import lingofuse
import ./testutil

proc fromBytes(b: openArray[byte]): DataHandle =
  result = newDataHandle("t")
  if b.len > 0:
    result.writeBuffer(unsafeAddr b[0], b.len)
  result.resetCursor

proc toBytes(h: DataHandle): seq[byte] =
  let n = int(h.size)
  result = newSeq[byte](n)
  if n > 0:
    copyMem(addr result[0], h.buffer, n)

proc main() =
  setQuiet(true)
  doAssert isLoaded()

  # --- compact, order-preserving serialization --------------------------
  block:
    let node = %*{"name": "中文", "n": 42, "f": 1.5, "flag": true, "nil": nil}
    let text = dumps(node)
    checkEq(text, """{"name":"中文","n":42,"f":1.5,"flag":true,"nil":null}""",
            "dumps() is compact, keeps key order, raw UTF-8, JSON null")

  # --- the validation helper -------------------------------------------
  block:
    checkEq(validateWireJson("""{"a":1}""").ok, true, "plain ASCII JSON is valid")
    checkEq(validateWireJson("""{"a":"中文"}""").ok, true,
            "raw UTF-8 JSON is valid")
    let bad = validateWireJson("""{"a":"\u4e2d"}""")
    checkEq(bad.ok, false, "\\uXXXX escape is rejected")
    check(bad.reason.len > 0, "rejection carries a reason")

  # --- handle round trip ------------------------------------------------
  block:
    let node = %*{"op": "add", "args": [1, 2, 3], "note": "中文 note"}
    let h = newDataHandle("json")
    h.writeJson(node)
    # wire bytes end with exactly one NUL
    let raw = toBytes(h)
    checkEq(raw[^1], 0'u8, "writeJson terminates the frame with one NUL")
    checkEq(int(h.size), dumps(node).len + 1, "writeJson size = text + NUL")
    h.resetCursor
    let back = h.readJson
    checkEq(back["op"].getStr, "add", "readJson returns the same 'op'")
    checkEq(back["args"][2].getInt, 3, "readJson preserves the array")
    checkEq(back["note"].getStr, "中文 note", "readJson preserves UTF-8 text")
    h.close()

  # --- raw JSON text without a NUL (HTTP-bridge shape) ------------------
  block:
    let raw = """{"bridge":true,"msg":"桥"}"""
    var payload = newSeq[byte](raw.len)
    for i in 0 ..< raw.len: payload[i] = byte(raw[i])
    let h = fromBytes(payload)
    let node = h.readJson
    checkEq(node["bridge"].getBool, true, "readJson accepts a NUL-less payload")
    checkEq(node["msg"].getStr, "桥", "readJson keeps UTF-8 from a NUL-less payload")
    h.close()

  # --- malformed JSON is a wire error, not a silent 0 ------------------
  block:
    var payload = [byte '{', byte '"', byte 'a', byte '"', byte ':', byte '}']
    let h = fromBytes(payload)
    var raised = false
    try:
      discard h.readJson
    except LfIoError:
      raised = true
    check(raised, "readJson raises LfIoError on malformed JSON")
    h.close()

  # --- tolerant variant never raises ------------------------------------
  block:
    var payload = [byte 'n', byte 'o', byte 't', byte 'j']
    let h = fromBytes(payload)
    let (ok, node) = h.tryReadJson
    checkEq(ok, false, "tryReadJson reports failure without raising")
    check(node == nil, "tryReadJson yields nil on failure")
    h.close()

  # --- byte frames -----------------------------------------------------
  block:
    let src = [byte 1, 2, 3, 255]
    let h = newDataHandle("bin")
    h.writeBytes(src)
    checkEq(int(h.size), 4, "writeBytes adds no terminator")
    h.resetCursor
    let back = h.readBytes
    checkEq(back.len, 4, "readBytes returns the same length")
    checkEq(back[3], 255'u8, "readBytes preserves high bytes")
    h.close()

  finishTestSuite("test_io")

main()
