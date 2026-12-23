// LingoFuse binding for MoonBit (native target, Windows x64 runtime).
//
// Architecture:
//   MoonBit code -> lf_mbt_stub.c (FFI friendly C adapter)
//                -> lf_bridge.c   (flat C ABI, polling event queue)
//                -> LingoFuse64.dll
//
// All handles are 64-bit opaque pointers wrapped in DataHandle / AppHandle.
// Callbacks from LingoFuse worker threads are queued in the bridge and
// delivered on the MoonBit main thread by poll_event() / Framework::pump_once().

/// Event kinds returned by poll_event().
pub const EV_CALL : Int32 = 1
pub const EV_NOTIFY : Int32 = 2
pub const EV_ASYNC : Int32 = 3
pub const EV_CONNECT : Int32 = 4
pub const EV_DISCONNECT : Int32 = 5

// -----------------------------------------------------------------------------
// Runtime lifecycle and helpers
// -----------------------------------------------------------------------------

pub fn bridge_version() -> String { lf_mbt_bridge_version() }
pub fn load_runtime(path_or_dir : String) -> Bool { lf_mbt_load(path_or_dir) == 1 }
pub fn is_loaded() -> Bool { lf_mbt_loaded() == 1 }
pub fn last_error() -> String { lf_mbt_last_error() }
pub fn runtime_version() -> String { lf_mbt_version() }
pub fn unload_runtime() -> Unit { lf_mbt_unload() }
pub fn now_ms() -> Int64 { lf_mbt_now_ms() }
pub fn sleep_ms(ms : Int32) -> Unit { lf_mbt_sleep_ms(ms) }

pub fn set_option(name : String, value : String) -> Unit {
  lf_mbt_set_option(name, value)
}

pub fn get_option(name : String) -> String { lf_mbt_get_option(name) }

pub fn set_bool_option(name : String, value : Bool) -> Unit {
  lf_mbt_set_option(name, if value { "1" } else { "0" })
}

pub fn get_bool_option(name : String) -> Bool {
  let v = lf_mbt_get_option(name)
  v == "1" || v.to_lower() == "true"
}

pub fn set_password(v : String) -> Unit { set_option("password", v) }
pub fn set_quiet(v : Bool) -> Unit { set_bool_option("Quiet", v) }
pub fn set_overlap_connection(v : Bool) -> Unit {
  set_bool_option("Overlap_Connection", v)
}
pub fn set_wait_connection_ready_ok(v : Bool) -> Unit {
  set_bool_option("Wait_Connection_ReadyOk", v)
}
pub fn set_wait_connection_timeout(ms : Int64) -> Unit {
  set_option("Wait_Connection_Timeout", ms.to_string())
}
pub fn set_p2p_name(v : String) -> Unit { set_option("LF_P2P_name", v) }

pub fn apply_standard_client_profile(wait_ready : Bool, timeout_ms : Int64) -> Unit {
  set_quiet(true)
  set_overlap_connection(true)
  set_wait_connection_ready_ok(wait_ready)
  set_wait_connection_timeout(timeout_ms)
}

// -----------------------------------------------------------------------------
// DataHandle
// -----------------------------------------------------------------------------

pub struct DataHandle {
  raw : Int64
  api : String
}

pub fn new_data_handle(api : String) -> DataHandle {
  { raw: lf_mbt_data_create(api), api: api }
}

pub fn new_data_handle_permanent(api : String) -> DataHandle {
  { raw: lf_mbt_data_create_permanent(api), api: api }
}

pub fn wrap_borrowed(raw : Int64, api : String) -> DataHandle {
  { raw: raw, api: api }
}

