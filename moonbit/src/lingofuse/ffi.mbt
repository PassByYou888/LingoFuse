// FFI declarations for the MoonBit adapter implemented in lf_mbt_stub.c.
// Every function forwards to lf_bridge.c, which in turn loads LingoFuse64.dll.

extern "C" fn lf_mbt_bridge_version() -> String = "lf_mbt_bridge_version"
#borrow(path)
extern "C" fn lf_mbt_load(path : String) -> Int32 = "lf_mbt_load"
extern "C" fn lf_mbt_loaded() -> Int32 = "lf_mbt_loaded"
extern "C" fn lf_mbt_last_error() -> String = "lf_mbt_last_error"
extern "C" fn lf_mbt_version() -> String = "lf_mbt_version"
extern "C" fn lf_mbt_unload() -> Unit = "lf_mbt_unload"
extern "C" fn lf_mbt_now_ms() -> Int64 = "lf_mbt_now_ms"
extern "C" fn lf_mbt_sleep_ms(ms : Int32) -> Unit = "lf_mbt_sleep_ms"

extern "C" fn lf_mbt_poll(timeout_ms : Int32) -> Int64 = "lf_mbt_poll"
extern "C" fn lf_mbt_ev_kind(p : Int64) -> Int32 = "lf_mbt_ev_kind"
extern "C" fn lf_mbt_ev_handler(p : Int64) -> Int32 = "lf_mbt_ev_handler"
extern "C" fn lf_mbt_ev_id(p : Int64) -> Int32 = "lf_mbt_ev_id"
extern "C" fn lf_mbt_ev_status(p : Int64) -> Int32 = "lf_mbt_ev_status"
extern "C" fn lf_mbt_ev_input(p : Int64) -> Int64 = "lf_mbt_ev_input"
extern "C" fn lf_mbt_ev_output(p : Int64) -> Int64 = "lf_mbt_ev_output"
extern "C" fn lf_mbt_ev_payload_size(p : Int64) -> Int64 = "lf_mbt_ev_payload_size"
extern "C" fn lf_mbt_ev_addr(p : Int64) -> String = "lf_mbt_ev_addr"
extern "C" fn lf_mbt_ev_free(p : Int64) -> Unit = "lf_mbt_ev_free"
extern "C" fn lf_mbt_event_reply(event_id : Int32) -> Int32 = "lf_mbt_event_reply"
extern "C" fn lf_mbt_event_release(event_id : Int32) -> Int32 = "lf_mbt_event_release"
extern "C" fn lf_mbt_events_clear() -> Int32 = "lf_mbt_events_clear"

#borrow(api_name)
extern "C" fn lf_mbt_data_create(api_name : String) -> Int64 = "lf_mbt_data_create"
#borrow(api_name)
extern "C" fn lf_mbt_data_create_permanent(api_name : String) -> Int64 = "lf_mbt_data_create_permanent"
extern "C" fn lf_mbt_data_free(h : Int64) -> Unit = "lf_mbt_data_free"
extern "C" fn lf_mbt_data_buffer(h : Int64) -> Int64 = "lf_mbt_data_buffer"
#borrow(data)
extern "C" fn lf_mbt_data_write(h : Int64, data : Bytes) -> Int64 = "lf_mbt_data_write"
extern "C" fn lf_mbt_data_read(h : Int64, size : Int32) -> Bytes = "lf_mbt_data_read"
extern "C" fn lf_mbt_data_pos(h : Int64) -> Int64 = "lf_mbt_data_pos"
extern "C" fn lf_mbt_data_setpos(h : Int64, pos : Int64) -> Unit = "lf_mbt_data_setpos"
extern "C" fn lf_mbt_data_size(h : Int64) -> Int64 = "lf_mbt_data_size"
extern "C" fn lf_mbt_data_setsize(h : Int64, size : Int64) -> Unit = "lf_mbt_data_setsize"
extern "C" fn lf_mbt_data_p2p_uid(h : Int64) -> Bytes = "lf_mbt_data_p2p_uid"
extern "C" fn lf_mbt_data_p2p_name(h : Int64) -> String = "lf_mbt_data_p2p_name"

