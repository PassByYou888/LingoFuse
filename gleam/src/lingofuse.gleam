//// LingoFuse binding for Gleam (Erlang target).
////
//// The binding talks to LingoFuse64.dll through the bundled flat C bridge
//// (`lf_bridge.c`) compiled into the NIF module `lf_nif` (see `lf_nif.c`).
//// All FFI lives behind the private `nif_*` externals declared at the top of
//// this file; everything below them is pure Gleam.
////
//// CONCEPTS
////   Data      -- wraps a TDataHnd; typed little-endian I/O helpers reproduce
////                the LingoFuse wire contract byte for byte.  Check `owned`
////                before closing: handles returned to callers are owned,
////                callback input/output handles are borrowed.
////   App       -- wraps a TAppHnd (an application namespace).
////   Framework -- immutable handler table threaded through registration and
////                the event pump.  Native callbacks arrive on C4 worker
////                threads and are queued by the bridge until `pump_once` runs.
////
//// IMPORTANT
////   Handlers run while you are inside `pump_once` on your own thread.  Do NOT
////   call blocking framework functions (call / notify / prepare_done /
////   shutdown) from inside a handler: they are not reentrant.  Use
////   `local_call` / `local_notify` for in-process self tests; they dispatch
////   straight to the handler table.

// -----------------------------------------------------------------------------
// Erlang helper externals (pure Erlang helpers live in lf_nif.erl)
// -----------------------------------------------------------------------------

@external(erlang, "lf_nif", "println")
pub fn println(s: String) -> Nil

@external(erlang, "lf_nif", "int_to_str")
pub fn int_to_str(i: Int) -> String

@external(erlang, "lf_nif", "parse_int")
pub fn parse_int(s: String, default: Int) -> Int

@external(erlang, "lf_nif", "parse_float")
pub fn parse_float(s: String, default: Float) -> Float

@external(erlang, "lf_nif", "fmt_float")
pub fn fmt_float(f: Float) -> String

@external(erlang, "lf_nif", "str_len")
pub fn str_len(s: String) -> Int

@external(erlang, "lf_nif", "arg_value")
pub fn arg_value(key: String, default: String) -> String

@external(erlang, "lf_nif", "env")
pub fn env(name: String, default: String) -> String

@external(erlang, "lf_nif", "seq_bytes")
pub fn seq_bytes(start: Int, len: Int) -> String

@external(erlang, "lf_nif", "zero_bytes")
pub fn zero_bytes(len: Int) -> String

@external(erlang, "lf_nif", "to_lower")
fn to_lower(s: String) -> String

@external(erlang, "erlang", "trunc")
pub fn trunc(f: Float) -> Int

@external(erlang, "erlang", "halt")
pub fn halt(code: Int) -> Nil

// -----------------------------------------------------------------------------
// Mutable test cell (single Erlang process; backed by lf_nif.erl)
// -----------------------------------------------------------------------------

pub type Cell(a)

@external(erlang, "lf_nif", "cell_new")
pub fn cell_new(value: a) -> Cell(a)

@external(erlang, "lf_nif", "cell_get")
pub fn cell_get(cell: Cell(a)) -> a

@external(erlang, "lf_nif", "cell_set")
pub fn cell_set(cell: Cell(a), value: a) -> Nil

// -----------------------------------------------------------------------------
// Raw NIF externals (implemented in lf_nif.c)
// -----------------------------------------------------------------------------

// lifecycle
@external(erlang, "lf_nif", "lfx_load")
fn nif_load(path: String) -> Bool
@external(erlang, "lf_nif", "lfx_loaded")
fn nif_loaded() -> Bool
@external(erlang, "lf_nif", "lfx_last_error")
fn nif_last_error() -> String
@external(erlang, "lf_nif", "lfx_version")
fn nif_version() -> String
@external(erlang, "lf_nif", "lfx_unload")
fn nif_unload() -> Nil
@external(erlang, "lf_nif", "lfx_now_ms")
fn nif_now_ms() -> Int
@external(erlang, "lf_nif", "lfx_sleep_ms")
fn nif_sleep_ms(ms: Int) -> Nil

// event queue
@external(erlang, "lf_nif", "lfx_poll")
fn nif_poll(timeout_ms: Int) -> PollResult
@external(erlang, "lf_nif", "lfx_event_reply")
fn nif_event_reply(event_id: Int) -> Bool
@external(erlang, "lf_nif", "lfx_event_release")
fn nif_event_release(event_id: Int) -> Bool
@external(erlang, "lf_nif", "lfx_events_clear")
fn nif_events_clear() -> Int