pub fn DataHandle::raw(self : DataHandle) -> Int64 { self.raw }
pub fn DataHandle::api_name(self : DataHandle) -> String { self.api }
pub fn DataHandle::is_nil(self : DataHandle) -> Bool { self.raw == 0 }
pub fn DataHandle::size(self : DataHandle) -> Int64 { lf_mbt_data_size(self.raw) }
pub fn DataHandle::pos(self : DataHandle) -> Int64 { lf_mbt_data_pos(self.raw) }
pub fn DataHandle::set_pos(self : DataHandle, pos : Int64) -> Unit {
  lf_mbt_data_setpos(self.raw, pos)
}
pub fn DataHandle::set_size(self : DataHandle, n : Int64) -> Unit {
  lf_mbt_data_setsize(self.raw, n)
}
pub fn DataHandle::rewind(self : DataHandle) -> Unit { self.set_pos(0) }
pub fn DataHandle::buffer(self : DataHandle) -> Int64 {
  lf_mbt_data_buffer(self.raw)
}
pub fn DataHandle::close(self : DataHandle) -> Unit {
  if self.raw != 0 {
    lf_mbt_data_free(self.raw)
  }
}

pub fn DataHandle::write_bytes(self : DataHandle, data : Bytes) -> Int64 {
  lf_mbt_data_write(self.raw, data)
}

pub fn DataHandle::read_bytes(self : DataHandle, n : Int32) -> Bytes {
  lf_mbt_data_read(self.raw, n)
}

pub fn DataHandle::write_i8(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_i8(self.raw, v) == 1
}
pub fn DataHandle::write_u8(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_u8(self.raw, v) == 1
}
pub fn DataHandle::write_i16(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_i16(self.raw, v) == 1
}
pub fn DataHandle::write_u16(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_u16(self.raw, v) == 1
}
pub fn DataHandle::write_i32(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_i32(self.raw, v) == 1
}
pub fn DataHandle::write_u32(self : DataHandle, v : Int32) -> Bool {
  lf_mbt_write_u32(self.raw, v) == 1
}
pub fn DataHandle::write_i64(self : DataHandle, v : Int64) -> Bool {
  lf_mbt_write_i64(self.raw, v) == 1
}
pub fn DataHandle::write_u64(self : DataHandle, v : Int64) -> Bool {
  lf_mbt_write_u64(self.raw, v) == 1
}
pub fn DataHandle::write_f32(self : DataHandle, v : Double) -> Bool {
  lf_mbt_write_f32(self.raw, v) == 1
}
pub fn DataHandle::write_f64(self : DataHandle, v : Double) -> Bool {
  lf_mbt_write_f64(self.raw, v) == 1
}
pub fn DataHandle::write_string(self : DataHandle, v : String) -> Bool {
  lf_mbt_write_string(self.raw, v) == 1
}
pub fn DataHandle::write_bytes_z(self : DataHandle, data : Bytes) -> Bool {
  lf_mbt_write_bytes_z(self.raw, data) == 1
}
pub fn DataHandle::write_uid(self : DataHandle, uid : Bytes) -> Bool {
  lf_mbt_write_uid(self.raw, uid) == 1
}

pub fn last_read_ok() -> Bool { lf_mbt_last_read_ok() == 1 }

pub fn DataHandle::read_i8(self : DataHandle) -> Int32 {
  lf_mbt_read_i8(self.raw)
}
pub fn DataHandle::read_u8(self : DataHandle) -> Int32 {
  lf_mbt_read_u8(self.raw)
}
pub fn DataHandle::read_i16(self : DataHandle) -> Int32 {
  lf_mbt_read_i16(self.raw)
}
pub fn DataHandle::read_u16(self : DataHandle) -> Int32 {
  lf_mbt_read_u16(self.raw)
}
pub fn DataHandle::read_i32(self : DataHandle) -> Int32 {
  lf_mbt_read_i32(self.raw)
}
pub fn DataHandle::read_u32(self : DataHandle) -> Int32 {
  lf_mbt_read_u32(self.raw)
}
pub fn DataHandle::read_i64(self : DataHandle) -> Int64 {
  lf_mbt_read_i64(self.raw)
}
pub fn DataHandle::read_u64(self : DataHandle) -> Int64 {
  lf_mbt_read_u64(self.raw)
}
pub fn DataHandle::read_f32(self : DataHandle) -> Double {
  lf_mbt_read_f32(self.raw)
}
pub fn DataHandle::read_f64(self : DataHandle) -> Double {
  lf_mbt_read_f64(self.raw)
}
pub fn DataHandle::read_string(self : DataHandle) -> String {
  lf_mbt_read_string(self.raw)
}
pub fn DataHandle::read_bytes_z(self : DataHandle) -> Bytes {
  lf_mbt_read_bytes_z(self.raw)
}
pub fn DataHandle::read_uid(self : DataHandle) -> Bytes {
  lf_mbt_read_uid(self.raw)
}
pub fn DataHandle::p2p_uid(self : DataHandle) -> Bytes {
  lf_mbt_data_p2p_uid(self.raw)
}
pub fn DataHandle::p2p_name(self : DataHandle) -> String {
  lf_mbt_data_p2p_name(self.raw)
}

