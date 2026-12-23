// -----------------------------------------------------------------------------
// lingofuse.d -- D binding for LingoFuse.
//
// Links against lf_bridge.lib (an import library generated from lf_bridge.c by
// build.ps1); lf_bridge.dll ships next to the application.  Mirrors the V
// binding: DataHandle, AppHandle, Framework event pump, wire helpers.
//
// Do NOT call blocking framework functions (call/notify/prepare_done/shutdown)
// from inside a handler: they are not reentrant.  Use localCall/localNotify.
// -----------------------------------------------------------------------------
module lingofuse;

import core.stdc.stdint;
import core.stdc.string : strlen;
import std.string : toStringz;

extern (C) nothrow @nogc {
    int lfx_load(const(char)* path_or_dir);
    int lfx_loaded();
    const(char)* lfx_last_error();
    const(char)* lfx_version();
    void lfx_free(void* p);
    void lfx_unload();
    long lfx_now_ms();
    void lfx_sleep_ms(int ms);

    int lfx_poll(void* ev, int timeout_ms);
    int lfx_event_reply(int event_id);
    int lfx_event_release(int event_id);
    int lfx_events_clear();

    void* lfx_data_create(const(char)* name);
    void* lfx_data_create_permanent(const(char)* name);
    void lfx_data_free(void* h);
    void* lfx_data_buffer(void* h);
long lfx_data_write(void* h, const(void)* buf, long size);
long lfx_data_read(void* h, void* buf, long size);
    long lfx_data_pos(void* h);
    void lfx_data_setpos(void* h, long pos);
    long lfx_data_size(void* h);
    void lfx_data_setsize(void* h, long size);
    int lfx_data_p2p_uid(void* h, ubyte* out32);
    int lfx_data_p2p_name(void* h, char* buf, int cap);

    int lfx_write_i8(void* h, int v);
    int lfx_write_u8(void* h, uint v);
    int lfx_write_i16(void* h, int v);
    int lfx_write_u16(void* h, uint v);
    int lfx_write_i32(void* h, int v);
    int lfx_write_u32(void* h, uint v);
    int lfx_write_i64(void* h, long v);
    int lfx_write_u64(void* h, ulong v);
    int lfx_write_f32(void* h, float v);
    int lfx_write_f64(void* h, double v);
    int lfx_write_string(void* h, const(char)* v);
    int lfx_write_bytes_z(void* h, const(void)* data, int len);
    int lfx_write_uid(void* h, const(ubyte)* uid32);

    int lfx_read_i8(void* h, int* o);
    int lfx_read_u8(void* h, uint* o);
    int lfx_read_i16(void* h, int* o);
    int lfx_read_u16(void* h, uint* o);
    int lfx_read_i32(void* h, int* o);
    int lfx_read_u32(void* h, uint* o);
    int lfx_read_i64(void* h, long* o);
    int lfx_read_u64(void* h, ulong* o);
    int lfx_read_f32(void* h, float* o);
    int lfx_read_f64(void* h, double* o);
    long lfx_read_bytes_z(void* h, void* buf, int cap);
    int lfx_read_uid(void* h, ubyte* out32);
    char* lfx_read_string_alloc(void* h);

    void* lfx_app_create(const(char)* name, const(char)* desc);
    void lfx_app_free(void* app);
    int lfx_app_name(void* app, char* buf, int cap);
    int lfx_generate_app_name(char* buf, int cap);
    int lfx_bind_app(void* app);
    int lfx_register_call(void* app, int handler_id, const(char)* method, const(char)* desc);
    int lfx_register_notify(void* app, int handler_id, const(char)* method, const(char)* desc);
    int lfx_unregister(void* app, const(char)* method);
    int lfx_register_p2p_call(int handler_id, const(char)* method, const(char)* desc);
    int lfx_register_p2p_notify(int handler_id, const(char)* method, const(char)* desc);
    int lfx_unregister_p2p(const(char)* method);

    void lfx_reset_prepare();
    int lfx_prepare_service(const(char)* listen, const(char)* physics);
    int lfx_prepare_client(const(char)* physics, void* app);
    int lfx_prepare_done();
    void lfx_exit_main_thread();
    int lfx_check_main_thread();
    void lfx_shutdown();

    void* lfx_call(const(char)* app, void* param, ulong timeout_ms);
    int lfx_async_call(const(char)* app, void* param, int tag);
    int lfx_async_sequenced_call(const(char)* app, void* param, int tag);
    void lfx_notify(const(char)* app, void* param);
    void lfx_sequenced_notify(const(char)* app, void* param);
    void* lfx_uid_call(const(ubyte)* uid, void* param, ulong timeout_ms);
    int lfx_uid_async_call(const(ubyte)* uid, void* param, int tag);
    int lfx_uid_async_sequenced_call(const(ubyte)* uid, void* param, int tag);
    void lfx_uid_notify(const(ubyte)* uid, void* param);
    void lfx_uid_sequenced_notify(const(ubyte)* uid, void* param);
    void* lfx_p2pname_call(const(char)* name, void* param, ulong timeout_ms);
    int lfx_p2pname_async_call(const(char)* name, void* param, int tag);
    int lfx_p2pname_async_sequenced_call(const(char)* name, void* param, int tag);
    void lfx_p2pname_notify(const(char)* name, void* param);
    void lfx_p2pname_sequenced_notify(const(char)* name, void* param);

    int lfx_check_app(const(char)* name);
    int lfx_check_api(const(char)* app, const(char)* api);
    int lfx_check_uid(const(ubyte)* uid);
    int lfx_check_uid_api(const(ubyte)* uid, const(char)* api);
    int lfx_check_p2pname(const(char)* name);
    int lfx_check_p2pname_api(const(char)* name, const(char)* api);

    void lfx_set_option(const(char)* option, const(char)* value);
    int lfx_get_option(const(char)* option, char* buf, int cap);
    int lfx_status_count();
    int lfx_get_status(char* buf, int cap);
    void lfx_post_status(const(char)* status);
    void lfx_set_network_event(int enable);
}

