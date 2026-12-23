// =============================================================================
// lingofuse.c3 -- C3 binding for LingoFuse (over lf_bridge.dll / lf_bridge.lib)
// =============================================================================
module lingofuse;

extern fn char* lfx_version();
extern fn char* lfx_last_error();
extern fn int lfx_load(char* path);
extern fn int lfx_loaded();
extern fn void lfx_unload();
extern fn void lfx_free(void* p);
extern fn long lfx_now_ms();
extern fn void lfx_sleep_ms(int ms);
extern fn int lfx_events_clear();
extern fn int lfx_event_reply(int event_id);
extern fn int lfx_event_release(int event_id);

extern fn void* lfx_data_create(char* method);
extern fn void* lfx_data_create_permanent(char* method);
extern fn void lfx_data_free(void* h);
extern fn long lfx_data_pos(void* h);
extern fn void lfx_data_setpos(void* h, long pos);
extern fn long lfx_data_size(void* h);
extern fn void lfx_data_setsize(void* h, long size);
extern fn int lfx_data_p2p_uid(void* h, char* out32);
extern fn int lfx_data_p2p_name(void* h, char* buf, int cap);

extern fn int lfx_write_i8(void* h, int v);
extern fn int lfx_write_u8(void* h, uint v);
extern fn int lfx_write_i16(void* h, int v);
extern fn int lfx_write_u16(void* h, uint v);
extern fn int lfx_write_i32(void* h, int v);
extern fn int lfx_write_u32(void* h, uint v);
extern fn int lfx_write_i64(void* h, long v);
extern fn int lfx_write_u64(void* h, ulong v);
extern fn int lfx_write_f32(void* h, float v);
extern fn int lfx_write_f64(void* h, double v);
extern fn int lfx_write_string(void* h, char* v);
extern fn int lfx_write_bytes_z(void* h, void* data, int len);
extern fn int lfx_write_uid(void* h, char* uid);
extern fn int lfx_read_i8(void* h, int* v);
extern fn int lfx_read_u8(void* h, uint* v);
extern fn int lfx_read_i16(void* h, int* v);
extern fn int lfx_read_u16(void* h, uint* v);
extern fn int lfx_read_i32(void* h, int* v);
extern fn int lfx_read_u32(void* h, uint* v);
extern fn int lfx_read_i64(void* h, long* v);
extern fn int lfx_read_u64(void* h, ulong* v);
extern fn int lfx_read_f32(void* h, float* v);
extern fn int lfx_read_f64(void* h, double* v);
extern fn char* lfx_read_string_alloc(void* h);
extern fn long lfx_read_bytes_z(void* h, void* buf, int cap);
extern fn int lfx_read_uid(void* h, char* out32);

extern fn void* lfx_app_create(char* name, char* desc);
extern fn void lfx_app_free(void* app);
extern fn int lfx_app_name(void* app, char* buf, int cap);
extern fn int lfx_generate_app_name(char* buf, int cap);
extern fn int lfx_register_call(void* app, int id, char* method, char* desc);
extern fn int lfx_register_notify(void* app, int id, char* method, char* desc);
extern fn int lfx_unregister(void* app, char* method);
extern fn int lfx_register_p2p_call(int id, char* method, char* desc);
extern fn int lfx_register_p2p_notify(int id, char* method, char* desc);
extern fn int lfx_unregister_p2p(char* method);
extern fn int lfx_check_app(char* name);
extern fn int lfx_check_api(char* app, char* api);
extern fn int lfx_check_uid(char* uid);
extern fn int lfx_check_p2pname(char* name);
extern fn void lfx_set_option(char* name, char* value);
extern fn int lfx_get_option(char* name, char* buf, int cap);
extern fn int lfx_status_count();
extern fn int lfx_get_status(char* buf, int cap);
extern fn void lfx_post_status(char* status);
extern fn void lfx_set_network_event(int enable);
extern fn void lfx_shutdown();

extern fn int strcmp(char* a, char* b);
extern fn int sprintf(char* buf, char* fmt, ...);
extern fn char* strncpy(char* dst, char* src, usz n);
extern fn void* memset(void* dst, int c, usz n);
extern fn usz strlen(char* s);

// --- DataHandle -------------------------------------------------------------
struct DataHandle
{
    void* raw;
    bool owned;
    String method;
}

fn DataHandle new_data_handle(String method)
{
    return { lfx_data_create(method.ptr), true, method };
}

fn DataHandle new_data_handle_permanent(String method)
{
    return { lfx_data_create_permanent(method.ptr), true, method };
}

fn void DataHandle.close(&self)
{
    if (self.owned && self.raw)
    {
        lfx_data_free(self.raw);
        self.raw = null;
    }
}

fn long DataHandle.size(&self) => lfx_data_size(self.raw);
fn long DataHandle.pos(&self) => lfx_data_pos(self.raw);
fn void DataHandle.set_pos(&self, long p) => lfx_data_setpos(self.raw, p);
fn void DataHandle.set_size(&self, long n) => lfx_data_setsize(self.raw, n);