// -----------------------------------------------------------------------------
// AppHandle
// -----------------------------------------------------------------------------

pub struct AppHandle {
  raw : Int64
}

pub fn new_app_handle(name : String, desc : String) -> AppHandle {
  { raw: lf_mbt_app_create(name, desc) }
}

pub fn AppHandle::raw(self : AppHandle) -> Int64 { self.raw }
pub fn AppHandle::is_nil(self : AppHandle) -> Bool { self.raw == 0 }
pub fn AppHandle::name_from_lib(self : AppHandle) -> String {
  lf_mbt_app_name(self.raw)
}
pub fn AppHandle::bind_to_clients(self : AppHandle) -> Int32 {
  lf_mbt_bind_app(self.raw)
}
pub fn AppHandle::close(self : AppHandle) -> Unit {
  if self.raw != 0 {
    lf_mbt_app_free(self.raw)
  }
}
pub fn generate_app_name() -> String { lf_mbt_generate_app_name() }

// -----------------------------------------------------------------------------
// Event polling (low level)
// -----------------------------------------------------------------------------

pub struct Event {
  kind : Int32
  handler : Int32
  event_id : Int32
  status : Int32
  input : Int64
  output : Int64
  payload_size : Int64
  addr : String
}

pub fn poll_event(timeout_ms : Int32) -> Event? {
  let raw = lf_mbt_poll(timeout_ms)
  if raw == 0 {
    return None
  }
  let ev : Event = {
    kind: lf_mbt_ev_kind(raw),
    handler: lf_mbt_ev_handler(raw),
    event_id: lf_mbt_ev_id(raw),
    status: lf_mbt_ev_status(raw),
    input: lf_mbt_ev_input(raw),
    output: lf_mbt_ev_output(raw),
    payload_size: lf_mbt_ev_payload_size(raw),
    addr: lf_mbt_ev_addr(raw),
  }
  lf_mbt_ev_free(raw)
  Some(ev)
}

pub fn Event::input_data(self : Event) -> DataHandle {
  wrap_borrowed(self.input, "")
}
pub fn Event::output_data(self : Event) -> DataHandle {
  wrap_borrowed(self.output, "")
}
pub fn event_reply(ev : Event) -> Bool { lf_mbt_event_reply(ev.event_id) == 1 }
pub fn event_release(ev : Event) -> Bool { lf_mbt_event_release(ev.event_id) == 1 }
pub fn events_clear() -> Int32 { lf_mbt_events_clear() }

// -----------------------------------------------------------------------------
// Framework: handler tables, local dispatch and event pumping
// -----------------------------------------------------------------------------

priv struct CallEntry {
  key : String
  id : Int32
  handler : (DataHandle, DataHandle) -> Unit
}

priv struct NotifyEntry {
  key : String
  id : Int32
  handler : (DataHandle) -> Unit
}

priv struct AsyncEntry {
  tag : Int32
  handler : (Int32, DataHandle) -> Unit
}

pub struct Framework {
  priv mut next_id : Int32
  priv mut calls : Array[CallEntry]
  priv mut notifies : Array[NotifyEntry]
  priv asyncs : Array[AsyncEntry]
}