enum int EV_CALL = 1, EV_NOTIFY = 2, EV_ASYNC = 3, EV_CONNECT = 4, EV_DISCONNECT = 5;

struct LfxEvent {
    int kind;
    int handler;
    int event_id;
    int status;
    void* input;
    void* output;
    long payload_size;
    char[256] addr;
}

private string cstr(const(char)* p) {
    if (p is null) return "";
    return p[0 .. strlen(p)].idup;
}

string bridgeVersion() { return cstr(lfx_version()); }
string lastError() { return cstr(lfx_last_error()); }

bool loadRuntime(string pathOrDir) {
    if (pathOrDir.length == 0) return lfx_load(null) == 1;
    auto z = toStringz(pathOrDir);
    return lfx_load(z) == 1;
}
bool isLoaded() { return lfx_loaded() == 1; }
void unloadRuntime() { lfx_events_clear(); lfx_unload(); }
long nowMs() { return lfx_now_ms(); }
void sleepMs(int ms) { lfx_sleep_ms(ms); }

// ---- options ---------------------------------------------------------------
void setOption(string name, string value) { lfx_set_option(toStringz(name), toStringz(value)); }
string getOption(string name) {
    char[1024] buf;
    lfx_get_option(toStringz(name), buf.ptr, buf.length);
    return cstr(buf.ptr);
}
void setBoolOption(string name, bool v) { setOption(name, v ? "1" : "0"); }
bool getBoolOption(string name) {
    auto v = getOption(name);
    return v.length > 0 && v != "0" && v != "false";
}
void setPassword(string v) { setOption("password", v); }
void setQuiet(bool v) { setBoolOption("Quiet", v); }
void setOverlapConnection(bool v) { setBoolOption("Overlap_Connection", v); }
void setWaitConnectionReadyOk(bool v) { setBoolOption("Wait_Connection_ReadyOk", v); }
void setWaitConnectionTimeout(ulong ms) { setOption("Wait_Connection_Timeout", to!string(ms)); }
void setP2pName(string v) { setOption("LF_P2P_name", v); }
void applyStandardClientProfile(bool waitReady, ulong timeoutMs) {
    setQuiet(true); setOverlapConnection(true);
    setWaitConnectionReadyOk(waitReady); setWaitConnectionTimeout(timeoutMs);
}
import std.conv : to;

// ---- DataHandle --------------------------------------------------------------
struct DataHandle {
    void* raw;
    string api;
    bool owned;

    bool isNil() { return raw is null; }
    int size() { return cast(int) lfx_data_size(raw); }
    int pos() { return cast(int) lfx_data_pos(raw); }
    void setPos(int p) { lfx_data_setpos(raw, p); }
    void setSize(int n) { lfx_data_setsize(raw, n); }
    void rewind() { lfx_data_setpos(raw, 0); }
    void* buffer() { return lfx_data_buffer(raw); }
    void close() { if (owned && raw !is null) { lfx_data_free(raw); raw = null; } }

