import Std.Data.HashMap

/-!
# LingoFuse Lean 4 binding

Wraps the flat C bridge (`lf_bridge.c`, built as `lf_bridge.dll`) through the
C shim `lf_shim.c` compiled with the Lean toolchain's clang.

All FFI entry points are `opaque ... : IO ...` externs so Lean sequences them
strictly. Scalar types follow Lean's C ABI: `Int32` is passed/received unboxed,
`USize` carries native pointers, floats are carried as raw IEEE bit patterns
(`writeF32Bits` / `readF32Bits`) to avoid any boxing ambiguity.

Callbacks from LingoFuse C4 worker threads are queued by the bridge; the Lean
main thread drains them with `pumpOnce` / `pumpFor` (cooperative polling model,
same as the V / Odin / R / Julia bindings).
-/
namespace LingoFuse

abbrev Handle := USize
abbrev DataHandle := Handle

/-- Event kinds delivered by `lfx_poll`. -/
def evCall : Int32 := 1
def evNotify : Int32 := 2
def evAsync : Int32 := 3
def evConnect : Int32 := 4
def evDisconnect : Int32 := 5

-- ---- extern declarations ---------------------------------------------------

@[extern "lf_load"] opaque cLoad (path : String) : IO Int32
@[extern "lf_loaded"] opaque cLoaded (_ : Unit) : IO Int32
@[extern "lf_last_error"] opaque cLastError (_ : Unit) : IO String
@[extern "lf_version"] opaque cVersion (_ : Unit) : IO String
@[extern "lf_unload"] opaque cUnload (_ : Unit) : IO Int32
@[extern "lf_now_ms"] opaque cNowMs (_ : Unit) : IO Int64
@[extern "lf_sleep_ms"] opaque cSleepMs (ms : Int32) : IO Int32

@[extern "lf_poll"] opaque cPoll (timeoutMs : Int32) : IO Int32
@[extern "lf_ev_kind"] opaque cEvKind (_ : Unit) : IO Int32
@[extern "lf_ev_handler"] opaque cEvHandler (_ : Unit) : IO Int32
@[extern "lf_ev_event_id"] opaque cEvEventId (_ : Unit) : IO Int32
@[extern "lf_ev_status"] opaque cEvStatus (_ : Unit) : IO Int32
@[extern "lf_ev_input"] opaque cEvInput (_ : Unit) : IO USize
@[extern "lf_ev_output"] opaque cEvOutput (_ : Unit) : IO USize
@[extern "lf_ev_addr"] opaque cEvAddr (_ : Unit) : IO String
@[extern "lf_event_reply"] opaque cEventReply (id : Int32) : IO Int32
@[extern "lf_event_release"] opaque cEventRelease (id : Int32) : IO Int32

@[extern "lf_data_create"] opaque cDataCreate (method : String) : IO USize
@[extern "lf_data_create_permanent"] opaque cDataCreatePermanent (method : String) : IO USize
@[extern "lf_data_free"] opaque cDataFree (h : USize) : IO Int32
@[extern "lf_data_pos"] opaque cDataPos (h : USize) : IO Int64
@[extern "lf_data_setpos"] opaque cDataSetPos (h : USize) (p : Int64) : IO Int32
@[extern "lf_data_size"] opaque cDataSize (h : USize) : IO Int64
@[extern "lf_data_setsize"] opaque cDataSetSize (h : USize) (s : Int64) : IO Int32

@[extern "lf_write_i8"] opaque cWriteI8 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_u8"] opaque cWriteU8 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_i16"] opaque cWriteI16 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_u16"] opaque cWriteU16 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_i32"] opaque cWriteI32 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_u32"] opaque cWriteU32 (h : USize) (v : Int32) : IO Int32
@[extern "lf_write_i64"] opaque cWriteI64 (h : USize) (v : Int64) : IO Int32
@[extern "lf_write_u64"] opaque cWriteU64 (h : USize) (v : UInt64) : IO Int32
@[extern "lf_write_f32_bits"] opaque cWriteF32Bits (h : USize) (bits : Int32) : IO Int32
@[extern "lf_write_f64_bits"] opaque cWriteF64Bits (h : USize) (bits : UInt64) : IO Int32
@[extern "lf_write_string"] opaque cWriteString (h : USize) (s : String) : IO Int32