pub fn new_framework() -> Framework {
  { next_id: 1, calls: [], notifies: [], asyncs: [] }
}

pub fn Framework::alloc_handler_id(self : Framework, api_name : String) -> Int32 {
  let id = self.next_id
  self.next_id = self.next_id + 1
  id
}

pub fn Framework::new_app(self : Framework, name : String, desc : String) -> AppHandle {
  { raw: lf_mbt_app_create(name, desc) }
}

pub fn Framework::register_call(self : Framework, app : AppHandle, api_name : String, desc : String, handler : (DataHandle, DataHandle) -> Unit) -> Bool {
  let id = self.alloc_handler_id(api_name)
  if lf_mbt_register_call(app.raw, id, api_name, desc) != 1 {
    return false
  }
  self.calls.push({ key: api_name.to_lower(), id: id, handler: handler })
  true
}

pub fn Framework::register_notify(self : Framework, app : AppHandle, api_name : String, desc : String, handler : (DataHandle) -> Unit) -> Bool {
  let id = self.alloc_handler_id(api_name)
  if lf_mbt_register_notify(app.raw, id, api_name, desc) != 1 {
    return false
  }
  self.notifies.push({ key: api_name.to_lower(), id: id, handler: handler })
  true
}

pub fn Framework::register_p2p_call(self : Framework, api_name : String, desc : String, handler : (DataHandle, DataHandle) -> Unit) -> Bool {
  let id = self.alloc_handler_id(api_name)
  if lf_mbt_register_p2p_call(id, api_name, desc) != 1 {
    return false
  }
  self.calls.push({ key: api_name.to_lower(), id: id, handler: handler })
  true
}

pub fn Framework::register_p2p_notify(self : Framework, api_name : String, desc : String, handler : (DataHandle) -> Unit) -> Bool {
  let id = self.alloc_handler_id(api_name)
  if lf_mbt_register_p2p_notify(id, api_name, desc) != 1 {
    return false
  }
  self.notifies.push({ key: api_name.to_lower(), id: id, handler: handler })
  true
}

pub fn Framework::unregister(self : Framework, app : AppHandle, api_name : String) -> Bool {
  let rc = lf_mbt_unregister(app.raw, api_name)
  if rc == 1 {
    let key = api_name.to_lower()
    let kept : Array[CallEntry] = []
    for i in 0..<self.calls.length() {
      if self.calls[i].key != key {
        kept.push(self.calls[i])
      }
    }
    self.calls = kept
  }
  rc == 1
}

pub fn Framework::unregister_p2p(self : Framework, api_name : String) -> Bool {
  let rc = lf_mbt_unregister_p2p(api_name)
  if rc == 1 {
    let key = api_name.to_lower()
    let kept_calls : Array[CallEntry] = []
    for i in 0..<self.calls.length() {
      if self.calls[i].key != key {
        kept_calls.push(self.calls[i])
      }
    }
    self.calls = kept_calls
    let kept_notifies : Array[NotifyEntry] = []
    for i in 0..<self.notifies.length() {
      if self.notifies[i].key != key {
        kept_notifies.push(self.notifies[i])
      }
    }
    self.notifies = kept_notifies
  }
  rc == 1
}

pub fn Framework::local_call(self : Framework, app : AppHandle, param : DataHandle) -> DataHandle {
  let _ = app
  let key = param.api.to_lower()
  let out = new_data_handle(param.api)
  for i in 0..<self.calls.length() {
    if self.calls[i].key == key {
      let out_view = wrap_borrowed(out.raw, param.api)
      (self.calls[i].handler)(param, out_view)
      out.set_pos(0)
    }
  }
  out
}

pub fn Framework::local_notify(self : Framework, app : AppHandle, param : DataHandle) -> Unit {
  let _ = app
  let key = param.api.to_lower()
  for i in 0..<self.notifies.length() {
    if self.notifies[i].key == key {
      (self.notifies[i].handler)(param)
    }
  }
}

