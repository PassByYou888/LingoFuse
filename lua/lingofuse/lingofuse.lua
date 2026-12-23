-- -----------------------------------------------------------------------------
-- lingofuse.lua -- LuaJIT FFI binding for LingoFuse.
--
-- Talks to LingoFuse64.dll through the flat C bridge (`lf_bridge.c`, compiled
-- by build.ps1 to `lf_bridge.dll`).  The bridge DLL is located through the
-- LF_BRIDGE environment variable or next to this file.
--
-- Mirrors the other first-party bindings: typed little-endian wire helpers,
-- AppHandle / registration, a cooperative event pump and local_call/local_notify
-- for in-process self tests.  Do not call blocking framework functions
-- (call/notify/prepare_done/shutdown) from inside a handler.
-- -----------------------------------------------------------------------------
local ffi = require("ffi")

ffi.cdef[[
typedef struct lfx_event {
    int32_t  kind;
    int32_t  handler;
    int32_t  event_id;
    int32_t  status;
    void*    input;
    void*    output;
    int64_t  payload_size;
    char     addr[256];
} lfx_event;

int         lfx_load(const char* path_or_dir);
int         lfx_loaded(void);
const char* lfx_last_error(void);
const char* lfx_version(void);
void        lfx_unload(void);
void        lfx_free(void* p);
int64_t     lfx_now_ms(void);
void        lfx_sleep_ms(int32_t ms);

int  lfx_poll(lfx_event* out, int32_t timeout_ms);
int  lfx_event_reply(int32_t event_id);
int  lfx_event_release(int32_t event_id);
int  lfx_events_clear(void);

void*    lfx_data_create(const char* method_name);
void*    lfx_data_create_permanent(const char* method_name);
void     lfx_data_free(void* hnd);
void*    lfx_data_buffer(void* hnd);
int64_t  lfx_data_write(void* hnd, const void* buf, int64_t size);
int64_t  lfx_data_read(void* hnd, void* buf, int64_t size);
int64_t  lfx_data_pos(void* hnd);
void     lfx_data_setpos(void* hnd, int64_t pos);
int64_t  lfx_data_size(void* hnd);
void     lfx_data_setsize(void* hnd, int64_t size);
int      lfx_data_p2p_uid(void* hnd, uint8_t* out32);
int      lfx_data_p2p_name(void* hnd, char* buf, int32_t cap);

int lfx_write_i8(void* h, int32_t value);
int lfx_write_u8(void* h, uint32_t value);
int lfx_write_i16(void* h, int32_t value);
int lfx_write_u16(void* h, uint32_t value);
int lfx_write_i32(void* h, int32_t value);
int lfx_write_u32(void* h, uint32_t value);
int lfx_write_i64(void* h, int64_t value);
int lfx_write_u64(void* h, uint64_t value);
int lfx_write_f32(void* h, float value);
int lfx_write_f64(void* h, double value);
int lfx_write_string(void* h, const char* value);
int lfx_write_bytes_z(void* h, const void* data, int32_t len);
int lfx_write_uid(void* h, const uint8_t* uid32);

int lfx_read_i8(void* h, int32_t* out);
int lfx_read_u8(void* h, uint32_t* out);
int lfx_read_i16(void* h, int32_t* out);
int lfx_read_u16(void* h, uint32_t* out);
int lfx_read_i32(void* h, int32_t* out);
int lfx_read_u32(void* h, uint32_t* out);
int lfx_read_i64(void* h, int64_t* out);
int lfx_read_u64(void* h, uint64_t* out);
int lfx_read_f32(void* h, float* out);
int lfx_read_f64(void* h, double* out);
int64_t lfx_read_bytes_z(void* h, void* buf, int32_t cap);
int lfx_read_uid(void* h, uint8_t* out32);
char* lfx_read_string_alloc(void* h);

void*   lfx_app_create(const char* app_name, const char* desc);
void    lfx_app_free(void* app);
int32_t lfx_app_name(void* app, char* buf, int32_t cap);
int32_t lfx_generate_app_name(char* buf, int32_t cap);
int     lfx_bind_app(void* app);
int lfx_register_call(void* app, int32_t handler_id, const char* method, const char* desc);
int lfx_register_notify(void* app, int32_t handler_id, const char* method, const char* desc);
int lfx_unregister(void* app, const char* method);
int lfx_register_p2p_call(int32_t handler_id, const char* method, const char* desc);
int lfx_register_p2p_notify(int32_t handler_id, const char* method, const char* desc);
int lfx_unregister_p2p(const char* method);

void lfx_reset_prepare(void);
int  lfx_prepare_service(const char* listening_addr, const char* physics_addr);
int  lfx_prepare_client(const char* physics_addr, void* app);
int  lfx_prepare_done(void);
void lfx_exit_main_thread(void);
int  lfx_check_main_thread(void);
void lfx_shutdown(void);

void* lfx_call(const char* app_name, void* param, uint64_t timeout_ms);
int   lfx_async_call(const char* app_name, void* param, int32_t tag);
int   lfx_async_sequenced_call(const char* app_name, void* param, int32_t tag);
void  lfx_notify(const char* app_name, void* param);
void  lfx_sequenced_notify(const char* app_name, void* param);
void* lfx_uid_call(const uint8_t* uid32, void* param, uint64_t timeout_ms);
int   lfx_uid_async_call(const uint8_t* uid32, void* param, int32_t tag);
int   lfx_uid_async_sequenced_call(const uint8_t* uid32, void* param, int32_t tag);
void  lfx_uid_notify(const uint8_t* uid32, void* param);
void  lfx_uid_sequenced_notify(const uint8_t* uid32, void* param);
void* lfx_p2pname_call(const char* p2p_name, void* param, uint64_t timeout_ms);
int   lfx_p2pname_async_call(const char* p2p_name, void* param, int32_t tag);
int   lfx_p2pname_async_sequenced_call(const char* p2p_name, void* param, int32_t tag);
void  lfx_p2pname_notify(const char* p2p_name, void* param);
void  lfx_p2pname_sequenced_notify(const char* p2p_name, void* param);

int lfx_check_app(const char* app_name);
int lfx_check_api(const char* app_name, const char* api_name);
int lfx_check_uid(const uint8_t* uid32);
int lfx_check_uid_api(const uint8_t* uid32, const char* api_name);
int lfx_check_p2pname(const char* p2p_name);
int lfx_check_p2pname_api(const char* p2p_name, const char* api_name);

void    lfx_set_option(const char* option, const char* value);
int32_t lfx_get_option(const char* option, char* buf, int32_t cap);
int     lfx_status_count(void);
int32_t lfx_get_status(char* buf, int32_t cap);
void    lfx_post_status(const char* status);
void    lfx_set_network_event(int enable);
]]