@[extern "lf_read_i8"] opaque cReadI8 (h : USize) : IO Int32
@[extern "lf_read_u8"] opaque cReadU8 (h : USize) : IO Int32
@[extern "lf_read_i16"] opaque cReadI16 (h : USize) : IO Int32
@[extern "lf_read_u16"] opaque cReadU16 (h : USize) : IO Int32
@[extern "lf_read_i32"] opaque cReadI32 (h : USize) : IO Int32
@[extern "lf_read_u32"] opaque cReadU32 (h : USize) : IO Int32
@[extern "lf_read_i64"] opaque cReadI64 (h : USize) : IO Int64
@[extern "lf_read_u64"] opaque cReadU64 (h : USize) : IO UInt64
@[extern "lf_read_f32_bits"] opaque cReadF32Bits (h : USize) : IO Int32
@[extern "lf_read_f64_bits"] opaque cReadF64Bits (h : USize) : IO UInt64
@[extern "lf_read_string"] opaque cReadString (h : USize) : IO String
@[extern "lf_last_read_ok"] opaque cLastReadOk (_ : Unit) : IO Int32

@[extern "lf_app_create"] opaque cAppCreate (name : String) (desc : String) : IO USize
@[extern "lf_app_free"] opaque cAppFree (app : USize) : IO Int32
@[extern "lf_app_name"] opaque cAppName (app : USize) : IO String
@[extern "lf_register_call"] opaque cRegisterCall (app : USize) (id : Int32) (method : String) (desc : String) : IO Int32
@[extern "lf_register_notify"] opaque cRegisterNotify (app : USize) (id : Int32) (method : String) (desc : String) : IO Int32
@[extern "lf_unregister"] opaque cUnregister (app : USize) (method : String) : IO Int32
@[extern "lf_register_p2p_call"] opaque cRegisterP2PCall (id : Int32) (method : String) (desc : String) : IO Int32
@[extern "lf_register_p2p_notify"] opaque cRegisterP2PNotify (id : Int32) (method : String) (desc : String) : IO Int32
@[extern "lf_unregister_p2p"] opaque cUnregisterP2P (method : String) : IO Int32

@[extern "lf_reset_prepare"] opaque cResetPrepare (_ : Unit) : IO Int32
@[extern "lf_prepare_service"] opaque cPrepareService (listening : String) (physics : String) : IO Int32
@[extern "lf_prepare_client"] opaque cPrepareClient (physics : String) (app : USize) : IO Int32
@[extern "lf_prepare_done"] opaque cPrepareDone (_ : Unit) : IO Int32
@[extern "lf_main_thread_active"] opaque cMainThreadActive (_ : Unit) : IO Int32
@[extern "lf_exit_main_thread"] opaque cExitMainThread (_ : Unit) : IO Int32
@[extern "lf_shutdown"] opaque cShutdown (_ : Unit) : IO Int32

@[extern "lf_call"] opaque cCall (app : String) (param : USize) (timeoutMs : UInt64) : IO USize
@[extern "lf_async_call"] opaque cAsyncCall (app : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_async_sequenced_call"] opaque cAsyncSequencedCall (app : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_notify"] opaque cNotify (app : String) (param : USize) : IO Int32
@[extern "lf_sequenced_notify"] opaque cSequencedNotify (app : String) (param : USize) : IO Int32