pub fn Framework::pump_once(self : Framework, timeout_ms : Int32) -> Bool {
  let raw = lf_mbt_poll(timeout_ms)
  if raw == 0 {
    return false
  }
  let kind = lf_mbt_ev_kind(raw)
  let handler_id = lf_mbt_ev_handler(raw)
  let event_id = lf_mbt_ev_id(raw)
  let status = lf_mbt_ev_status(raw)
  let input = lf_mbt_ev_input(raw)
  let output = lf_mbt_ev_output(raw)
  let addr = lf_mbt_ev_addr(raw)
  let _ = lf_mbt_ev_free(raw)
  if kind == EV_CALL {
    let inp = wrap_borrowed(input, "")
    let out = wrap_borrowed(output, "")
    for i in 0..<self.calls.length() {
      if self.calls[i].id == handler_id {
        (self.calls[i].handler)(inp, out)
      }
    }
    let _ = lf_mbt_event_reply(event_id)
  } else if kind == EV_NOTIFY {
    let inp = wrap_borrowed(input, "")
    for i in 0..<self.notifies.length() {
      if self.notifies[i].id == handler_id {
        (self.notifies[i].handler)(inp)
      }
    }
    let _ = lf_mbt_event_release(event_id)
  } else if kind == EV_ASYNC {
    let res = wrap_borrowed(if status != 0 { input } else { 0 }, "")
    for i in 0..<self.asyncs.length() {
      if self.asyncs[i].tag == handler_id {
        (self.asyncs[i].handler)(handler_id, res)
      }
    }
    let _ = lf_mbt_event_release(event_id)
  } else {
    let _ = addr
    let _ = lf_mbt_event_release(event_id)
  }
  true
}

pub fn Framework::pump_for(self : Framework, seconds : Double) -> Unit {
  let end = now_ms() + (seconds * 1000.0).to_int64()
  while now_ms() < end {
    let _ = self.pump_once(50)
  }
}

pub fn Framework::pump_until(self : Framework, timeout_ms : Int64, pred : () -> Bool) -> Bool {
  let end = now_ms() + timeout_ms
  while true {
    if pred() {
      return true
    }
    let _ = self.pump_once(50)
    if now_ms() >= end {
      return pred()
    }
  }
  false
}

pub fn Framework::send_async(self : Framework, app_name : String, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_async_call(app_name, param.raw, tag)
}

pub fn Framework::send_async_sequenced(self : Framework, app_name : String, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_async_sequenced_call(app_name, param.raw, tag)
}

pub fn Framework::send_uid_async(self : Framework, uid : Bytes, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_uid_async_call(uid, param.raw, tag)
}

pub fn Framework::send_uid_async_sequenced(self : Framework, uid : Bytes, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_uid_async_sequenced_call(uid, param.raw, tag)
}

pub fn Framework::send_p2pname_async(self : Framework, name : String, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_p2pname_async_call(name, param.raw, tag)
}

pub fn Framework::send_p2pname_async_sequenced(self : Framework, name : String, param : DataHandle, tag : Int32, handler : (Int32, DataHandle) -> Unit) -> Int32 {
  self.asyncs.push({ tag: tag, handler: handler })
  lf_mbt_p2pname_async_sequenced_call(name, param.raw, tag)
}


// -----------------------------------------------------------------------------
// Framework preparation and remote invocation
// -----------------------------------------------------------------------------

pub fn reset_prepare() -> Unit { lf_mbt_reset_prepare() }
pub fn prepare_service(listening_addr : String, physics_addr : String) -> Int32 {
  lf_mbt_prepare_service(listening_addr, physics_addr)
}
pub fn prepare_client(physics_addr : String, app : AppHandle) -> Int32 {
  lf_mbt_prepare_client(physics_addr, app.raw)
}
pub fn prepare_client_no_app(physics_addr : String) -> Int32 {
  lf_mbt_prepare_client(physics_addr, 0)
}
pub fn prepare_done() -> Bool { lf_mbt_prepare_done() == 1 }
pub fn main_thread_active() -> Bool { lf_mbt_check_main_thread() == 1 }
pub fn exit_main_thread() -> Unit { lf_mbt_exit_main_thread() }
pub fn shutdown() -> Unit { lf_mbt_shutdown() }

