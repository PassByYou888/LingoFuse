## ---------------------------------------------------------------------------
## lingofuse.nim -- public entry point of the Nim binding.
##
## Import this single module and you get the whole surface:
##
##     import lingofuse
##
##     let app = newAppHandle("Calculator", "adds integers")
##     app.registerCall("add", "int32 + int32", proc (input, output: DataHandle) =
##       output.writeInt32(input.readInt32 + input.readInt32))
##
##     resetPrepare()
##     discard prepareClient("ipc:calc", app)
##     doAssert prepareDone()
##
## Everything below is a straight re-export; the actual implementation lives in
## the sibling units, each of which documents its own contract and pitfalls.
##
## Unit map (in dependency order):
##   sys            raw C ABI: the 59 exported functions + typed I/O primitives
##   errors         exception hierarchy (LfError and friends)
##   datahandle     RAII-ish wrapper around TDataHnd, typed read/write
##   io             JSON / string / byte conventions shared with other languages
##   apphandle      TAppHnd, API registration, callback trampolines, local call
##   options        typed wrappers for every runtime option
##   framework      prepare / call / notify / status / shutdown
##   async          callback-style asynchronous calls
##   networkevents  process-global connect / disconnect events
## ---------------------------------------------------------------------------

import ./lingofuse/sys
import ./lingofuse/errors
import ./lingofuse/datahandle
import ./lingofuse/io
import ./lingofuse/apphandle
import ./lingofuse/options
import ./lingofuse/framework
import ./lingofuse/async
import ./lingofuse/networkevents

export sys
export errors
export datahandle
export io
export apphandle
export options
export framework
export async
export networkevents