@[extern "lf_data_p2p_uid"] opaque cDataP2PUid (h : USize) : IO String
@[extern "lf_data_p2p_name"] opaque cDataP2PName (h : USize) : IO String
@[extern "lf_uid_call"] opaque cUidCall (uid : String) (param : USize) (timeoutMs : UInt64) : IO USize
@[extern "lf_uid_async_call"] opaque cUidAsyncCall (uid : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_uid_async_sequenced_call"] opaque cUidAsyncSequencedCall (uid : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_uid_notify"] opaque cUidNotify (uid : String) (param : USize) : IO Int32
@[extern "lf_uid_sequenced_notify"] opaque cUidSequencedNotify (uid : String) (param : USize) : IO Int32
@[extern "lf_p2pname_call"] opaque cP2PNameCall (name : String) (param : USize) (timeoutMs : UInt64) : IO USize
@[extern "lf_p2pname_async_call"] opaque cP2PNameAsyncCall (name : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_p2pname_async_sequenced_call"] opaque cP2PNameAsyncSequencedCall (name : String) (param : USize) (tag : Int32) : IO Int32
@[extern "lf_p2pname_notify"] opaque cP2PNameNotify (name : String) (param : USize) : IO Int32
@[extern "lf_p2pname_sequenced_notify"] opaque cP2PNameSequencedNotify (name : String) (param : USize) : IO Int32

@[extern "lf_check_app"] opaque cCheckApp (app : String) : IO Int32
@[extern "lf_check_api"] opaque cCheckApi (app : String) (api : String) : IO Int32
@[extern "lf_set_option"] opaque cSetOption (k : String) (v : String) : IO Int32
@[extern "lf_get_option"] opaque cGetOption (k : String) : IO String
@[extern "lf_post_status"] opaque cPostStatus (s : String) : IO Int32
@[extern "lf_status_count"] opaque cStatusCount (_ : Unit) : IO Int32

-- ---- runtime ---------------------------------------------------------------

def loadRuntime (path : String := "") : IO Bool := do
  pure ((← cLoad path) == 1)

def isLoaded : IO Bool := do pure ((← cLoaded ()) == 1)
def lastError : IO String := cLastError ()
def bridgeVersion : IO String := cVersion ()
def unloadRuntime : IO Unit := do let _ ← cUnload (); pure ()
def nowMs : IO Int64 := cNowMs ()
def sleepMs (ms : Int32) : IO Unit := do let _ ← cSleepMs ms; pure ()

-- ---- data handles ----------------------------------------------------------

def newData (method : String) : IO DataHandle := cDataCreate method
def newDataPermanent (method : String) : IO DataHandle := cDataCreatePermanent method
def destroy (h : DataHandle) : IO Unit := do let _ ← cDataFree h; pure ()
def pos (h : DataHandle) : IO Int64 := cDataPos h
def setPos (h : DataHandle) (p : Int64) : IO Unit := do let _ ← cDataSetPos h p; pure ()
def size (h : DataHandle) : IO Int64 := cDataSize h
def setSize (h : DataHandle) (s : Int64) : IO Unit := do let _ ← cDataSetSize h s; pure ()

def writeI8 (h : DataHandle) (v : Int8) : IO Bool := do pure ((← cWriteI8 h (Int32.ofInt v.toInt)) == 1)
def writeU8 (h : DataHandle) (v : UInt8) : IO Bool := do pure ((← cWriteU8 h (Int32.ofNat v.toNat)) == 1)
def writeI16 (h : DataHandle) (v : Int16) : IO Bool := do pure ((← cWriteI16 h (Int32.ofInt v.toInt)) == 1)
def writeU16 (h : DataHandle) (v : UInt16) : IO Bool := do pure ((← cWriteU16 h (Int32.ofNat v.toNat)) == 1)
def writeI32 (h : DataHandle) (v : Int32) : IO Bool := do pure ((← cWriteI32 h v) == 1)
def writeU32 (h : DataHandle) (v : UInt32) : IO Bool := do pure ((← cWriteU32 h (Int32.ofNat v.toNat)) == 1)
def writeI64 (h : DataHandle) (v : Int64) : IO Bool := do pure ((← cWriteI64 h v) == 1)
def writeU64 (h : DataHandle) (v : UInt64) : IO Bool := do pure ((← cWriteU64 h v) == 1)
def writeF32Bits (h : DataHandle) (bits : Int32) : IO Bool := do pure ((← cWriteF32Bits h bits) == 1)
def writeF64Bits (h : DataHandle) (bits : UInt64) : IO Bool := do pure ((← cWriteF64Bits h bits) == 1)
def writeString (h : DataHandle) (s : String) : IO Bool := do pure ((← cWriteString h s) == 1)

def readI8 (h : DataHandle) : IO (Option Int8) := do
  let v ← cReadI8 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v.toInt8 else none)