fn bool DataHandle.write_i8(&self, int v) => lfx_write_i8(self.raw, v) != 0;
fn bool DataHandle.write_u8(&self, uint v) => lfx_write_u8(self.raw, v) != 0;
fn bool DataHandle.write_i16(&self, int v) => lfx_write_i16(self.raw, v) != 0;
fn bool DataHandle.write_u16(&self, uint v) => lfx_write_u16(self.raw, v) != 0;
fn bool DataHandle.write_i32(&self, int v) => lfx_write_i32(self.raw, v) != 0;
fn bool DataHandle.write_u32(&self, uint v) => lfx_write_u32(self.raw, v) != 0;
fn bool DataHandle.write_i64(&self, long v) => lfx_write_i64(self.raw, v) != 0;
fn bool DataHandle.write_u64(&self, ulong v) => lfx_write_u64(self.raw, v) != 0;
fn bool DataHandle.write_f32(&self, float v) => lfx_write_f32(self.raw, v) != 0;
fn bool DataHandle.write_f64(&self, double v) => lfx_write_f64(self.raw, v) != 0;
fn bool DataHandle.write_string(&self, String v) => lfx_write_string(self.raw, v.ptr) != 0;
fn bool DataHandle.write_bytes_z(&self, char* data, int len) => lfx_write_bytes_z(self.raw, data, len) != 0;
fn bool DataHandle.write_uid(&self, char* uid) => lfx_write_uid(self.raw, uid) != 0;

fn int DataHandle.read_i8(&self) { int v; lfx_read_i8(self.raw, &v); return v; }
fn uint DataHandle.read_u8(&self) { uint v; lfx_read_u8(self.raw, &v); return v; }
fn int DataHandle.read_i16(&self) { int v; lfx_read_i16(self.raw, &v); return v; }
fn uint DataHandle.read_u16(&self) { uint v; lfx_read_u16(self.raw, &v); return v; }
fn int DataHandle.read_i32(&self) { int v; lfx_read_i32(self.raw, &v); return v; }
fn uint DataHandle.read_u32(&self) { uint v; lfx_read_u32(self.raw, &v); return v; }
fn long DataHandle.read_i64(&self) { long v; lfx_read_i64(self.raw, &v); return v; }
fn ulong DataHandle.read_u64(&self) { ulong v; lfx_read_u64(self.raw, &v); return v; }
fn float DataHandle.read_f32(&self) { float v; lfx_read_f32(self.raw, &v); return v; }
fn double DataHandle.read_f64(&self) { double v; lfx_read_f64(self.raw, &v); return v; }
fn char* DataHandle.read_string(&self) => lfx_read_string_alloc(self.raw);
fn char* DataHandle.read_uid(&self, char* out32) { lfx_read_uid(self.raw, out32); return out32; }
fn void DataHandle.p2p_uid(&self, char* out32) => lfx_data_p2p_uid(self.raw, out32);
fn void DataHandle.p2p_name(&self, char* buf, int cap) => lfx_data_p2p_name(self.raw, buf, cap);

// --- AppHandle --------------------------------------------------------------
struct AppHandle
{
    void* raw;
}

fn AppHandle new_app(String name, String desc)
{
    return { lfx_app_create(name.ptr, desc.ptr) };
}

fn void AppHandle.close(&self)
{
    if (self.raw) { lfx_app_free(self.raw); self.raw = null; }
}

fn void AppHandle.name_from_lib(&self, char* buf, int cap) => lfx_app_name(self.raw, buf, cap);

// --- options / queries ------------------------------------------------------
fn bool load_runtime(String path) => lfx_load(path.ptr) != 0;
fn char* bridge_version() => lfx_version();
fn bool is_loaded() => lfx_loaded() != 0;
fn char* last_error() => lfx_last_error();
fn void shutdown()
{
    lfx_events_clear();
    lfx_shutdown();
}
fn void set_quiet(bool flag) => lfx_set_option("Quiet", flag ? "true" : "false");
fn void set_overlap_connection(bool flag) => lfx_set_option("Overlap_Connection", flag ? "true" : "false");
fn void set_wait_connection_timeout(int ms)
{
    char[32] buf;
    sprintf((char*)&buf, "%d", ms);
    lfx_set_option("Wait_Connection_Timeout", (char*)&buf);
}
fn void set_p2p_name(String name) => lfx_set_option("LF_P2P_name", name.ptr);
fn void get_option(char* name, char* buf, int cap) => lfx_get_option(name, buf, cap);
fn bool get_bool_option(char* name)
{
    char[64] buf;
    memset((char*)&buf, 0, 64);
    lfx_get_option(name, (char*)&buf, 64);
    char c = buf[0];
    return c == 't' || c == 'T' || c == '1';
}
fn bool check_app(String name) => lfx_check_app(name.ptr) != 0;
fn bool check_api(String app, String apiName) => lfx_check_api(app.ptr, apiName.ptr) != 0;
fn bool check_uid(char* uid) => lfx_check_uid(uid) != 0;
fn bool wait_for_api(String app, String apiName, int timeout, int step)
{
    int waited = 0;
    while (true)
    {
        if (lfx_check_api(app.ptr, apiName.ptr) != 0) return true;
        if (waited >= timeout) return false;
        lfx_sleep_ms(step);
        waited += step;
    }
}