// data handles
@external(erlang, "lf_nif", "lfx_data_create")
fn nif_data_create(method: String) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_data_create_permanent")
fn nif_data_create_permanent(method: String) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_data_free")
fn nif_data_free(ptr: Int) -> Nil
@external(erlang, "lf_nif", "lfx_data_write")
fn nif_data_write(ptr: Int, data: String) -> Int
@external(erlang, "lf_nif", "lfx_data_read")
fn nif_data_read(ptr: Int, size: Int) -> Result(String, Nil)
@external(erlang, "lf_nif", "lfx_data_pos")
fn nif_data_pos(ptr: Int) -> Int
@external(erlang, "lf_nif", "lfx_data_setpos")
fn nif_data_setpos(ptr: Int, pos: Int) -> Nil
@external(erlang, "lf_nif", "lfx_data_size")
fn nif_data_size(ptr: Int) -> Int
@external(erlang, "lf_nif", "lfx_data_setsize")
fn nif_data_setsize(ptr: Int, size: Int) -> Nil
@external(erlang, "lf_nif", "lfx_data_p2p_uid")
fn nif_data_p2p_uid(ptr: Int) -> String
@external(erlang, "lf_nif", "lfx_data_p2p_name")
fn nif_data_p2p_name(ptr: Int) -> String