def readU8 (h : DataHandle) : IO (Option UInt8) := do
  let v ← cReadU8 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some (UInt8.ofNat (Int.toNat v.toInt)) else none)
def readI16 (h : DataHandle) : IO (Option Int16) := do
  let v ← cReadI16 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v.toInt16 else none)
def readU16 (h : DataHandle) : IO (Option UInt16) := do
  let v ← cReadU16 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some (UInt16.ofNat (Int.toNat v.toInt)) else none)
def readI32 (h : DataHandle) : IO (Option Int32) := do
  let v ← cReadI32 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v else none)
def readU32 (h : DataHandle) : IO (Option UInt32) := do
  let v ← cReadU32 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some (UInt32.ofNat (Int.toNat (Int.emod v.toInt 4294967296))) else none)
def readI64 (h : DataHandle) : IO (Option Int64) := do
  let v ← cReadI64 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v else none)
def readU64 (h : DataHandle) : IO (Option UInt64) := do
  let v ← cReadU64 h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v else none)
def readF32Bits (h : DataHandle) : IO (Option Int32) := do
  let v ← cReadF32Bits h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v else none)
def readF64Bits (h : DataHandle) : IO (Option UInt64) := do
  let v ← cReadF64Bits h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some v else none)
def readString (h : DataHandle) : IO (Option String) := do
  let s ← cReadString h; let ok ← cLastReadOk ()
  pure (if ok == 1 then some s else none)

-- ---- app handles and handlers ----------------------------------------------

abbrev CallHandler := DataHandle → DataHandle → IO Unit
abbrev NotifyHandler := DataHandle → IO Unit
abbrev AsyncHandler := Nat → Option DataHandle → Bool → IO Unit

structure Framework where
  calls : IO.Ref (Std.HashMap Nat CallHandler)
  notifies : IO.Ref (Std.HashMap Nat NotifyHandler)
  asyncs : IO.Ref (Std.HashMap Nat AsyncHandler)
  callNames : IO.Ref (Std.HashMap String Nat)
  notifyNames : IO.Ref (Std.HashMap String Nat)
  nextId : IO.Ref Nat

def newFramework : IO Framework := do
  pure {
    calls := ← IO.mkRef (Std.HashMap.emptyWithCapacity 8)
    notifies := ← IO.mkRef (Std.HashMap.emptyWithCapacity 8)
    asyncs := ← IO.mkRef (Std.HashMap.emptyWithCapacity 8)
    callNames := ← IO.mkRef (Std.HashMap.emptyWithCapacity 8)
    notifyNames := ← IO.mkRef (Std.HashMap.emptyWithCapacity 8)
    nextId := ← IO.mkRef 1
  }

def newApp (f : Framework) (name : String) (desc : String) : IO Handle := do
  let _ := f
  cAppCreate name desc

def closeApp (app : Handle) : IO Unit := do let _ ← cAppFree app; pure ()
def appName (app : Handle) : IO String := cAppName app

private def allocId (f : Framework) : IO Nat := do
  let id ← f.nextId.get
  f.nextId.set (id + 1)
  pure id

def registerCall (f : Framework) (app : Handle) (method : String) (desc : String) (h : CallHandler) : IO Bool := do
  let id ← allocId f
  let rc ← cRegisterCall app id.toInt32 method desc
  if rc == 1 then
    f.calls.modify (fun m => m.insert id h)
    f.callNames.modify (fun m => m.insert (method.toLower) id)
    pure true
  else pure false

