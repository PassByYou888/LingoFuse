## ---------------------------------------------------------------------------
## tests/test_errors.nim -- exception hierarchy contract.
##
## The point of these assertions is the CATCH pattern an embedder relies on:
## `except LfError` must catch everything this layer raises, and the subtypes
## must remain distinguishable. A refactor that accidentally reparents a type
## breaks every caller's error handling, so it is worth pinning down.
## ---------------------------------------------------------------------------

import lingofuse
import ./testutil

proc main() =
  # --- subtype relationships -------------------------------------------
  check(LfLibraryError is LfError, "LfLibraryError derives from LfError")
  check(LfHandleError is LfError, "LfHandleError derives from LfError")
  check(LfRegistrationError is LfError, "LfRegistrationError derives from LfError")
  check(LfIoError is LfError, "LfIoError derives from LfError")
  check(LfCallError is LfError, "LfCallError derives from LfError")
  check(LfStateError is LfError, "LfStateError derives from LfError")
  check(LfError is CatchableError, "LfError is a CatchableError")

  # --- raising through the helper --------------------------------------
  block:
    var caught = ""
    try:
      lfRaise LfIoError, "short read"
    except LfError as e:
      caught = e.msg
    checkEq(caught, "short read", "lfRaise preserves the message")

  # --- base-class catch still distinguishes the subtype ----------------
  block:
    var kind = ""
    try:
      lfRaise LfCallError, "timeout"
    except LfCallError:
      kind = "call"
    except LfError:
      kind = "base"
    checkEq(kind, "call", "a specific clause wins over the base clause")

  # --- non-Lf exceptions do not get swallowed by an LfError clause -----
  block:
    var reached = false
    try:
      try:
        raise newException(ValueError, "not an Lf error")
      except LfError:
        reached = true
    except ValueError:
      discard
    checkEq(reached, false, "LfError does not catch unrelated exceptions")

  finishTestSuite("test_errors")

main()