extern "C" fn lf_mbt_write_i8(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_i8"
extern "C" fn lf_mbt_write_u8(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_u8"
extern "C" fn lf_mbt_write_i16(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_i16"
extern "C" fn lf_mbt_write_u16(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_u16"
extern "C" fn lf_mbt_write_i32(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_i32"
extern "C" fn lf_mbt_write_u32(h : Int64, v : Int32) -> Int32 = "lf_mbt_write_u32"
extern "C" fn lf_mbt_write_i64(h : Int64, v : Int64) -> Int32 = "lf_mbt_write_i64"
extern "C" fn lf_mbt_write_u64(h : Int64, v : Int64) -> Int32 = "lf_mbt_write_u64"
extern "C" fn lf_mbt_write_f32(h : Int64, v : Double) -> Int32 = "lf_mbt_write_f32"
extern "C" fn lf_mbt_write_f64(h : Int64, v : Double) -> Int32 = "lf_mbt_write_f64"
#borrow(v)
extern "C" fn lf_mbt_write_string(h : Int64, v : String) -> Int32 = "lf_mbt_write_string"
#borrow(data)
extern "C" fn lf_mbt_write_bytes_z(h : Int64, data : Bytes) -> Int32 = "lf_mbt_write_bytes_z"
#borrow(uid)
extern "C" fn lf_mbt_write_uid(h : Int64, uid : Bytes) -> Int32 = "lf_mbt_write_uid"

extern "C" fn lf_mbt_last_read_ok() -> Int32 = "lf_mbt_last_read_ok"
extern "C" fn lf_mbt_read_i8(h : Int64) -> Int32 = "lf_mbt_read_i8"
extern "C" fn lf_mbt_read_u8(h : Int64) -> Int32 = "lf_mbt_read_u8"
extern "C" fn lf_mbt_read_i16(h : Int64) -> Int32 = "lf_mbt_read_i16"
extern "C" fn lf_mbt_read_u16(h : Int64) -> Int32 = "lf_mbt_read_u16"
extern "C" fn lf_mbt_read_i32(h : Int64) -> Int32 = "lf_mbt_read_i32"
extern "C" fn lf_mbt_read_u32(h : Int64) -> Int32 = "lf_mbt_read_u32"
extern "C" fn lf_mbt_read_i64(h : Int64) -> Int64 = "lf_mbt_read_i64"
extern "C" fn lf_mbt_read_u64(h : Int64) -> Int64 = "lf_mbt_read_u64"
extern "C" fn lf_mbt_read_f32(h : Int64) -> Double = "lf_mbt_read_f32"
extern "C" fn lf_mbt_read_f64(h : Int64) -> Double = "lf_mbt_read_f64"
extern "C" fn lf_mbt_read_string(h : Int64) -> String = "lf_mbt_read_string"
extern "C" fn lf_mbt_read_bytes_z(h : Int64) -> Bytes = "lf_mbt_read_bytes_z"
extern "C" fn lf_mbt_read_uid(h : Int64) -> Bytes = "lf_mbt_read_uid"

#borrow(name, desc)
extern "C" fn lf_mbt_app_create(name : String, desc : String) -> Int64 = "lf_mbt_app_create"
extern "C" fn lf_mbt_app_free(app : Int64) -> Unit = "lf_mbt_app_free"
extern "C" fn lf_mbt_app_name(app : Int64) -> String = "lf_mbt_app_name"
extern "C" fn lf_mbt_generate_app_name() -> String = "lf_mbt_generate_app_name"
extern "C" fn lf_mbt_bind_app(app : Int64) -> Int32 = "lf_mbt_bind_app"
#borrow(api_name, desc)
extern "C" fn lf_mbt_register_call(app : Int64, handler_id : Int32, api_name : String, desc : String) -> Int32 = "lf_mbt_register_call"
#borrow(api_name, desc)
extern "C" fn lf_mbt_register_notify(app : Int64, handler_id : Int32, api_name : String, desc : String) -> Int32 = "lf_mbt_register_notify"
#borrow(api_name)
extern "C" fn lf_mbt_unregister(app : Int64, api_name : String) -> Int32 = "lf_mbt_unregister"
#borrow(api_name, desc)
extern "C" fn lf_mbt_register_p2p_call(handler_id : Int32, api_name : String, desc : String) -> Int32 = "lf_mbt_register_p2p_call"
#borrow(api_name, desc)
extern "C" fn lf_mbt_register_p2p_notify(handler_id : Int32, api_name : String, desc : String) -> Int32 = "lf_mbt_register_p2p_notify"
#borrow(api_name)
extern "C" fn lf_mbt_unregister_p2p(api_name : String) -> Int32 = "lf_mbt_unregister_p2p"

extern "C" fn lf_mbt_reset_prepare() -> Unit = "lf_mbt_reset_prepare"
#borrow(listening, physics)
extern "C" fn lf_mbt_prepare_service(listening : String, physics : String) -> Int32 = "lf_mbt_prepare_service"
#borrow(physics)
extern "C" fn lf_mbt_prepare_client(physics : String, app : Int64) -> Int32 = "lf_mbt_prepare_client"
extern "C" fn lf_mbt_prepare_done() -> Int32 = "lf_mbt_prepare_done"
extern "C" fn lf_mbt_exit_main_thread() -> Unit = "lf_mbt_exit_main_thread"
extern "C" fn lf_mbt_check_main_thread() -> Int32 = "lf_mbt_check_main_thread"
extern "C" fn lf_mbt_shutdown() -> Unit = "lf_mbt_shutdown"

#borrow(app_name)
extern "C" fn lf_mbt_call(app_name : String, param : Int64, timeout_ms : Int64) -> Int64 = "lf_mbt_call"
#borrow(app_name)
extern "C" fn lf_mbt_async_call(app_name : String, param : Int64, tag : Int32) -> Int32 = "lf_mbt_async_call"
#borrow(app_name)
extern "C" fn lf_mbt_async_sequenced_call(app_name : String, param : Int64, tag : Int32) -> Int32 = "lf_mbt_async_sequenced_call"
#borrow(app_name)
extern "C" fn lf_mbt_notify(app_name : String, param : Int64) -> Unit = "lf_mbt_notify"
#borrow(app_name)
extern "C" fn lf_mbt_sequenced_notify(app_name : String, param : Int64) -> Unit = "lf_mbt_sequenced_notify"
#borrow(uid)
extern "C" fn lf_mbt_uid_call(uid : Bytes, param : Int64, timeout_ms : Int64) -> Int64 = "lf_mbt_uid_call"
#borrow(uid)
extern "C" fn lf_mbt_uid_async_call(uid : Bytes, param : Int64, tag : Int32) -> Int32 = "lf_mbt_uid_async_call"
#borrow(uid)
extern "C" fn lf_mbt_uid_async_sequenced_call(uid : Bytes, param : Int64, tag : Int32) -> Int32 = "lf_mbt_uid_async_sequenced_call"
#borrow(uid)
extern "C" fn lf_mbt_uid_notify(uid : Bytes, param : Int64) -> Unit = "lf_mbt_uid_notify"
#borrow(uid)
extern "C" fn lf_mbt_uid_sequenced_notify(uid : Bytes, param : Int64) -> Unit = "lf_mbt_uid_sequenced_notify"
#borrow(name)
extern "C" fn lf_mbt_p2pname_call(name : String, param : Int64, timeout_ms : Int64) -> Int64 = "lf_mbt_p2pname_call"
#borrow(name)
extern "C" fn lf_mbt_p2pname_async_call(name : String, param : Int64, tag : Int32) -> Int32 = "lf_mbt_p2pname_async_call"
#borrow(name)
extern "C" fn lf_mbt_p2pname_async_sequenced_call(name : String, param : Int64, tag : Int32) -> Int32 = "lf_mbt_p2pname_async_sequenced_call"
#borrow(name)
extern "C" fn lf_mbt_p2pname_notify(name : String, param : Int64) -> Unit = "lf_mbt_p2pname_notify"
#borrow(name)
extern "C" fn lf_mbt_p2pname_sequenced_notify(name : String, param : Int64) -> Unit = "lf_mbt_p2pname_sequenced_notify"

#borrow(name)
extern "C" fn lf_mbt_check_app(name : String) -> Int32 = "lf_mbt_check_app"
#borrow(app, api)
extern "C" fn lf_mbt_check_api(app : String, api : String) -> Int32 = "lf_mbt_check_api"
#borrow(uid)
extern "C" fn lf_mbt_check_uid(uid : Bytes) -> Int32 = "lf_mbt_check_uid"
#borrow(uid, api)
extern "C" fn lf_mbt_check_uid_api(uid : Bytes, api : String) -> Int32 = "lf_mbt_check_uid_api"
#borrow(name)
extern "C" fn lf_mbt_check_p2pname(name : String) -> Int32 = "lf_mbt_check_p2pname"
#borrow(name, api)
extern "C" fn lf_mbt_check_p2pname_api(name : String, api : String) -> Int32 = "lf_mbt_check_p2pname_api"
#borrow(option, value)
extern "C" fn lf_mbt_set_option(option : String, value : String) -> Unit = "lf_mbt_set_option"
#borrow(option)
extern "C" fn lf_mbt_get_option(option : String) -> String = "lf_mbt_get_option"
extern "C" fn lf_mbt_status_count() -> Int32 = "lf_mbt_status_count"
extern "C" fn lf_mbt_get_status() -> String = "lf_mbt_get_status"
#borrow(msg)
extern "C" fn lf_mbt_post_status(msg : String) -> Unit = "lf_mbt_post_status"
extern "C" fn lf_mbt_set_network_event(enable : Int32) -> Unit = "lf_mbt_set_network_event"
