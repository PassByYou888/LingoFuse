## ---------------------------------------------------------------------------
## tests/test_sys.nim -- wire-format tests for the raw ABI layer.
##
## Verifies that the typed I/O helpers produce EXACTLY the bytes the other
## LingoFuse bindings produce. This is the test that catches an endianness
## mistake before it becomes an unexplainable cross-language mismatch.
##
## No network and no prepare are needed: data handles work standalone, which is
## why this suite runs in milliseconds.
## ---------------------------------------------------------------------------

import std/strutils
import lingofuse
import ./testutil

proc toBytes(h: DataHandle): seq[byte] =
  ## Snapshot of the whole buffer, independent of the cursor position.
  let n = int(h.size)
  result = newSeq[byte](n)
  if n > 0:
    copyMem(addr result[0], h.buffer, n)

proc fromBytes(b: openArray[byte]): DataHandle =
  ## Builds a handle whose payload is exactly `b`, for read-direction tests.
  result = newDataHandle("t")
  if b.len > 0:
    result.writeBuffer(unsafeAddr b[0], b.len)
  result.resetCursor

proc main() =
  setQuiet(true)
  doAssert isLoaded(), "LingoFuse64.dll must be loadable"

  # --- integers: little-endian, exact widths ------------------------------
  block:
    let h = newDataHandle("t")
    h.writeInt8(-128)
    checkBytes(toBytes(h), [0x80'u8], "int8(-128) -> 80")
    h.close()

    let h2 = newDataHandle("t")
    h2.writeUInt8(255)
    checkBytes(toBytes(h2), [0xFF'u8], "uint8(255) -> FF")
    h2.close()

    let h3 = newDataHandle("t")
    h3.writeUInt16(0x1234'u16)
    checkBytes(toBytes(h3), [0x34'u8, 0x12'u8], "uint16(0x1234) -> 34 12 (LE)")
    h3.close()

    let h4 = newDataHandle("t")
    h4.writeInt16(-2)
    checkBytes(toBytes(h4), [0xFE'u8, 0xFF'u8], "int16(-2) -> FE FF (LE)")
    h4.close()

    let h5 = newDataHandle("t")
    h5.writeUInt32(0x12345678'u32)
    checkBytes(toBytes(h5), [0x78'u8, 0x56'u8, 0x34'u8, 0x12'u8],
               "uint32(0x12345678) -> 78 56 34 12 (LE)")
    h5.close()

    let h6 = newDataHandle("t")
    h6.writeUInt64(0x0102030405060708'u64)
    checkBytes(toBytes(h6),
               [0x08'u8, 0x07'u8, 0x06'u8, 0x05'u8,
                0x04'u8, 0x03'u8, 0x02'u8, 0x01'u8],
               "uint64 -> 08 07 06 05 04 03 02 01 (LE)")
    h6.close()

  # --- floats: IEEE-754 -----------------------------------------------
  block:
    let h = newDataHandle("t")
    h.writeSingle(1.0'f32)
    checkBytes(toBytes(h), [0x00'u8, 0x00'u8, 0x80'u8, 0x3F'u8],
               "float32(1.0) -> 00 00 80 3F")
    h.close()

    let h2 = newDataHandle("t")
    h2.writeDouble(1.0'f64)
    checkBytes(toBytes(h2),
               [0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
                0x00'u8, 0x00'u8, 0xF0'u8, 0x3F'u8],
               "float64(1.0) -> 00..00 F0 3F")
    h2.close()

  # --- strings: UTF-8 + one NUL ------------------------------------------
  block:
    let h = newDataHandle("t")
    h.writeString("AB")
    checkBytes(toBytes(h), [0x41'u8, 0x42'u8, 0x00'u8], "string('AB') -> 41 42 00")
    h.close()

    let h2 = newDataHandle("t")
    h2.writeString("")
    checkBytes(toBytes(h2), [0x00'u8], "empty string -> single NUL byte")
    h2.close()

    # U+4E2D U+6587 = E4 B8 AD E6 96 87
    let h3 = newDataHandle("t")
    h3.writeString("中文")
    checkBytes(toBytes(h3),
               [0xE4'u8, 0xB8'u8, 0xAD'u8, 0xE6'u8, 0x96'u8, 0x87'u8, 0x00'u8],
               "string('中文') -> UTF-8 bytes + NUL")
    h3.close()

  # --- string bytes: embedded NUL survives -------------------------------
  block:
    let payload: array[3, byte] = [byte('A'), 0'u8, byte('B')]
    let h = newDataHandle("t")
    h.writeStringBytes(unsafeAddr payload[0], payload.len)
    checkBytes(toBytes(h), [0x41'u8, 0x00'u8, 0x42'u8, 0x00'u8],
               "writeStringBytes keeps an embedded NUL and appends one")
    h.close()

  # --- uid: fixed 32 bytes, no terminator --------------------------------
  block:
    var uid: TP2P_UID
    for i in 0 ..< 32: uid.bytes[i] = uint8(i)
    let h = newDataHandle("t")
    h.writeUid(uid)
    checkEq(int(h.size), 32, "writeUid writes exactly 32 bytes (no NUL)")
    h.resetCursor
    let back = h.readUid
    checkEq(back.toHex, uid.toHex, "readUid round-trips all 32 bytes")
    checkEq(back.toHex.len, 64, "toHex renders 64 uppercase hex chars")
    h.close()

  # --- read direction: round trip of a mixed sequence --------------------
  block:
    var buf: array[32, uint8]
    # build one payload with every type, then read it back in order
    let h = newDataHandle("t")
    h.writeUInt8(0x11)
    h.writeUInt16(0x2233)
    h.writeUInt32(0x44556677)
    h.writeUInt64(0x8899AABBCCDDEEFF'u64)
    h.writeSingle(-2.5'f32)
    h.writeString("混合")
    h.writeUInt8(0x99)
    discard buf
    h.resetCursor

    checkEq(h.readUInt8, 0x11'u8, "sequence: uint8")
    checkEq(h.readUInt16, 0x2233'u16, "sequence: uint16")
    checkEq(h.readUInt32, 0x44556677'u32, "sequence: uint32")
    checkEq(h.readUInt64, 0x8899AABBCCDDEEFF'u64, "sequence: uint64")
    checkEq(h.readSingle, -2.5'f32, "sequence: float32")
    checkEq(h.readString, "混合", "sequence: string")
    checkEq(h.readUInt8, 0x99'u8, "sequence: trailing uint8")
    checkEq(int(h.pos), int(h.size), "sequence: cursor consumed the payload")
    h.close()

  # --- fault-tolerant string read: no NUL before EOF ---------------------
  block:
    # Raw JSON with no terminator is what an HTTP bridge forwards.
    let raw = """{"a":1}"""
    var payload = newSeq[byte](raw.len)
    for i in 0 ..< raw.len: payload[i] = byte(raw[i])
    let h = fromBytes(payload)
    checkEq(h.readString, raw, "fault-tolerant read: no NUL -> whole buffer")
    checkEq(int(h.pos), raw.len + 1, "fault-tolerant read advances to size+1")
    h.close()

  # --- read of an empty handle ------------------------------------------
  block:
    let h = newDataHandle("t")
    checkEq(h.readString, "", "empty handle -> empty string")
    checkEq(int(h.size), 0, "empty handle size is 0")
    h.close()

  finishTestSuite("test_sys")

main()