    bool writeI8(byte v) { return lfx_write_i8(raw, v) == 1; }
    bool writeU8(ubyte v) { return lfx_write_u8(raw, v) == 1; }
    bool writeI16(short v) { return lfx_write_i16(raw, v) == 1; }
    bool writeU16(ushort v) { return lfx_write_u16(raw, v) == 1; }
    bool writeI32(int v) { return lfx_write_i32(raw, v) == 1; }
    bool writeU32(uint v) { return lfx_write_u32(raw, v) == 1; }
    bool writeI64(long v) { return lfx_write_i64(raw, v) == 1; }
    bool writeU64(ulong v) { return lfx_write_u64(raw, v) == 1; }
    bool writeF32(float v) { return lfx_write_f32(raw, v) == 1; }
    bool writeF64(double v) { return lfx_write_f64(raw, v) == 1; }
    bool writeString(string v) { auto z = toStringz(v); return lfx_write_string(raw, z) == 1; }
    bool writeBytesZ(const(ubyte)[] data) { return lfx_write_bytes_z(raw, data.ptr, cast(int) data.length) == 1; }
    bool writeBuffer(const(void)[] data) {
        if (data.length == 0) return true;
        return cast(long) lfx_data_write(raw, data.ptr, cast(long) data.length) == cast(long) data.length;
    }
    ubyte[] readBuffer(long n) {
        if (n <= 0) return [];
        auto buf = new ubyte[cast(size_t) n];
        auto got = lfx_data_read(raw, buf.ptr, n);
        if (got <= 0) return [];
        return buf[0 .. cast(size_t) got];
    }    bool writeUid(const(ubyte)[] uid) { return uid.length >= 32 && lfx_write_uid(raw, uid.ptr) == 1; }

    byte readI8() { int v = 0; lfx_read_i8(raw, &v); return cast(byte) v; }
    ubyte readU8() { uint v = 0; lfx_read_u8(raw, &v); return cast(ubyte) v; }
    short readI16() { int v = 0; lfx_read_i16(raw, &v); return cast(short) v; }
    ushort readU16() { uint v = 0; lfx_read_u16(raw, &v); return cast(ushort) v; }
    int readI32() { int v = 0; lfx_read_i32(raw, &v); return v; }
    uint readU32() { uint v = 0; lfx_read_u32(raw, &v); return v; }
    long readI64() { long v = 0; lfx_read_i64(raw, &v); return v; }
    ulong readU64() { ulong v = 0; lfx_read_u64(raw, &v); return v; }
    float readF32() { float v = 0; lfx_read_f32(raw, &v); return v; }
    double readF64() { double v = 0; lfx_read_f64(raw, &v); return v; }
    string readString() {
        auto p = lfx_read_string_alloc(raw);
        if (p is null) return "";
        auto s = cstr(p);
        lfx_free(p);
        return s;
    }
    ubyte[] readBytesZ() {
        auto rem = size() - pos();
        if (rem <= 0) return [];
        auto buf = new ubyte[rem];
        auto n = lfx_read_bytes_z(raw, buf.ptr, cast(int) rem);
        if (n <= 0) return [];
        return buf[0 .. cast(size_t) n];
    }
    ubyte[32] readUid() {
        ubyte[32] u;
        lfx_read_uid(raw, u.ptr);
        return u;
    }
    ubyte[32] p2pUid() {
        ubyte[32] u;
        lfx_data_p2p_uid(raw, u.ptr);
        return u;
    }
    string p2pName() {
        char[512] buf;
        lfx_data_p2p_name(raw, buf.ptr, buf.length);
        return cstr(buf.ptr);
    }
}

DataHandle newDataHandle(string api) {
    auto z = toStringz(api);
    return DataHandle(lfx_data_create(z), api, true);
}
DataHandle newDataHandlePermanent(string api) {
    auto z = toStringz(api);
    return DataHandle(lfx_data_create_permanent(z), api, true);
}
DataHandle wrapBorrowed(void* raw, string api) { return DataHandle(raw, api, false); }

// ---- AppHandle ---------------------------------------------------------------
struct AppHandle {
    void* raw;
    string name;

    string nameFromLib() {
        char[512] buf;
        lfx_app_name(raw, buf.ptr, buf.length);
        return cstr(buf.ptr);
    }
    int bindToClients() { return lfx_bind_app(raw); }
    void close() { if (raw !is null) { lfx_app_free(raw); raw = null; } }
}

