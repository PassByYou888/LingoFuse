## ---------------------------------------------------------------------------
## lingofuse/errors.nim -- exception hierarchy for the Nim binding.
##
## Rationale for a dedicated hierarchy instead of bare `IOError`/`ValueError`:
## a caller that embeds LingoFuse in a bigger application usually wants ONE
## catch clause for "something went wrong inside the RPC layer" while still
## being able to distinguish the failure modes that need different handling:
##
##   * LfLibraryError     -- the DLL is missing / the wrong bitness. Nothing
##                           the application can retry; fix the deployment.
##   * LfHandleError      -- a handle was nil or already freed. A programming
##                           error, not a runtime condition.
##   * LfRegistrationError-- RegisterCall/RegisterNotify returned 0, i.e. a
##                           duplicate name or a dead App handle.
##   * LfIoError          -- a read/write against a data handle failed, which
##                           normally means the peer sent an unexpected wire
##                           shape (a genuine interop bug worth surfacing).
##   * LfCallError        -- a remote call produced no usable result (timeout
##                           or unroutable target). The only one that is a
##                           normal, retryable production condition.
##   * LfStateError       -- an API was used before prepare or after shutdown.
##
## All types derive from `LfError`, itself a `CatchableError`, so a plain
## `except LfError:` catches everything this layer raises and nothing else.
## ---------------------------------------------------------------------------

type
  LfError* = object of CatchableError
    ## Base class for every error raised by the Nim binding.

  LfLibraryError* = object of LfError
    ## The LingoFuse dynamic library could not be loaded or resolved.

  LfHandleError* = object of LfError
    ## A data handle / app handle was nil, invalid, or already released.

  LfRegistrationError* = object of LfError
    ## An API registration or unregistration was rejected.

  LfIoError* = object of LfError
    ## A wire read/write failed (short buffer, wrong shape, closed handle).

  LfCallError* = object of LfError
    ## A synchronous or asynchronous call produced no usable result.

  LfStateError* = object of LfError
    ## The framework is not in a state where this operation is legal
    ## (not prepared yet, main thread already exited, ...).

proc lfRaise*(T: typedesc[LfError]; msg: string) {.noreturn.} =
  ## Small helper so call sites stay one-liners:
  ##   `lfRaise LfIoError, "read int32 failed"`
  ## Nim's `newException` needs the concrete typedesc at compile time, which
  ## this template-style proc provides for every subtype above.
  raise newException(T, msg)