pub fn check_app(name : String) -> Bool { lf_mbt_check_app(name) == 1 }
pub fn check_api(app : String, api : String) -> Bool {
  lf_mbt_check_api(app, api) == 1
}
pub fn check_uid(uid : Bytes) -> Bool { lf_mbt_check_uid(uid) == 1 }
pub fn check_uid_api(uid : Bytes, api : String) -> Bool {
  lf_mbt_check_uid_api(uid, api) == 1
}
pub fn check_p2pname(name : String) -> Bool { lf_mbt_check_p2pname(name) == 1 }
pub fn check_p2pname_api(name : String, api : String) -> Bool {
  lf_mbt_check_p2pname_api(name, api) == 1
}

pub fn wait_for_api(app : String, api : String, timeout_ms : Int32) -> Bool {
  let end = now_ms() + timeout_ms.to_int64()
  while true {
    if check_api(app, api) {
      return true
    }
    if now_ms() >= end {
      return false
    }
    sleep_ms(50)
  }
  false
}

pub fn call(app_name : String, param : DataHandle, timeout_ms : Int64) -> DataHandle {
  let raw = lf_mbt_call(app_name, param.raw, timeout_ms)
  wrap_borrowed(raw, app_name)
}

pub fn notify(app_name : String, param : DataHandle) -> Unit {
  lf_mbt_notify(app_name, param.raw)
}

pub fn sequenced_notify(app_name : String, param : DataHandle) -> Unit {
  lf_mbt_sequenced_notify(app_name, param.raw)
}

pub fn async_call(app_name : String, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_async_call(app_name, param.raw, tag)
}

pub fn async_sequenced_call(app_name : String, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_async_sequenced_call(app_name, param.raw, tag)
}

pub fn uid_call(uid : Bytes, param : DataHandle, timeout_ms : Int64) -> DataHandle {
  let raw = lf_mbt_uid_call(uid, param.raw, timeout_ms)
  wrap_borrowed(raw, "")
}

pub fn uid_notify(uid : Bytes, param : DataHandle) -> Unit {
  lf_mbt_uid_notify(uid, param.raw)
}

pub fn uid_sequenced_notify(uid : Bytes, param : DataHandle) -> Unit {
  lf_mbt_uid_sequenced_notify(uid, param.raw)
}

pub fn uid_async_call(uid : Bytes, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_uid_async_call(uid, param.raw, tag)
}

pub fn uid_async_sequenced_call(uid : Bytes, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_uid_async_sequenced_call(uid, param.raw, tag)
}

pub fn p2pname_call(name : String, param : DataHandle, timeout_ms : Int64) -> DataHandle {
  let raw = lf_mbt_p2pname_call(name, param.raw, timeout_ms)
  wrap_borrowed(raw, name)
}

pub fn p2pname_notify(name : String, param : DataHandle) -> Unit {
  lf_mbt_p2pname_notify(name, param.raw)
}

pub fn p2pname_sequenced_notify(name : String, param : DataHandle) -> Unit {
  lf_mbt_p2pname_sequenced_notify(name, param.raw)
}

pub fn p2pname_async_call(name : String, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_p2pname_async_call(name, param.raw, tag)
}

pub fn p2pname_async_sequenced_call(name : String, param : DataHandle, tag : Int32) -> Int32 {
  lf_mbt_p2pname_async_sequenced_call(name, param.raw, tag)
}

pub fn status_count() -> Int32 { lf_mbt_status_count() }
pub fn get_status() -> String { lf_mbt_get_status() }
pub fn post_status(msg : String) -> Unit { lf_mbt_post_status(msg) }
pub fn set_network_event(enable : Bool) -> Unit {
  lf_mbt_set_network_event(if enable { 1 } else { 0 })
}