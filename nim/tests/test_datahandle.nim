## ---------------------------------------------------------------------------
## tests/test_datahandle.nim -- handle lifecycle and boundary behaviour.
##
## Focus: the failure modes that silently corrupt data instead of crashing --
## operating on a closed handle, wrong cursor handling, size changes, and very
## large payloads.
## ---------------------------------------------------------------------------

import lingofuse
import ./testutil

proc main() =
  setQuiet(true)
  doAssert isLoaded()

  # --- basic lifecycle ---------------------------------------------------
  block:
    let h = newDataHandle("life")
    check(not h.isNil, "newDataHandle returns a usable handle")
    checkEq(int(h.size), 0, "a fresh handle is empty")
    checkEq(int(h.pos), 0, "a fresh handle starts at position 0")
    h.writeString("hello")
    checkEq(int(h.size), 6, "size grows by len+1 for a string frame")
    checkEq(int(h.pos), 6, "position advances with every write")
    h.resetCursor
    checkEq(int(h.pos), 0, "resetCursor rewinds to 0")
    h.close()
    check(h.isNil, "close marks the handle as gone")
    h.close()   # idempotent
    check(true, "close is idempotent")

  # --- use after close must raise, not crash ----------------------------
  block:
    let h = newDataHandle("life2")
    h.close()
    var raised = false
    try:
      discard h.size
    except LfHandleError:
      raised = true
    check(raised, "reading size after close raises LfHandleError")

    raised = false
    try:
      h.writeInt32(1)
    except LfHandleError:
      raised = true
    check(raised, "writing after close raises LfHandleError")

  # --- position / size manipulation -------------------------------------
  block:
    let h = newDataHandle("pos")
    h.writeInt32(1)
    h.writeInt32(2)
    h.writeInt32(3)
    checkEq(int(h.size), 12, "three int32 writes -> 12 bytes")

    h.pos = 4
    checkEq(h.readInt32, 2'i32, "seeking to 4 reads the second int32")
    checkEq(int(h.pos), 8, "read advanced the cursor to 8")

    h.size = 8
    checkEq(int(h.size), 8, "shrinking the size is reflected immediately")

  # --- permanent handle --------------------------------------------------
  block:
    let h = newPermanentDataHandle("perm")
    h.writeString("permanent payload")
    checkEq(h.readString, "", "permanent handle cursor is at the end")
    h.resetCursor
    checkEq(h.readString, "permanent payload", "permanent handle round-trips")
    h.close()
    check(h.isNil, "permanent handle closes synchronously")

  # --- large payload (1 MiB) --------------------------------------------
  block:
    const N = 1024 * 1024
    var src = newSeq[byte](N)
    for i in 0 ..< N: src[i] = uint8(i and 0xFF)
    let h = newDataHandle("big")
    h.writeBuffer(addr src[0], N)
    checkEq(int(h.size), N, "1 MiB write reports the right size")
    h.resetCursor
    var dst = newSeq[byte](N)
    let got = h.readBuffer(addr dst[0], N)
    checkEq(got, N, "1 MiB read returns the full byte count")
    var same = true
    for i in 0 ..< N:
      if src[i] != dst[i]:
        same = false
        break
    check(same, "1 MiB payload round-trips byte for byte")
    h.close()

  # --- readBuffer returns a short count at the end ----------------------
  block:
    let h = newDataHandle("short")
    h.writeString("abc")
    h.resetCursor
    var buf: array[16, byte]
    let n = h.readBuffer(addr buf[0], 16)
    checkEq(n, 4, "readBuffer stops at the end of the payload")
    checkEq(h.readBuffer(addr buf[0], 16), 0, "a second read returns 0")

  # --- callerUid / callerName on a self-created handle ------------------
  block:
    # Documented: a handle we created ourselves has no sender, so the side
    # data is the null UID and an empty name. It must not crash.
    let h = newDataHandle("side")
    h.writeInt32(7)
    check(h.callerUid.isZero, "no sender -> null UID")
    checkEq(h.callerName, "", "no sender -> empty peer name")
    h.close()

  finishTestSuite("test_datahandle")

main()