// typed writers
@external(erlang, "lf_nif", "lfx_write_i8")
fn nif_write_i8(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_u8")
fn nif_write_u8(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_i16")
fn nif_write_i16(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_u16")
fn nif_write_u16(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_i32")
fn nif_write_i32(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_u32")
fn nif_write_u32(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_i64")
fn nif_write_i64(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_u64")
fn nif_write_u64(ptr: Int, v: Int) -> Bool
@external(erlang, "lf_nif", "lfx_write_f32")
fn nif_write_f32(ptr: Int, v: Float) -> Bool
@external(erlang, "lf_nif", "lfx_write_f64")
fn nif_write_f64(ptr: Int, v: Float) -> Bool
@external(erlang, "lf_nif", "lfx_write_string")
fn nif_write_string(ptr: Int, v: String) -> Bool
@external(erlang, "lf_nif", "lfx_write_bytes_z")
fn nif_write_bytes_z(ptr: Int, v: String) -> Bool
@external(erlang, "lf_nif", "lfx_write_uid")
fn nif_write_uid(ptr: Int, v: String) -> Bool

// typed readers
@external(erlang, "lf_nif", "lfx_read_i8")
fn nif_read_i8(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_u8")
fn nif_read_u8(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_i16")
fn nif_read_i16(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_u16")
fn nif_read_u16(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_i32")
fn nif_read_i32(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_u32")
fn nif_read_u32(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_i64")
fn nif_read_i64(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_u64")
fn nif_read_u64(ptr: Int) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_read_f32")
fn nif_read_f32(ptr: Int) -> Result(Float, Nil)
@external(erlang, "lf_nif", "lfx_read_f64")
fn nif_read_f64(ptr: Int) -> Result(Float, Nil)
@external(erlang, "lf_nif", "lfx_read_string")
fn nif_read_string(ptr: Int) -> Result(String, Nil)
@external(erlang, "lf_nif", "lfx_read_bytes_z")
fn nif_read_bytes_z(ptr: Int, cap: Int) -> Result(String, Nil)
@external(erlang, "lf_nif", "lfx_read_uid")
fn nif_read_uid(ptr: Int) -> Result(String, Nil)

// application handles and registration
@external(erlang, "lf_nif", "lfx_app_create")
fn nif_app_create(name: String, desc: String) -> Result(Int, Nil)
@external(erlang, "lf_nif", "lfx_app_free")
fn nif_app_free(ptr: Int) -> Nil
@external(erlang, "lf_nif", "lfx_app_name")
fn nif_app_name(ptr: Int) -> String
@external(erlang, "lf_nif", "lfx_generate_app_name")
fn nif_generate_app_name() -> String
@external(erlang, "lf_nif", "lfx_bind_app")
fn nif_bind_app(ptr: Int) -> Int
@external(erlang, "lf_nif", "lfx_register_call")
fn nif_register_call(ptr: Int, id: Int, method: String, desc: String) -> Bool
@external(erlang, "lf_nif", "lfx_register_notify")
fn nif_register_notify(ptr: Int, id: Int, method: String, desc: String) -> Bool
@external(erlang, "lf_nif", "lfx_unregister")
fn nif_unregister(ptr: Int, method: String) -> Bool
@external(erlang, "lf_nif", "lfx_register_p2p_call")
fn nif_register_p2p_call(id: Int, method: String, desc: String) -> Bool
@external(erlang, "lf_nif", "lfx_register_p2p_notify")
fn nif_register_p2p_notify(id: Int, method: String, desc: String) -> Bool
@external(erlang, "lf_nif", "lfx_unregister_p2p")
fn nif_unregister_p2p(method: String) -> Bool

// framework preparation
@external(erlang, "lf_nif", "lfx_reset_prepare")
fn nif_reset_prepare() -> Nil
@external(erlang, "lf_nif", "lfx_prepare_service")
fn nif_prepare_service(listen: String, physics: String) -> Int
@external(erlang, "lf_nif", "lfx_prepare_client")
fn nif_prepare_client(physics: String, app_ptr: Int) -> Int
@external(erlang, "lf_nif", "lfx_prepare_done")
fn nif_prepare_done() -> Bool
@external(erlang, "lf_nif", "lfx_exit_main_thread")
fn nif_exit_main_thread() -> Nil
@external(erlang, "lf_nif", "lfx_check_main_thread")
fn nif_check_main_thread() -> Bool
@external(erlang, "lf_nif", "lfx_shutdown")
fn nif_shutdown() -> Nil

// remote invocation -- app name
@external(erlang, "lf_nif", "lfx_call")
fn nif_call(app: String, param: Int, timeout_ms: Int) -> Int
@external(erlang, "lf_nif", "lfx_async_call")
fn nif_async_call(app: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_async_sequenced_call")
fn nif_async_sequenced_call(app: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_notify")
fn nif_notify(app: String, param: Int) -> Nil
@external(erlang, "lf_nif", "lfx_sequenced_notify")
fn nif_sequenced_notify(app: String, param: Int) -> Nil

// remote invocation -- 32-byte UID
@external(erlang, "lf_nif", "lfx_uid_call")
fn nif_uid_call(uid: String, param: Int, timeout_ms: Int) -> Int
@external(erlang, "lf_nif", "lfx_uid_async_call")
fn nif_uid_async_call(uid: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_uid_async_sequenced_call")
fn nif_uid_async_sequenced_call(uid: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_uid_notify")
fn nif_uid_notify(uid: String, param: Int) -> Nil
@external(erlang, "lf_nif", "lfx_uid_sequenced_notify")
fn nif_uid_sequenced_notify(uid: String, param: Int) -> Nil

// remote invocation -- P2P group name
@external(erlang, "lf_nif", "lfx_p2pname_call")
fn nif_p2pname_call(name: String, param: Int, timeout_ms: Int) -> Int
@external(erlang, "lf_nif", "lfx_p2pname_async_call")
fn nif_p2pname_async_call(name: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_p2pname_async_sequenced_call")
fn nif_p2pname_async_sequenced_call(name: String, param: Int, tag: Int) -> Bool
@external(erlang, "lf_nif", "lfx_p2pname_notify")
fn nif_p2pname_notify(name: String, param: Int) -> Nil
@external(erlang, "lf_nif", "lfx_p2pname_sequenced_notify")
fn nif_p2pname_sequenced_notify(name: String, param: Int) -> Nil

// queries, options, status, network events
@external(erlang, "lf_nif", "lfx_check_app")
fn nif_check_app(name: String) -> Bool
@external(erlang, "lf_nif", "lfx_check_api")
fn nif_check_api(app: String, api: String) -> Bool
@external(erlang, "lf_nif", "lfx_check_uid")
fn nif_check_uid(uid: String) -> Bool
@external(erlang, "lf_nif", "lfx_check_uid_api")
fn nif_check_uid_api(uid: String, api: String) -> Bool
@external(erlang, "lf_nif", "lfx_check_p2pname")
fn nif_check_p2pname(name: String) -> Bool
@external(erlang, "lf_nif", "lfx_check_p2pname_api")
fn nif_check_p2pname_api(name: String, api: String) -> Bool
@external(erlang, "lf_nif", "lfx_set_option")
fn nif_set_option(option: String, value: String) -> Nil
@external(erlang, "lf_nif", "lfx_get_option")
fn nif_get_option(option: String) -> String
@external(erlang, "lf_nif", "lfx_status_count")
fn nif_status_count() -> Int
@external(erlang, "lf_nif", "lfx_get_status")
fn nif_get_status() -> String
@external(erlang, "lf_nif", "lfx_post_status")
fn nif_post_status(status: String) -> Nil
@external(erlang, "lf_nif", "lfx_set_network_event")
fn nif_set_network_event(enable: Int) -> Nil

// -----------------------------------------------------------------------------
// Public types
// -----------------------------------------------------------------------------

pub type PollResult {
  Timeout
  Event(Int, Int, Int, Int, Int, Int, Int, String)
}

pub opaque type Data {
  Data(ptr: Int, api: String, owned: Bool)
}

pub opaque type App {
  App(ptr: Int)
}

pub type CallHandler = fn(Data, Data) -> Nil
pub type NotifyHandler = fn(Data) -> Nil
pub type AsyncHandler = fn(Int, Data) -> Nil
pub type NetworkHandler = fn(String) -> Nil

pub type Framework {
  Framework(
    next_id: Int,
    calls: List(#(Int, String, CallHandler)),
    notifies: List(#(Int, String, NotifyHandler)),
    asyncs: List(#(Int, AsyncHandler)),
    connect: List(NetworkHandler),
    disconnect: List(NetworkHandler),
  )
}

// -----------------------------------------------------------------------------
// Runtime lifecycle
// -----------------------------------------------------------------------------

/// Loads LingoFuse64.dll.  `path_or_dir` may be a directory containing the
/// DLL (with z_ipc_64.dll / mimalloc64.dll next to it), a full path to the
/// DLL itself, or an empty string to search PATH.
pub fn load_runtime(path_or_dir: String) -> Bool {
  nif_load(path_or_dir)
}

pub fn is_loaded() -> Bool {
  nif_loaded()
}

pub fn last_error() -> String {
  nif_last_error()
}

pub fn bridge_version() -> String {
  nif_version()
}

pub fn unload_runtime() -> Nil {
  let _ = nif_events_clear()
  nif_unload()
}

pub fn now_ms() -> Int {
  nif_now_ms()
}

pub fn sleep_ms(ms: Int) -> Nil {
  nif_sleep_ms(ms)
}

// -----------------------------------------------------------------------------
// Options
// -----------------------------------------------------------------------------

pub fn set_option(name: String, value: String) -> Nil {
  nif_set_option(name, value)
}

pub fn get_option(name: String) -> String {
  nif_get_option(name)
}

pub fn set_bool_option(name: String, value: Bool) -> Nil {
  case value {
    True -> nif_set_option(name, "1")
    False -> nif_set_option(name, "0")
  }
}

pub fn get_bool_option(name: String) -> Bool {
  let v = get_option(name)
  !{ v == "" } && !{ v == "0" } && !{ to_lower(v) == "false" }
}

pub fn set_password(v: String) -> Nil {
  set_option("password", v)
}

pub fn set_quiet(v: Bool) -> Nil {
  set_bool_option("Quiet", v)
}

pub fn set_overlap_connection(v: Bool) -> Nil {
  set_bool_option("Overlap_Connection", v)
}

pub fn set_wait_connection_ready_ok(v: Bool) -> Nil {
  set_bool_option("Wait_Connection_ReadyOk", v)
}

pub fn set_wait_connection_timeout(ms: Int) -> Nil {
  set_option("Wait_Connection_Timeout", int_to_str(ms))
}

pub fn set_p2p_name(v: String) -> Nil {
  set_option("LF_P2P_name", v)
}

/// Reproduces the option set every first-party binding uses before
/// connecting as a client.
pub fn apply_standard_client_profile(wait_ready: Bool, timeout_ms: Int) -> Nil {
  set_quiet(True)
  set_overlap_connection(True)
  set_wait_connection_ready_ok(wait_ready)
  set_wait_connection_timeout(timeout_ms)
}

// -----------------------------------------------------------------------------
// Data handles
// -----------------------------------------------------------------------------

pub fn new_data(api: String) -> Data {
  case nif_data_create(api) {
    Ok(ptr) -> Data(ptr, api, True)
    Error(_) -> Data(0, api, True)
  }
}

pub fn new_data_permanent(api: String) -> Data {
  case nif_data_create_permanent(api) {
    Ok(ptr) -> Data(ptr, api, True)
    Error(_) -> Data(0, api, True)
  }
}

pub fn is_nil(d: Data) -> Bool {
  d.ptr == 0
}

pub fn data_size(d: Data) -> Int {
  nif_data_size(d.ptr)
}

pub fn data_pos(d: Data) -> Int {
  nif_data_pos(d.ptr)
}

pub fn set_pos(d: Data, pos: Int) -> Nil {
  nif_data_setpos(d.ptr, pos)
}

pub fn set_size(d: Data, size: Int) -> Nil {
  nif_data_setsize(d.ptr, size)
}

pub fn rewind(d: Data) -> Nil {
  set_pos(d, 0)
}

/// Frees the handle only when this binding owns it.  Borrowed handles
/// (callback inputs / outputs) are owned by the framework.
pub fn close_data(d: Data) -> Nil {
  case d.owned && d.ptr != 0 {
    True -> nif_data_free(d.ptr)
    False -> Nil
  }
}

// Typed writers ---------------------------------------------------------------

pub fn write_i8(d: Data, v: Int) -> Bool {
  nif_write_i8(d.ptr, v)
}

pub fn write_u8(d: Data, v: Int) -> Bool {
  nif_write_u8(d.ptr, v)
}

pub fn write_i16(d: Data, v: Int) -> Bool {
  nif_write_i16(d.ptr, v)
}

pub fn write_u16(d: Data, v: Int) -> Bool {
  nif_write_u16(d.ptr, v)
}

pub fn write_i32(d: Data, v: Int) -> Bool {
  nif_write_i32(d.ptr, v)
}

pub fn write_u32(d: Data, v: Int) -> Bool {
  nif_write_u32(d.ptr, v)
}

pub fn write_i64(d: Data, v: Int) -> Bool {
  nif_write_i64(d.ptr, v)
}

pub fn write_u64(d: Data, v: Int) -> Bool {
  nif_write_u64(d.ptr, v)
}

pub fn write_f32(d: Data, v: Float) -> Bool {
  nif_write_f32(d.ptr, v)
}

pub fn write_f64(d: Data, v: Float) -> Bool {
  nif_write_f64(d.ptr, v)
}

pub fn write_string(d: Data, v: String) -> Bool {
  nif_write_string(d.ptr, v)
}

pub fn write_bytes_z(d: Data, bytes: String) -> Bool {
  nif_write_bytes_z(d.ptr, bytes)
}

pub fn write_uid(d: Data, uid: String) -> Bool {
  nif_write_uid(d.ptr, uid)
}

/// Writes raw bytes at the current cursor and returns the number of bytes
/// written (-1 on failure).
pub fn data_write(d: Data, bytes: String) -> Int {
  nif_data_write(d.ptr, bytes)
}

/// Reads up to `size` raw bytes from the cursor; returns the bytes read.
pub fn data_read(d: Data, size: Int) -> String {
  case nif_data_read(d.ptr, size) {
    Ok(b) -> b
    Error(_) -> ""
  }
}

// Typed readers ---------------------------------------------------------------

pub fn read_i8(d: Data) -> Result(Int, Nil) {
  nif_read_i8(d.ptr)
}

pub fn read_u8(d: Data) -> Result(Int, Nil) {
  nif_read_u8(d.ptr)
}

pub fn read_i16(d: Data) -> Result(Int, Nil) {
  nif_read_i16(d.ptr)
}

pub fn read_u16(d: Data) -> Result(Int, Nil) {
  nif_read_u16(d.ptr)
}

pub fn read_i32(d: Data) -> Result(Int, Nil) {
  nif_read_i32(d.ptr)
}

pub fn read_u32(d: Data) -> Result(Int, Nil) {
  nif_read_u32(d.ptr)
}

pub fn read_i64(d: Data) -> Result(Int, Nil) {
  nif_read_i64(d.ptr)
}

pub fn read_u64(d: Data) -> Result(Int, Nil) {
  nif_read_u64(d.ptr)
}

pub fn read_f32(d: Data) -> Result(Float, Nil) {
  nif_read_f32(d.ptr)
}

pub fn read_f64(d: Data) -> Result(Float, Nil) {
  nif_read_f64(d.ptr)
}

/// Reads up to the first NUL and advances past it.  Returns "" on failure.
pub fn read_string(d: Data) -> String {
  case nif_read_string(d.ptr) {
    Ok(s) -> s
    Error(_) -> ""
  }
}

/// Binary-safe read of the remaining bytes (stops at the cursor).
pub fn read_bytes_z(d: Data) -> String {
  let rem = data_size(d) - data_pos(d)
  case rem <= 0 {
    True -> ""
    False ->
      case nif_read_bytes_z(d.ptr, rem) {
        Ok(b) -> b
        Error(_) -> ""
      }
  }
}

/// Reads a 32-byte UID; returns "" on a short handle.
pub fn read_uid(d: Data) -> String {
  case nif_read_uid(d.ptr) {
    Ok(u) -> u
    Error(_) -> ""
  }
}

/// Sender UID side-data (zero-filled on a non-input handle).
pub fn p2p_uid(d: Data) -> String {
  nif_data_p2p_uid(d.ptr)
}

/// Sender P2P name side-data ("" on a non-input handle).
pub fn p2p_name(d: Data) -> String {
  nif_data_p2p_name(d.ptr)
}

// -----------------------------------------------------------------------------
// Application handles
// -----------------------------------------------------------------------------

pub fn new_app(name: String, desc: String) -> App {
  case nif_app_create(name, desc) {
    Ok(ptr) -> App(ptr)
    Error(_) -> App(0)
  }
}

pub fn app_is_nil(a: App) -> Bool {
  a.ptr == 0
}

pub fn app_name(a: App) -> String {
  nif_app_name(a.ptr)
}

pub fn app_bind(a: App) -> Int {
  nif_bind_app(a.ptr)
}

pub fn close_app(a: App) -> Nil {
  case a.ptr != 0 {
    True -> nif_app_free(a.ptr)
    False -> Nil
  }
}

pub fn generate_app_name() -> String {
  nif_generate_app_name()
}

// -----------------------------------------------------------------------------
// Framework, handlers and the event pump
// -----------------------------------------------------------------------------

pub fn new_framework() -> Framework {
  Framework(1, [], [], [], [], [])
}

pub fn register_call(
  fw: Framework,
  app: App,
  method: String,
  desc: String,
  handler: CallHandler,
) -> #(Bool, Framework) {
  let id = fw.next_id
  case nif_register_call(app.ptr, id, method, desc) {
    True ->
      #(
        True,
        Framework(
          id + 1,
          [#(id, to_lower(method), handler), ..fw.calls],
          fw.notifies,
          fw.asyncs,
          fw.connect,
          fw.disconnect,
        ),
      )
    False -> #(False, fw)
  }
}

pub fn register_notify(
  fw: Framework,
  app: App,
  method: String,
  desc: String,
  handler: NotifyHandler,
) -> #(Bool, Framework) {
  let id = fw.next_id
  case nif_register_notify(app.ptr, id, method, desc) {
    True ->
      #(
        True,
        Framework(
          id + 1,
          fw.calls,
          [#(id, to_lower(method), handler), ..fw.notifies],
          fw.asyncs,
          fw.connect,
          fw.disconnect,
        ),
      )
    False -> #(False, fw)
  }
}

pub fn register_p2p_call(
  fw: Framework,
  method: String,
  desc: String,
  handler: CallHandler,
) -> #(Bool, Framework) {
  let id = fw.next_id
  case nif_register_p2p_call(id, method, desc) {
    True ->
      #(
        True,
        Framework(
          id + 1,
          [#(id, to_lower(method), handler), ..fw.calls],
          fw.notifies,
          fw.asyncs,
          fw.connect,
          fw.disconnect,
        ),
      )
    False -> #(False, fw)
  }
}

pub fn register_p2p_notify(
  fw: Framework,
  method: String,
  desc: String,
  handler: NotifyHandler,
) -> #(Bool, Framework) {
  let id = fw.next_id
  case nif_register_p2p_notify(id, method, desc) {
    True ->
      #(
        True,
        Framework(
          id + 1,
          fw.calls,
          [#(id, to_lower(method), handler), ..fw.notifies],
          fw.asyncs,
          fw.connect,
          fw.disconnect,
        ),
      )
    False -> #(False, fw)
  }
}

pub fn unregister(app: App, method: String) -> Bool {
  nif_unregister(app.ptr, method)
}

pub fn unregister_p2p(method: String) -> Bool {
  nif_unregister_p2p(method)
}

pub fn set_connect_handler(fw: Framework, handler: NetworkHandler) -> Framework {
  nif_set_network_event(1)
  Framework(fw.next_id, fw.calls, fw.notifies, fw.asyncs, [handler], fw.disconnect)
}

pub fn set_disconnect_handler(fw: Framework, handler: NetworkHandler) -> Framework {
  nif_set_network_event(1)
  Framework(fw.next_id, fw.calls, fw.notifies, fw.asyncs, fw.connect, [handler])
}

fn call_by_name(
  entries: List(#(Int, String, CallHandler)),
  key: String,
) -> List(CallHandler) {
  case entries {
    [] -> []
    [#(_, name, h), ..rest] ->
      case name == key {
        True -> [h]
        False -> call_by_name(rest, key)
      }
  }
}

fn call_by_id(
  entries: List(#(Int, String, CallHandler)),
  id: Int,
) -> List(CallHandler) {
  case entries {
    [] -> []
    [#(entry_id, _, h), ..rest] ->
      case entry_id == id {
        True -> [h]
        False -> call_by_id(rest, id)
      }
  }
}

fn notify_by_name(
  entries: List(#(Int, String, NotifyHandler)),
  key: String,
) -> List(NotifyHandler) {
  case entries {
    [] -> []
    [#(_, name, h), ..rest] ->
      case name == key {
        True -> [h]
        False -> notify_by_name(rest, key)
      }
  }
}

fn notify_by_id(
  entries: List(#(Int, String, NotifyHandler)),
  id: Int,
) -> List(NotifyHandler) {
  case entries {
    [] -> []
    [#(entry_id, _, h), ..rest] ->
      case entry_id == id {
        True -> [h]
        False -> notify_by_id(rest, id)
      }
  }
}

fn async_by_tag(entries: List(#(Int, AsyncHandler)), tag: Int) -> List(AsyncHandler) {
  case entries {
    [] -> []
    [#(entry_tag, h), ..rest] ->
      case entry_tag == tag {
        True -> [h]
        False -> async_by_tag(rest, tag)
      }
  }
}

/// Dispatches a registered Call handler in-process without touching the
/// network.  Returns the handler's output handle (owned by the caller).
pub fn local_call(fw: Framework, app: App, param: Data) -> Data {
  let _ = app
  let out = new_data(param.api)
  case call_by_name(fw.calls, to_lower(param.api)) {
    [] -> out
    [h, ..] -> {
      h(param, Data(out.ptr, param.api, False))
      set_pos(out, 0)
      out
    }
  }
}

pub fn local_notify(fw: Framework, app: App, param: Data) -> Nil {
  let _ = app
  case notify_by_name(fw.notifies, to_lower(param.api)) {
    [] -> Nil
    [h, ..] -> h(param)
  }
}

/// Waits up to `timeout_ms` for one native event and dispatches it.
pub fn pump_once(fw: Framework, timeout_ms: Int) -> Bool {
  case nif_poll(timeout_ms) {
    Timeout -> False
    Event(kind, handler, event_id, status, input, output, _payload_size, addr) -> {
      case kind {
        1 -> {
          let inp = Data(input, "", False)
          let outp = Data(output, "", False)
          case call_by_id(fw.calls, handler) {
            [] -> Nil
            [h, ..] -> h(inp, outp)
          }
          let _ = nif_event_reply(event_id)
          Nil
        }
        2 -> {
          let inp = Data(input, "", False)
          case notify_by_id(fw.notifies, handler) {
            [] -> Nil
            [h, ..] -> h(inp)
          }
          let _ = nif_event_release(event_id)
          Nil
        }
        3 -> {
          let res =
            case status != 0 {
              True -> Data(input, "", False)
              False -> Data(0, "", False)
            }
          case async_by_tag(fw.asyncs, handler) {
            [] -> Nil
            [h, ..] -> h(handler, res)
          }
          let _ = nif_event_release(event_id)
          Nil
        }
        4 -> {
          let _ = nif_event_release(event_id)
          case fw.connect {
            [] -> Nil
            [h, ..] -> h(addr)
          }
          Nil
        }
        5 -> {
          let _ = nif_event_release(event_id)
          case fw.disconnect {
            [] -> Nil
            [h, ..] -> h(addr)
          }
          Nil
        }
        _ -> {
          let _ = nif_event_release(event_id)
          Nil
        }
      }
      True
    }
  }
}

/// Pumps events for `seconds` seconds (fractional allowed).
pub fn pump_for(fw: Framework, seconds: Float) -> Nil {
  let end = now_ms() + trunc(seconds *. 1000.0)
  pump_for_loop(fw, end)
}

fn pump_for_loop(fw: Framework, end: Int) -> Nil {
  let _ = pump_once(fw, 50)
  case now_ms() >= end {
    True -> Nil
    False -> pump_for_loop(fw, end)
  }
}

/// Pumps until `pred` returns True or the timeout expires.
pub fn pump_until(fw: Framework, timeout_ms: Int, pred: fn() -> Bool) -> Bool {
  pump_until_loop(fw, now_ms() + timeout_ms, pred)
}

fn pump_until_loop(fw: Framework, end: Int, pred: fn() -> Bool) -> Bool {
  case pred() {
    True -> True
    False -> {
      let _ = pump_once(fw, 50)
      case now_ms() >= end {
        True -> pred()
        False -> pump_until_loop(fw, end, pred)
      }
    }
  }
}

pub fn send_async(
  fw: Framework,
  app_name: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(
      fw.next_id,
      fw.calls,
      fw.notifies,
      [#(tag, handler), ..fw.asyncs],
      fw.connect,
      fw.disconnect,
    )
  let ok = nif_async_call(app_name, param.ptr, tag)
  #(ok, fw2)
}

pub fn send_async_sequenced(
  fw: Framework,
  app_name: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(
      fw.next_id,
      fw.calls,
      fw.notifies,
      [#(tag, handler), ..fw.asyncs],
      fw.connect,
      fw.disconnect,
    )
  let ok = nif_async_sequenced_call(app_name, param.ptr, tag)
  #(ok, fw2)
}

/// Sends an asynchronous call addressed by 32-byte UID.
pub fn send_uid_async(
  fw: Framework,
  uid: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(fw.next_id, fw.calls, fw.notifies, [#(tag, handler), ..fw.asyncs], fw.connect, fw.disconnect)
  let ok = nif_uid_async_call(uid, param.ptr, tag)
  #(ok, fw2)
}

pub fn send_uid_async_sequenced(
  fw: Framework,
  uid: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(fw.next_id, fw.calls, fw.notifies, [#(tag, handler), ..fw.asyncs], fw.connect, fw.disconnect)
  let ok = nif_uid_async_sequenced_call(uid, param.ptr, tag)
  #(ok, fw2)
}

/// Sends an asynchronous call addressed by P2P group name.
pub fn send_p2pname_async(
  fw: Framework,
  name: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(fw.next_id, fw.calls, fw.notifies, [#(tag, handler), ..fw.asyncs], fw.connect, fw.disconnect)
  let ok = nif_p2pname_async_call(name, param.ptr, tag)
  #(ok, fw2)
}

pub fn send_p2pname_async_sequenced(
  fw: Framework,
  name: String,
  param: Data,
  tag: Int,
  handler: AsyncHandler,
) -> #(Bool, Framework) {
  let fw2 =
    Framework(fw.next_id, fw.calls, fw.notifies, [#(tag, handler), ..fw.asyncs], fw.connect, fw.disconnect)
  let ok = nif_p2pname_async_sequenced_call(name, param.ptr, tag)
  #(ok, fw2)
}

// -----------------------------------------------------------------------------
// Framework-level operations
// -----------------------------------------------------------------------------

pub fn reset_prepare() -> Nil {
  nif_reset_prepare()
}

pub fn prepare_service(listening_addr: String, physics_addr: String) -> Int {
  nif_prepare_service(listening_addr, physics_addr)
}

pub fn prepare_client(physics_addr: String, app: App) -> Int {
  nif_prepare_client(physics_addr, app.ptr)
}

pub fn prepare_client_no_app(physics_addr: String) -> Int {
  nif_prepare_client(physics_addr, 0)
}

pub fn prepare_done() -> Bool {
  nif_prepare_done()
}

pub fn main_thread_active() -> Bool {
  nif_check_main_thread()
}

pub fn exit_main_thread() -> Nil {
  nif_exit_main_thread()
}

pub fn shutdown() -> Nil {
  nif_shutdown()
}

// -----------------------------------------------------------------------------
// Queries
// -----------------------------------------------------------------------------

pub fn check_app(name: String) -> Bool {
  nif_check_app(name)
}

pub fn check_api(app: String, api: String) -> Bool {
  nif_check_api(app, api)
}

pub fn check_uid(uid: String) -> Bool {
  nif_check_uid(uid)
}

pub fn check_uid_api(uid: String, api: String) -> Bool {
  nif_check_uid_api(uid, api)
}

pub fn check_p2pname(name: String) -> Bool {
  nif_check_p2pname(name)
}

pub fn check_p2pname_api(name: String, api: String) -> Bool {
  nif_check_p2pname_api(name, api)
}

pub fn wait_for_api(app: String, api: String, timeout_ms: Int) -> Bool {
  wait_for_api_loop(app, api, now_ms() + timeout_ms)
}

fn wait_for_api_loop(app: String, api: String, end: Int) -> Bool {
  case check_api(app, api) {
    True -> True
    False ->
      case now_ms() >= end {
        True -> False
        False -> {
          sleep_ms(100)
          wait_for_api_loop(app, api, end)
        }
      }
  }
}

// -----------------------------------------------------------------------------
// Remote invocation
// -----------------------------------------------------------------------------

pub fn call(app_name: String, param: Data, timeout_ms: Int) -> Data {
  let ptr = nif_call(app_name, param.ptr, timeout_ms)
  Data(ptr, param.api, True)
}

pub fn notify(app_name: String, param: Data) -> Nil {
  nif_notify(app_name, param.ptr)
}

pub fn sequenced_notify(app_name: String, param: Data) -> Nil {
  nif_sequenced_notify(app_name, param.ptr)
}

pub fn uid_call(uid: String, param: Data, timeout_ms: Int) -> Data {
  let ptr = nif_uid_call(uid, param.ptr, timeout_ms)
  Data(ptr, param.api, True)
}

pub fn uid_notify(uid: String, param: Data) -> Nil {
  nif_uid_notify(uid, param.ptr)
}

pub fn uid_sequenced_notify(uid: String, param: Data) -> Nil {
  nif_uid_sequenced_notify(uid, param.ptr)
}

pub fn p2pname_call(name: String, param: Data, timeout_ms: Int) -> Data {
  let ptr = nif_p2pname_call(name, param.ptr, timeout_ms)
  Data(ptr, param.api, True)
}

pub fn p2pname_notify(name: String, param: Data) -> Nil {
  nif_p2pname_notify(name, param.ptr)
}

pub fn p2pname_sequenced_notify(name: String, param: Data) -> Nil {
  nif_p2pname_sequenced_notify(name, param.ptr)
}

// -----------------------------------------------------------------------------
// Status
// -----------------------------------------------------------------------------

pub fn status_count() -> Int {
  nif_status_count()
}

pub fn post_status(msg: String) -> Nil {
  nif_post_status(msg)
}

pub fn get_status() -> String {
  nif_get_status()
}