def registerNotify (f : Framework) (app : Handle) (method : String) (desc : String) (h : NotifyHandler) : IO Bool := do
  let id ← allocId f
  let rc ← cRegisterNotify app id.toInt32 method desc
  if rc == 1 then
    f.notifies.modify (fun m => m.insert id h)
    f.notifyNames.modify (fun m => m.insert (method.toLower) id)
    pure true
  else pure false

def registerP2PCall (f : Framework) (method : String) (desc : String) (h : CallHandler) : IO Bool := do
  let id ← allocId f
  let rc ← cRegisterP2PCall id.toInt32 method desc
  if rc == 1 then f.calls.modify (fun m => m.insert id h); pure true else pure false

def unregister (app : Handle) (method : String) : IO Bool := do pure ((← cUnregister app method) == 1)
def unregisterP2P (method : String) : IO Bool := do pure ((← cUnregisterP2P method) == 1)

-- ---- local dispatch --------------------------------------------------------

def localCall (f : Framework) (app : Handle) (param : DataHandle) (api : String) : IO DataHandle := do
  let _ := app
  let out ← cDataCreate api
  let names ← f.callNames.get
  match names.get? api.toLower with
  | some id =>
      let m ← f.calls.get
      match m.get? id with
      | some h =>
          h param out
          let _ ← cDataSetPos out 0
          pure out
      | none => pure out
  | none => pure out

def localNotify (f : Framework) (param : DataHandle) (api : String) : IO Unit := do
  let names ← f.notifyNames.get
  match names.get? api.toLower with
  | some id =>
      let m ← f.notifies.get
      match m.get? id with
      | some h => h param
      | none => pure ()
  | none => pure ()
-- ---- event pump ------------------------------------------------------------

def pumpOnce (f : Framework) (timeoutMs : Int32) : IO Bool := do
  let r ← cPoll timeoutMs
  if r == 0 then return false
  let kind ← cEvKind ()
  let hid ← cEvHandler ()
  let eid ← cEvEventId ()
  let input ← cEvInput ()
  let output ← cEvOutput ()
  if kind == evCall then
    let m ← f.calls.get
    match m.get? (Int.toNat hid.toInt) with
    | some h => h input output
    | none => pure ()
    let _ ← cEventReply eid
    return true
  else if kind == evNotify then
    let m ← f.notifies.get
    match m.get? (Int.toNat hid.toInt) with
    | some h => h input
    | none => pure ()
    let _ ← cEventRelease eid
    return true
  else if kind == evAsync then
    let status ← cEvStatus ()
    let m ← f.asyncs.get
    match m.get? (Int.toNat hid.toInt) with
    | some h =>
        h (Int.toNat hid.toInt) (if status != 0 then some input else none) (status != 0)
    | none => pure ()
    let _ ← cEventRelease eid
    return true
  else
    let _ ← cEventRelease eid
    return true

partial def pumpFor (f : Framework) (seconds : Nat) : IO Unit := do
  let endMs ← nowMs
  let deadline := endMs + (seconds.toInt64 * 1000)
  let mut done := false
  while !done do
    let _ ← pumpOnce f 50
    let t ← nowMs
    if t >= deadline then done := true

-- ---- remote invocation -----------------------------------------------------

def call (app : String) (param : DataHandle) (timeoutMs : UInt64) : IO DataHandle := cCall app param timeoutMs
def notify (app : String) (param : DataHandle) : IO Unit := do let _ ← cNotify app param; pure ()
def sequencedNotify (app : String) (param : DataHandle) : IO Unit := do let _ ← cSequencedNotify app param; pure ()

def asyncCall (f : Framework) (app : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cAsyncCall app param tag.toInt32) == 1)

def asyncSequencedCall (f : Framework) (app : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cAsyncSequencedCall app param tag.toInt32) == 1)

def uidCall (uid : String) (param : DataHandle) (timeoutMs : UInt64) : IO DataHandle := cUidCall uid param timeoutMs
def p2pnameCall (name : String) (param : DataHandle) (timeoutMs : UInt64) : IO DataHandle := cP2PNameCall name param timeoutMs