// ---- Framework -----------------------------------------------------------------
alias CallHandler = void delegate(DataHandle, DataHandle);
alias NotifyHandler = void delegate(DataHandle);
alias AsyncHandler = void delegate(int, DataHandle);
alias NetworkHandler = void delegate(string);

class Framework {
    CallHandler[int] callHandlers;
    NotifyHandler[int] notifyHandlers;
    AsyncHandler[int] asyncHandlers;
    int[string] callByName;
    int[string] notifyByName;
    NetworkHandler onConnect;
    NetworkHandler onDisconnect;
    int nextHandlerId = 1;

    private int allocId() { auto id = nextHandlerId; nextHandlerId++; return id; }

    AppHandle newApp(string name, string desc) {
        auto a = lfx_app_create(toStringz(name), toStringz(desc));
        return AppHandle(a, name);
    }
    bool registerCall(AppHandle app, string method, string desc, CallHandler handler) {
        auto id = allocId();
        if (lfx_register_call(app.raw, id, toStringz(method), toStringz(desc)) != 1) return false;
        callHandlers[id] = handler;
        callByName[lowerAscii(method)] = id;
        return true;
    }
    bool registerNotify(AppHandle app, string method, string desc, NotifyHandler handler) {
        auto id = allocId();
        if (lfx_register_notify(app.raw, id, toStringz(method), toStringz(desc)) != 1) return false;
        notifyHandlers[id] = handler;
        notifyByName[lowerAscii(method)] = id;
        return true;
    }
    bool registerP2pCall(string method, string desc, CallHandler handler) {
        auto id = allocId();
        if (lfx_register_p2p_call(id, toStringz(method), toStringz(desc)) != 1) return false;
        callHandlers[id] = handler;
        return true;
    }
    bool registerP2pNotify(string method, string desc, NotifyHandler handler) {
        auto id = allocId();
        if (lfx_register_p2p_notify(id, toStringz(method), toStringz(desc)) != 1) return false;
        notifyHandlers[id] = handler;
        return true;
    }
    bool unregister(AppHandle app, string method) { return lfx_unregister(app.raw, toStringz(method)) == 1; }
    bool unregisterP2p(string method) { return lfx_unregister_p2p(toStringz(method)) == 1; }
    void setNetworkHandlers(NetworkHandler conn, NetworkHandler disc) {
        onConnect = conn; onDisconnect = disc; lfx_set_network_event(1);
    }
    DataHandle localCall(AppHandle app, DataHandle param) {
        auto outH = newDataHandle(param.api);
        auto key = lowerAscii(param.api);
        if (auto pid = key in callByName) {
            auto h = *pid in callHandlers;
            if (h !is null) {
                (*h)(param, wrapBorrowed(outH.raw, param.api));
                outH.setPos(0);
            }
        }
        return outH;
    }
    void localNotify(AppHandle app, DataHandle param) {
        auto key = lowerAscii(param.api);
        if (auto pid = key in notifyByName) {
            auto h = *pid in notifyHandlers;
            if (h !is null) (*h)(param);
        }
    }
    bool pumpOnce(int timeoutMs) {
        LfxEvent ev;
        if (lfx_poll(&ev, timeoutMs) != 1) return false;
        switch (ev.kind) {
            case EV_CALL:
                if (auto h = ev.handler in callHandlers)
                    (*h)(wrapBorrowed(ev.input, ""), wrapBorrowed(ev.output, ""));
                lfx_event_reply(ev.event_id);
                break;
            case EV_NOTIFY:
                if (auto h = ev.handler in notifyHandlers) (*h)(wrapBorrowed(ev.input, ""));
                lfx_event_release(ev.event_id);
                break;
            case EV_ASYNC:
                if (auto h = ev.handler in asyncHandlers) {
                    if (ev.status != 0) (*h)(ev.handler, wrapBorrowed(ev.input, ""));
                    else (*h)(ev.handler, wrapBorrowed(null, ""));
                }
                lfx_event_release(ev.event_id);
                break;
            case EV_CONNECT:
                if (onConnect !is null) onConnect(cstr(ev.addr.ptr));
                lfx_event_release(ev.event_id);
                break;
            case EV_DISCONNECT:
                if (onDisconnect !is null) onDisconnect(cstr(ev.addr.ptr));
                lfx_event_release(ev.event_id);
                break;
            default:
                break;
        }
        return true;
    }
    void pumpFor(double seconds) {
        auto endAt = nowMs() + cast(long)(seconds * 1000.0);
        while (nowMs() < endAt) pumpOnce(50);
    }
    int sendAsync(string appName, DataHandle param, int tag, AsyncHandler handler) {
        asyncHandlers[tag] = handler;
        return lfx_async_call(toStringz(appName), param.raw, tag);
    }
    int sendUidAsync(const(ubyte)[] uid, DataHandle param, int tag, AsyncHandler handler) {
        asyncHandlers[tag] = handler;
        return lfx_uid_async_call(uid.ptr, param.raw, tag);
    }
    int sendP2pNameAsync(string name, DataHandle param, int tag, AsyncHandler handler) {
        asyncHandlers[tag] = handler;
        return lfx_p2pname_async_call(toStringz(name), param.raw, tag);
    }    int sendAsyncSequenced(string appName, DataHandle param, int tag, AsyncHandler handler) {
        asyncHandlers[tag] = handler;
        return lfx_async_sequenced_call(toStringz(appName), param.raw, tag);
    }
}

