## ---------------------------------------------------------------------------
## tests/testutil.nim -- the whole assertion framework used by this suite.
##
## Deliberately tiny (about 40 lines) instead of `std/unittest`:
##
##   * `std/unittest` records failures but exits 0 unless configured, which
##     makes a CI script green on a broken build. These tests must fail loudly.
##   * the output format here ("[PASS] name", summary line, "FAILED: n") is the
##     same shape the Fortran/R/Julia suites use, so a human comparing two
##     languages sees the same thing.
##
## Every test program ends with `finishTestSuite("name")`, which prints the
## totals and exits non-zero when anything failed.
## ---------------------------------------------------------------------------

import std/strutils

var gTotal* = 0
var gPassed* = 0
var gFailed* = 0

proc check*(cond: bool; label: string) =
  ## Records one assertion.
  inc gTotal
  if cond:
    inc gPassed
    echo "[PASS] ", label
  else:
    inc gFailed
    echo "[FAIL] ", label

proc checkEq*[T](actual, expected: T; label: string) =
  ## Assertion with actual/expected shown on mismatch, which is what makes a
  ## CI log usable without a debugger.
  inc gTotal
  if actual == expected:
    inc gPassed
    echo "[PASS] ", label
  else:
    inc gFailed
    echo "[FAIL] ", label, "  expected=", expected, "  actual=", actual

proc checkBytes*(actual: openArray[byte]; expected: openArray[byte]; label: string) =
  inc gTotal
  var same = actual.len == expected.len
  if same:
    for i in 0 ..< actual.len:
      if actual[i] != expected[i]:
        same = false
        break
  if same:
    inc gPassed
    echo "[PASS] ", label
  else:
    inc gFailed
    var a, e: string
    for b in actual: a.add toHex(b, 2) & " "
    for b in expected: e.add toHex(b, 2) & " "
    echo "[FAIL] ", label
    echo "       expected: ", e
    echo "       actual  : ", a

proc finishTestSuite*(suiteName: string) =
  ## Prints the summary and terminates with the right exit code.
  echo ""
  echo "==== ", suiteName, ": ", gPassed, "/", gTotal, " passed, ",
       gFailed, " failed ===="
  if gFailed > 0:
    echo "FAILED: ", gFailed
    quit(1)
  echo "OK"
  quit(0)