local function script_dir()
    local src = debug.getinfo(1, "S").source
    if src:sub(1, 1) == "@" then src = src:sub(2) end
    return src:match("^(.*)[/\\][^/\\]*$") or "."
end

local bridge_path = os.getenv("LF_BRIDGE") or (script_dir() .. "\\lf_bridge.dll")
local B = ffi.load(bridge_path)

local M = {}
M.B = B
M.EV_CALL, M.EV_NOTIFY, M.EV_ASYNC, M.EV_CONNECT, M.EV_DISCONNECT = 1, 2, 3, 4, 5

local function cstr(p)
    if p == nil then return "" end
    return ffi.string(p)
end

function M.bridge_version() return cstr(B.lfx_version()) end
function M.last_error() return cstr(B.lfx_last_error()) end
function M.load_runtime(path_or_dir) return B.lfx_load(path_or_dir) == 1 end
function M.is_loaded() return B.lfx_loaded() == 1 end
function M.unload_runtime() B.lfx_events_clear(); B.lfx_unload() end
function M.now_ms() return tonumber(B.lfx_now_ms()) end
function M.sleep_ms(ms) B.lfx_sleep_ms(ms) end

-- ---- options ----------------------------------------------------------------
function M.set_option(name, value) B.lfx_set_option(name, value) end
function M.get_option(name)
    local buf = ffi.new("char[1024]")
    B.lfx_get_option(name, buf, 1024)
    return ffi.string(buf)