private string lowerAscii(string s) {
    auto r = new char[s.length];
    foreach (i, ch; s) r[i] = (ch >= 'A' && ch <= 'Z') ? cast(char)(ch + 32) : ch;
    return cast(string) r;
}

// ---- framework-level operations ------------------------------------------------
void resetPrepare() { lfx_reset_prepare(); }
int prepareService(string listen, string physics) { return lfx_prepare_service(toStringz(listen), toStringz(physics)); }
int prepareClient(string physics, AppHandle app) { return lfx_prepare_client(toStringz(physics), app.raw); }
int prepareClientNoApp(string physics) { return lfx_prepare_client(toStringz(physics), null); }
bool prepareDone() { return lfx_prepare_done() == 1; }
bool mainThreadActive() { return lfx_check_main_thread() == 1; }
void exitMainThread() { lfx_exit_main_thread(); }
void shutdown() { lfx_shutdown(); }
string generateAppName() {
    char[512] buf;
    lfx_generate_app_name(buf.ptr, buf.length);
    return cstr(buf.ptr);
}
bool checkApp(string name) { return lfx_check_app(toStringz(name)) == 1; }
bool checkApi(string app, string api) { return lfx_check_api(toStringz(app), toStringz(api)) == 1; }
bool checkUid(const(ubyte)[] uid) { return uid.length >= 32 && lfx_check_uid(uid.ptr) == 1; }
bool checkUidApi(const(ubyte)[] uid, string api) { return uid.length >= 32 && lfx_check_uid_api(uid.ptr, toStringz(api)) == 1; }
bool checkP2pName(string name) { return lfx_check_p2pname(toStringz(name)) == 1; }
bool checkP2pNameApi(string name, string api) { return lfx_check_p2pname_api(toStringz(name), toStringz(api)) == 1; }
bool waitForApi(string app, string api, int timeoutMs) {
    auto endAt = nowMs() + timeoutMs;
    while (true) {
        if (checkApi(app, api)) return true;
        if (nowMs() >= endAt) return false;
        sleepMs(100);
    }
}
DataHandle call(string appName, DataHandle param, ulong timeoutMs) {
    return DataHandle(lfx_call(toStringz(appName), param.raw, timeoutMs), param.api, true);
}
void notify(string appName, DataHandle param) { lfx_notify(toStringz(appName), param.raw); }
void sequencedNotify(string appName, DataHandle param) { lfx_sequenced_notify(toStringz(appName), param.raw); }
DataHandle uidCall(const(ubyte)[] uid, DataHandle param, ulong timeoutMs) {
    return DataHandle(lfx_uid_call(uid.ptr, param.raw, timeoutMs), param.api, true);
}
void uidNotify(const(ubyte)[] uid, DataHandle param) { lfx_uid_notify(uid.ptr, param.raw); }
DataHandle p2pNameCall(string name, DataHandle param, ulong timeoutMs) {
    return DataHandle(lfx_p2pname_call(toStringz(name), param.raw, timeoutMs), param.api, true);
}
void p2pNameNotify(string name, DataHandle param) { lfx_p2pname_notify(toStringz(name), param.raw); }
int statusCount() { return lfx_status_count(); }
void postStatus(string msg) { lfx_post_status(toStringz(msg)); }
string getStatus() {
    char[1024] buf;
    lfx_get_status(buf.ptr, buf.length);
    return cstr(buf.ptr);
}