def uidNotify (uid : String) (param : DataHandle) : IO Unit := do let _ ← cUidNotify uid param; pure ()
def uidSequencedNotify (uid : String) (param : DataHandle) : IO Unit := do let _ ← cUidSequencedNotify uid param; pure ()
def p2pnameNotify (name : String) (param : DataHandle) : IO Unit := do let _ ← cP2PNameNotify name param; pure ()
def p2pnameSequencedNotify (name : String) (param : DataHandle) : IO Unit := do let _ ← cP2PNameSequencedNotify name param; pure ()

def uidAsyncCall (f : Framework) (uid : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cUidAsyncCall uid param tag.toInt32) == 1)

def uidAsyncSequencedCall (f : Framework) (uid : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cUidAsyncSequencedCall uid param tag.toInt32) == 1)

def p2pnameAsyncCall (f : Framework) (name : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cP2PNameAsyncCall name param tag.toInt32) == 1)

def p2pnameAsyncSequencedCall (f : Framework) (name : String) (param : DataHandle) (tag : Nat) (h : AsyncHandler) : IO Bool := do
  f.asyncs.modify (fun m => m.insert tag h)
  pure ((← cP2PNameAsyncSequencedCall name param tag.toInt32) == 1)

def p2pUid (h : DataHandle) : IO String := cDataP2PUid h
def p2pName (h : DataHandle) : IO String := cDataP2PName h

def registerP2PNotify (f : Framework) (method : String) (desc : String) (h : NotifyHandler) : IO Bool := do
  let id ← allocId f
  let rc ← cRegisterP2PNotify id.toInt32 method desc
  if rc == 1 then f.notifies.modify (fun m => m.insert id h); pure true else pure false

-- ---- framework preparation -------------------------------------------------

def resetPrepare : IO Unit := do let _ ← cResetPrepare (); pure ()
def prepareService (listening physics : String) : IO Int32 := cPrepareService listening physics
def prepareClient (endpoint : String) (app : Handle) : IO Int32 := cPrepareClient endpoint app
def prepareClientNoApp (endpoint : String) : IO Int32 := cPrepareClient endpoint 0
def prepareDone : IO Bool := do pure ((← cPrepareDone ()) == 1)
def mainThreadActive : IO Bool := do pure ((← cMainThreadActive ()) == 1)
def exitMainThread : IO Unit := do let _ ← cExitMainThread (); pure ()
def shutdown : IO Unit := do let _ ← cShutdown (); pure ()

-- ---- queries / options -----------------------------------------------------

def checkApp (app : String) : IO Bool := do pure ((← cCheckApp app) == 1)
def checkApi (app api : String) : IO Bool := do pure ((← cCheckApi app api) == 1)

partial def waitForApi (app api : String) (timeoutMs : Int64) : IO Bool := do
  let deadline := (← nowMs) + timeoutMs
  let mut res := false
  let mut done := false
  while !done do
    if (← checkApi app api) then
      res := true; done := true
    else
      let t ← nowMs
      if t >= deadline then done := true
      else let _ ← cSleepMs 50; pure ()
  pure res

def setOption (k v : String) : IO Unit := do let _ ← cSetOption k v; pure ()
def getOption (k : String) : IO String := cGetOption k
def setBoolOption (k : String) (v : Bool) : IO Unit := setOption k (if v then "1" else "0")
def getBoolOption (k : String) : IO Bool := do
  let v ← getOption k
  pure (v.length > 0 && v != "0" && v.toLower != "false")
def setQuiet (v : Bool) : IO Unit := setBoolOption "Quiet" v
def setOverlapConnection (v : Bool) : IO Unit := setBoolOption "Overlap_Connection" v
def setWaitConnectionReadyOk (v : Bool) : IO Unit := setBoolOption "Wait_Connection_ReadyOk" v
def setWaitConnectionTimeout (ms : Nat) : IO Unit := setOption "Wait_Connection_Timeout" (toString ms)
def setP2PName (v : String) : IO Unit := setOption "LF_P2P_name" v
def postStatus (s : String) : IO Unit := do let _ ← cPostStatus s; pure ()

end LingoFuse