end
function M.set_bool_option(name, v) M.set_option(name, v and "1" or "0") end
function M.get_bool_option(name)
    local v = M.get_option(name)
    return #v > 0 and v ~= "0" and v:lower() ~= "false"
end
function M.set_password(v) M.set_option("password", v) end
function M.set_quiet(v) M.set_bool_option("Quiet", v) end
function M.set_overlap_connection(v) M.set_bool_option("Overlap_Connection", v) end
function M.set_wait_connection_ready_ok(v) M.set_bool_option("Wait_Connection_ReadyOk", v) end
function M.set_wait_connection_timeout(ms) M.set_option("Wait_Connection_Timeout", tostring(ms)) end
function M.set_p2p_name(v) M.set_option("LF_P2P_name", v) end
function M.apply_standard_client_profile(wait_ready, timeout_ms)
    M.set_quiet(true); M.set_overlap_connection(true)
    M.set_wait_connection_ready_ok(wait_ready); M.set_wait_connection_timeout(timeout_ms)
end

-- ---- DataHandle --------------------------------------------------------------
local DataHandle = {}
DataHandle.__index = DataHandle
M.DataHandle = DataHandle

local function new_data(api, raw, owned)
    return setmetatable({ raw = raw, api = api, owned = owned }, DataHandle)
end
function M.new_data_handle(api) return new_data(api, B.lfx_data_create(api), true) end
function M.new_data_handle_permanent(api) return new_data(api, B.lfx_data_create_permanent(api), true) end
function M.wrap_borrowed(raw, api) return new_data(api, raw, false) end

function DataHandle:is_nil() return self.raw == nil end
function DataHandle:size() return tonumber(B.lfx_data_size(self.raw)) end
function DataHandle:pos() return tonumber(B.lfx_data_pos(self.raw)) end
function DataHandle:set_pos(p) B.lfx_data_setpos(self.raw, p) end
function DataHandle:set_size(n) B.lfx_data_setsize(self.raw, n) end
function DataHandle:rewind() self:set_pos(0) end
function DataHandle:buffer() return B.lfx_data_buffer(self.raw) end
function DataHandle:close() if self.owned and self.raw ~= nil then B.lfx_data_free(self.raw) end end

function DataHandle:write_i8(v) return B.lfx_write_i8(self.raw, v) == 1 end
function DataHandle:write_u8(v) return B.lfx_write_u8(self.raw, v) == 1 end
function DataHandle:write_i16(v) return B.lfx_write_i16(self.raw, v) == 1 end
function DataHandle:write_u16(v) return B.lfx_write_u16(self.raw, v) == 1 end
function DataHandle:write_i32(v) return B.lfx_write_i32(self.raw, v) == 1 end
function DataHandle:write_u32(v) return B.lfx_write_u32(self.raw, v) == 1 end
function DataHandle:write_i64(v) return B.lfx_write_i64(self.raw, v) == 1 end
function DataHandle:write_u64(v) return B.lfx_write_u64(self.raw, v) == 1 end
function DataHandle:write_f32(v) return B.lfx_write_f32(self.raw, v) == 1 end
function DataHandle:write_f64(v) return B.lfx_write_f64(self.raw, v) == 1 end
function DataHandle:write_string(v) return B.lfx_write_string(self.raw, v) == 1 end
function DataHandle:write_bytes_z(data)
    if type(data) == "table" then
        local buf = ffi.new("uint8_t[?]", #data)
        for i = 1, #data do buf[i - 1] = data[i] end
        return B.lfx_write_bytes_z(self.raw, buf, #data) == 1
    end
    return B.lfx_write_bytes_z(self.raw, data, #data) == 1
end
function DataHandle:write_buffer(data, len)
    if data == nil then return false end
    local n = len or #data
    if n <= 0 then return true end
    return tonumber(B.lfx_data_write(self.raw, data, n)) == n
end
function DataHandle:write_uid(uid)
    if type(uid) ~= "string" or #uid < 32 then return false end
    local buf = ffi.new("uint8_t[32]")
    ffi.copy(buf, uid, 32)
    return B.lfx_write_uid(self.raw, buf) == 1
end

local function make_i32_reader(fn)
    return function(self) local o = ffi.new("int32_t[1]"); fn(self.raw, o); return tonumber(o[0]) end
end
local function make_u32_reader(fn)
    return function(self) local o = ffi.new("uint32_t[1]"); fn(self.raw, o); return tonumber(o[0]) end
end
DataHandle.read_i8 = make_i32_reader(B.lfx_read_i8)
DataHandle.read_i16 = make_i32_reader(B.lfx_read_i16)
DataHandle.read_i32 = make_i32_reader(B.lfx_read_i32)
DataHandle.read_u8 = make_u32_reader(B.lfx_read_u8)
DataHandle.read_u16 = make_u32_reader(B.lfx_read_u16)
DataHandle.read_u32 = make_u32_reader(B.lfx_read_u32)
function DataHandle:read_i64() local o = ffi.new("int64_t[1]"); B.lfx_read_i64(self.raw, o); return tonumber(o[0]) end
function DataHandle:read_u64() local o = ffi.new("uint64_t[1]"); B.lfx_read_u64(self.raw, o); return tonumber(o[0]) end
function DataHandle:read_f32() local o = ffi.new("float[1]"); B.lfx_read_f32(self.raw, o); return tonumber(o[0]) end
function DataHandle:read_f64() local o = ffi.new("double[1]"); B.lfx_read_f64(self.raw, o); return tonumber(o[0]) end
function DataHandle:read_string()
    local p = B.lfx_read_string_alloc(self.raw)
    if p == nil then return "" end
    local s = ffi.string(p)
    B.lfx_free(p)
    return s
end
function DataHandle:read_bytes_z()
    local rem = self:size() - self:pos()
    if rem <= 0 then return "" end
    local buf = ffi.new("uint8_t[?]", rem)
    local n = tonumber(B.lfx_read_bytes_z(self.raw, buf, rem))
    if n <= 0 then return "" end
    return ffi.string(buf, n)
end
function DataHandle:read_buffer(len)
    if len == nil or len <= 0 then return "" end
    local buf = ffi.new("uint8_t[?]", len)
    local n = tonumber(B.lfx_data_read(self.raw, buf, len))
    if n <= 0 then return "" end
    return ffi.string(buf, n)
end
function DataHandle:read_uid()
    local buf = ffi.new("uint8_t[32]")
    B.lfx_read_uid(self.raw, buf)
    return ffi.string(buf, 32)
end
function DataHandle:p2p_uid()
    local buf = ffi.new("uint8_t[32]")
    B.lfx_data_p2p_uid(self.raw, buf)
    return ffi.string(buf, 32)
end
function DataHandle:p2p_name()
    local buf = ffi.new("char[512]")
    B.lfx_data_p2p_name(self.raw, buf, 512)
    return ffi.string(buf)
end

-- ---- AppHandle ---------------------------------------------------------------
local AppHandle = {}
AppHandle.__index = AppHandle
M.AppHandle = AppHandle
local function new_app(raw, name) return setmetatable({ raw = raw, name = name }, AppHandle) end
function AppHandle:name_from_lib()
    local buf = ffi.new("char[512]")
    B.lfx_app_name(self.raw, buf, 512)
    return ffi.string(buf)
end
function AppHandle:bind_to_clients() return B.lfx_bind_app(self.raw) end
function AppHandle:close() if self.raw ~= nil then B.lfx_app_free(self.raw) end end

-- ---- Framework ---------------------------------------------------------------
local Framework = {}
Framework.__index = Framework
M.Framework = Framework
function M.new_framework()
    return setmetatable({
        call_handlers = {}, notify_handlers = {}, async_handlers = {},
        call_by_name = {}, notify_by_name = {}, next_handler_id = 1,
        on_connect = nil, on_disconnect = nil,
    }, Framework)
end
function Framework:alloc_handler_id()
    local id = self.next_handler_id
    self.next_handler_id = id + 1
    return id
end
function Framework:new_app(name, desc)
    return new_app(B.lfx_app_create(name, desc), name)
end
function Framework:register_call(app, method, desc, handler)
    local id = self:alloc_handler_id()
    if B.lfx_register_call(app.raw, id, method, desc) ~= 1 then return false end
    self.call_handlers[id] = handler
    self.call_by_name[method:lower()] = id
    return true
end
function Framework:register_notify(app, method, desc, handler)
    local id = self:alloc_handler_id()
    if B.lfx_register_notify(app.raw, id, method, desc) ~= 1 then return false end
    self.notify_handlers[id] = handler
    self.notify_by_name[method:lower()] = id
    return true
end
function Framework:register_p2p_call(method, desc, handler)
    local id = self:alloc_handler_id()
    if B.lfx_register_p2p_call(id, method, desc) ~= 1 then return false end
    self.call_handlers[id] = handler
    return true
end
function Framework:register_p2p_notify(method, desc, handler)
    local id = self:alloc_handler_id()
    if B.lfx_register_p2p_notify(id, method, desc) ~= 1 then return false end
    self.notify_handlers[id] = handler
    return true
end
function Framework:unregister(app, method) return B.lfx_unregister(app.raw, method) == 1 end
function Framework:unregister_p2p(method) return B.lfx_unregister_p2p(method) == 1 end
function Framework:set_network_handlers(on_connect, on_disconnect)
    self.on_connect = on_connect; self.on_disconnect = on_disconnect
    B.lfx_set_network_event(1)
end
function Framework:local_call(app, param)
    local out = M.new_data_handle(param.api)
    local id = self.call_by_name[param.api:lower()]
    if id and self.call_handlers[id] then
        self.call_handlers[id](param, M.wrap_borrowed(out.raw, param.api))
        out:set_pos(0)
    end
    return out
end
function Framework:local_notify(app, param)
    local id = self.notify_by_name[param.api:lower()]
    if id and self.notify_handlers[id] then self.notify_handlers[id](param) end
end
function Framework:pump_once(timeout_ms)
    local ev = ffi.new("lfx_event")
    if B.lfx_poll(ev, timeout_ms or 0) ~= 1 then return false end
    local kind, hid = ev.kind, ev.handler
    if kind == 1 then
        local h = self.call_handlers[hid]
        if h then h(M.wrap_borrowed(ev.input, ""), M.wrap_borrowed(ev.output, "")) end
        B.lfx_event_reply(ev.event_id)
    elseif kind == 2 then
        local h = self.notify_handlers[hid]
        if h then h(M.wrap_borrowed(ev.input, "")) end
        B.lfx_event_release(ev.event_id)
    elseif kind == 3 then
        local h = self.async_handlers[hid]
        if h then
            if ev.status ~= 0 then h(hid, M.wrap_borrowed(ev.input, "")) else h(hid, M.wrap_borrowed(nil, "")) end
        end
        B.lfx_event_release(ev.event_id)
    elseif kind == 4 or kind == 5 then
        local addr = ffi.string(ev.addr)
        local h = (kind == 4) and self.on_connect or self.on_disconnect
        if h then h(addr) end
        B.lfx_event_release(ev.event_id)
    else
        B.lfx_event_release(ev.event_id)
    end
    return true
end
function Framework:pump_for(seconds)
    local end_at = M.now_ms() + math.floor(seconds * 1000)
    while M.now_ms() < end_at do self:pump_once(50) end
end
function Framework:pump_until(timeout_ms, pred)
    local end_at = M.now_ms() + timeout_ms
    while true do
        if pred() then return true end
        if M.now_ms() >= end_at then return pred() end
        self:pump_once(50)
    end
end
function Framework:send_async(app_name, param, tag, handler)
    self.async_handlers[tag] = handler
    return B.lfx_async_call(app_name, param.raw, tag)
end
function Framework:send_async_sequenced(app_name, param, tag, handler)
    self.async_handlers[tag] = handler
    return B.lfx_async_sequenced_call(app_name, param.raw, tag)
end
function Framework:send_uid_async(uid, param, tag, handler)
    local buf = ffi.new("uint8_t[32]"); ffi.copy(buf, uid, 32)
    self.async_handlers[tag] = handler
    return B.lfx_uid_async_call(buf, param.raw, tag)
end
function Framework:send_p2pname_async(name, param, tag, handler)
    self.async_handlers[tag] = handler
    return B.lfx_p2pname_async_call(name, param.raw, tag)
end

-- ---- framework-level operations ------------------------------------------------
function M.reset_prepare() B.lfx_reset_prepare() end
function M.prepare_service(listen, physics) return B.lfx_prepare_service(listen, physics) end
function M.prepare_client(physics, app) return B.lfx_prepare_client(physics, app.raw) end
function M.prepare_client_no_app(physics) return B.lfx_prepare_client(physics, nil) end
function M.prepare_done() return B.lfx_prepare_done() == 1 end
function M.main_thread_active() return B.lfx_check_main_thread() == 1 end
function M.exit_main_thread() B.lfx_exit_main_thread() end
function M.shutdown() B.lfx_shutdown() end
function M.generate_app_name()
    local buf = ffi.new("char[512]"); B.lfx_generate_app_name(buf, 512); return ffi.string(buf)
end
function M.check_app(name) return B.lfx_check_app(name) == 1 end
function M.check_api(app, api) return B.lfx_check_api(app, api) == 1 end
function M.check_uid(uid)
    local buf = ffi.new("uint8_t[32]"); ffi.copy(buf, uid, math.min(#uid, 32))
    return B.lfx_check_uid(buf) == 1
end
function M.check_uid_api(uid, api)
    local buf = ffi.new("uint8_t[32]"); ffi.copy(buf, uid, math.min(#uid, 32))
    return B.lfx_check_uid_api(buf, api) == 1
end
function M.check_p2pname(name) return B.lfx_check_p2pname(name) == 1 end
function M.check_p2pname_api(name, api) return B.lfx_check_p2pname_api(name, api) == 1 end
function M.wait_for_api(app, api, timeout_ms)
    local end_at = M.now_ms() + timeout_ms
    while true do
        if M.check_api(app, api) then return true end
        if M.now_ms() >= end_at then return false end
        M.sleep_ms(100)
    end
end
function M.call(app_name, param, timeout_ms)
    return new_data(param.api, B.lfx_call(app_name, param.raw, timeout_ms), true)
end
function M.notify(app_name, param) B.lfx_notify(app_name, param.raw) end
function M.sequenced_notify(app_name, param) B.lfx_sequenced_notify(app_name, param.raw) end
function M.uid_call(uid, param, timeout_ms)
    local buf = ffi.new("uint8_t[32]"); ffi.copy(buf, uid, 32)
    return new_data(param.api, B.lfx_uid_call(buf, param.raw, timeout_ms), true)
end
function M.uid_notify(uid, param)
    local buf = ffi.new("uint8_t[32]"); ffi.copy(buf, uid, 32); B.lfx_uid_notify(buf, param.raw)
end
function M.p2pname_call(name, param, timeout_ms)
    return new_data(param.api, B.lfx_p2pname_call(name, param.raw, timeout_ms), true)
end
function M.p2pname_notify(name, param) B.lfx_p2pname_notify(name, param.raw) end
function M.status_count() return B.lfx_status_count() end
function M.post_status(msg) B.lfx_post_status(msg) end
function M.get_status()
    local buf = ffi.new("char[1024]"); B.lfx_get_status(buf, 1024); return ffi.string(buf)
end

return M