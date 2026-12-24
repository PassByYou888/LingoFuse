// LingoFuse Cangjie binding -- calls the flat C bridge (lf_bridge.dll) built
// from lf_bridge.c. Every lfx_* function is plain C ABI and is imported
// directly with `foreign func`.

import std.collection.*

// ---- libc ---------------------------------------------------------------
foreign func malloc(n: UInt64): CPointer<UInt8>
foreign func free(p: CPointer<UInt8>): Unit

// ---- lifecycle ----------------------------------------------------------
foreign func lfx_load(p: CString): Int32
foreign func lfx_loaded(): Int32
foreign func lfx_last_error(): CPointer<UInt8>
foreign func lfx_version(): CPointer<UInt8>
foreign func lfx_unload(): Unit
foreign func lfx_free(p: CPointer<UInt8>): Unit
foreign func lfx_now_ms(): Int64
foreign func lfx_sleep_ms(ms: Int32): Unit

// ---- event queue --------------------------------------------------------
foreign func lfx_poll(buf: CPointer<UInt8>, timeout_ms: Int32): Int32
foreign func lfx_event_reply(event_id: Int32): Int32
foreign func lfx_event_release(event_id: Int32): Int32
foreign func lfx_events_clear(): Int32

// ---- data handles -------------------------------------------------------
foreign func lfx_data_create(method: CString): CPointer<UInt8>
foreign func lfx_data_create_permanent(method: CString): CPointer<UInt8>
foreign func lfx_data_free(h: CPointer<UInt8>): Unit
foreign func lfx_data_buffer(h: CPointer<UInt8>): CPointer<UInt8>
foreign func lfx_data_write(h: CPointer<UInt8>, buf: CPointer<UInt8>, size: Int64): Int64
foreign func lfx_data_read(h: CPointer<UInt8>, buf: CPointer<UInt8>, size: Int64): Int64
foreign func lfx_data_pos(h: CPointer<UInt8>): Int64
foreign func lfx_data_setpos(h: CPointer<UInt8>, pos: Int64): Unit
foreign func lfx_data_size(h: CPointer<UInt8>): Int64
foreign func lfx_data_setsize(h: CPointer<UInt8>, size: Int64): Unit
foreign func lfx_data_p2p_uid(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_data_p2p_name(h: CPointer<UInt8>, buf: CPointer<UInt8>, cap: Int32): Int32

// ---- typed write / read -------------------------------------------------
foreign func lfx_write_i8(h: CPointer<UInt8>, v: Int32): Int32
foreign func lfx_write_u8(h: CPointer<UInt8>, v: UInt32): Int32
foreign func lfx_write_i16(h: CPointer<UInt8>, v: Int32): Int32
foreign func lfx_write_u16(h: CPointer<UInt8>, v: UInt32): Int32
foreign func lfx_write_i32(h: CPointer<UInt8>, v: Int32): Int32
foreign func lfx_write_u32(h: CPointer<UInt8>, v: UInt32): Int32
foreign func lfx_write_i64(h: CPointer<UInt8>, v: Int64): Int32
foreign func lfx_write_u64(h: CPointer<UInt8>, v: UInt64): Int32
foreign func lfx_write_f32(h: CPointer<UInt8>, v: Float32): Int32
foreign func lfx_write_f64(h: CPointer<UInt8>, v: Float64): Int32
foreign func lfx_write_string(h: CPointer<UInt8>, v: CString): Int32
foreign func lfx_write_bytes_z(h: CPointer<UInt8>, data: CPointer<UInt8>, len: Int32): Int32
foreign func lfx_write_uid(h: CPointer<UInt8>, uid: CPointer<UInt8>): Int32

foreign func lfx_read_i8(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_u8(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_i16(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_u16(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_i32(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_u32(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_i64(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_u64(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_f32(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_f64(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_string(h: CPointer<UInt8>, buf: CPointer<UInt8>, cap: Int32): Int32
foreign func lfx_read_bytes_z(h: CPointer<UInt8>, buf: CPointer<UInt8>, cap: Int32): Int64
foreign func lfx_read_uid(h: CPointer<UInt8>, out: CPointer<UInt8>): Int32
foreign func lfx_read_string_alloc(h: CPointer<UInt8>): CPointer<UInt8>

// ---- application --------------------------------------------------------
foreign func lfx_app_create(name: CString, desc: CString): CPointer<UInt8>
foreign func lfx_app_free(app: CPointer<UInt8>): Unit
foreign func lfx_app_name(app: CPointer<UInt8>, buf: CPointer<UInt8>, cap: Int32): Int32
foreign func lfx_generate_app_name(buf: CPointer<UInt8>, cap: Int32): Int32
foreign func lfx_register_call(app: CPointer<UInt8>, id: Int32, method: CString, desc: CString): Int32
foreign func lfx_register_notify(app: CPointer<UInt8>, id: Int32, method: CString, desc: CString): Int32
foreign func lfx_unregister(app: CPointer<UInt8>, method: CString): Int32
foreign func lfx_register_p2p_call(id: Int32, method: CString, desc: CString): Int32
foreign func lfx_register_p2p_notify(id: Int32, method: CString, desc: CString): Int32
foreign func lfx_unregister_p2p(method: CString): Int32

// ---- prepare / shutdown -------------------------------------------------
foreign func lfx_reset_prepare(): Unit
foreign func lfx_prepare_service(listen: CString, physics: CString): Int32
foreign func lfx_prepare_client(physics: CString, app: CPointer<UInt8>): Int32
foreign func lfx_prepare_done(): Int32
foreign func lfx_exit_main_thread(): Unit
foreign func lfx_check_main_thread(): Int32
foreign func lfx_shutdown(): Unit

// ---- remote invocation --------------------------------------------------
foreign func lfx_call(app_name: CString, param: CPointer<UInt8>, timeout_ms: UInt64): CPointer<UInt8>
foreign func lfx_async_call(app_name: CString, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_async_sequenced_call(app_name: CString, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_notify(app_name: CString, param: CPointer<UInt8>): Unit
foreign func lfx_sequenced_notify(app_name: CString, param: CPointer<UInt8>): Unit
foreign func lfx_uid_call(uid: CPointer<UInt8>, param: CPointer<UInt8>, timeout_ms: UInt64): CPointer<UInt8>
foreign func lfx_uid_async_call(uid: CPointer<UInt8>, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_uid_async_sequenced_call(uid: CPointer<UInt8>, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_uid_notify(uid: CPointer<UInt8>, param: CPointer<UInt8>): Unit
foreign func lfx_uid_sequenced_notify(uid: CPointer<UInt8>, param: CPointer<UInt8>): Unit
foreign func lfx_p2pname_call(name: CString, param: CPointer<UInt8>, timeout_ms: UInt64): CPointer<UInt8>
foreign func lfx_p2pname_async_call(name: CString, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_p2pname_async_sequenced_call(name: CString, param: CPointer<UInt8>, tag: Int32): Int32
foreign func lfx_p2pname_notify(name: CString, param: CPointer<UInt8>): Unit
foreign func lfx_p2pname_sequenced_notify(name: CString, param: CPointer<UInt8>): Unit

// ---- queries / options / status -----------------------------------------
foreign func lfx_check_app(app_name: CString): Int32
foreign func lfx_check_api(app_name: CString, api_name: CString): Int32
foreign func lfx_check_uid(uid: CPointer<UInt8>): Int32
foreign func lfx_check_uid_api(uid: CPointer<UInt8>, api_name: CString): Int32
foreign func lfx_check_p2pname(name: CString): Int32
foreign func lfx_check_p2pname_api(name: CString, api_name: CString): Int32
foreign func lfx_set_option(option: CString, value: CString): Unit
foreign func lfx_get_option(option: CString, buf: CPointer<UInt8>, cap: Int32): Int32
foreign func lfx_status_count(): Int32
foreign func lfx_get_status(buf: CPointer<UInt8>, cap: Int32): Int32
foreign func lfx_post_status(status: CString): Unit
foreign func lfx_set_network_event(enable: Int32): Unit

// ---- helpers ------------------------------------------------------------
func toStr(p: CPointer<UInt8>): String {
    if (unsafe { p.isNull() }) { return "" }
    return unsafe { CString(p) }.toString()
}

// =========================================================================
// DataHandle
// =========================================================================
public class DataHandle {
    public var h: CPointer<UInt8>
    public var method_name: String
    public var owned: Bool

    public init(h: CPointer<UInt8>, method: String, owned: Bool) {
        this.h = h
        this.method_name = method
        this.owned = owned
    }

    public func close(): Unit {
        if (this.owned && !unsafe { this.h.isNull() }) {
            unsafe { lfx_data_free(this.h) }
            this.owned = false
        }
    }

    public func raw(): CPointer<UInt8> { return this.h }
    public func size(): Int64 { return unsafe { lfx_data_size(this.h) } }
    public func pos(): Int64 { return unsafe { lfx_data_pos(this.h) } }
    public func set_pos(p: Int64): Unit { unsafe { lfx_data_setpos(this.h, p) } }
    public func set_size(s: Int64): Unit { unsafe { lfx_data_setsize(this.h, s) } }
    public func buffer(): CPointer<UInt8> { return unsafe { lfx_data_buffer(this.h) } }

    public func write_raw(data: Array<UInt8>): Int64 {
        unsafe {
            let n = data.size
            let buf = malloc(UInt64(n))
            for (i in 0..n) { buf.write(Int64(i), data[i]) }
            let r = lfx_data_write(this.h, buf, Int64(n))
            free(buf)
            return r
        }
    }

    public func read_raw(n: Int64): Array<UInt8> {
        unsafe {
            let buf = malloc(UInt64(n))
            let got = lfx_data_read(this.h, buf, n)
            var out = Array<UInt8>(Int64(if (got > 0) { got } else { 0 }), repeat: 0)
            for (i in 0..out.size) { out[i] = buf.read(Int64(i)) }
            free(buf)
            return out
        }
    }

    public func write_i8(v: Int8): Bool { unsafe { lfx_write_i8(this.h, Int32(v)) == 1 } }
    public func write_u8(v: UInt8): Bool { unsafe { lfx_write_u8(this.h, UInt32(v)) == 1 } }
    public func write_i16(v: Int16): Bool { unsafe { lfx_write_i16(this.h, Int32(v)) == 1 } }
    public func write_u16(v: UInt16): Bool { unsafe { lfx_write_u16(this.h, UInt32(v)) == 1 } }
    public func write_i32(v: Int32): Bool { unsafe { lfx_write_i32(this.h, v) == 1 } }
    public func write_u32(v: UInt32): Bool { unsafe { lfx_write_u32(this.h, v) == 1 } }
    public func write_i64(v: Int64): Bool { unsafe { lfx_write_i64(this.h, v) == 1 } }
    public func write_u64(v: UInt64): Bool { unsafe { lfx_write_u64(this.h, v) == 1 } }
    public func write_f32(v: Float32): Bool { unsafe { lfx_write_f32(this.h, v) == 1 } }
    public func write_f64(v: Float64): Bool { unsafe { lfx_write_f64(this.h, v) == 1 } }

    public func write_string(v: String): Bool {
        unsafe {
            let cs = LibC.mallocCString(v)
            let r = lfx_write_string(this.h, cs)
            LibC.free(cs)
            return r == 1
        }
    }

    public func write_bytes_z(data: Array<UInt8>): Bool {
        unsafe {
            let n = data.size
            let buf = malloc(UInt64(if (n == 0) { 1 } else { n }))
            for (i in 0..n) { buf.write(Int64(i), data[i]) }
            let r = lfx_write_bytes_z(this.h, buf, Int32(n))
            free(buf)
            return r == 1
        }
    }

    public func write_uid(uid: Array<UInt8>): Bool {
        unsafe {
            let buf = malloc(32)
            for (i in 0..32) { buf.write(Int64(i), if (i < uid.size) { uid[i] } else { 0 }) }
            let r = lfx_write_uid(this.h, buf)
            free(buf)
            return r == 1
        }
    }

    public func read_i8(): Int8 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_i8(this.h, p)
            let v = CPointer<Int8>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_u8(): UInt8 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_u8(this.h, p)
            let v = CPointer<UInt8>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_i16(): Int16 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_i16(this.h, p)
            let v = CPointer<Int16>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_u16(): UInt16 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_u16(this.h, p)
            let v = CPointer<UInt16>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_i32(): Int32 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_i32(this.h, p)
            let v = CPointer<Int32>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_u32(): UInt32 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_u32(this.h, p)
            let v = CPointer<UInt32>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_i64(): Int64 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_i64(this.h, p)
            let v = CPointer<Int64>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_u64(): UInt64 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_u64(this.h, p)
            let v = CPointer<UInt64>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { 0 }
        }
    }

    public func read_f32(): Float32 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_f32(this.h, p)
            let v = CPointer<Float32>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { Float32(0.0) }
        }
    }

    public func read_f64(): Float64 {
        unsafe {
            let p = malloc(16)
            let ok = lfx_read_f64(this.h, p)
            let v = CPointer<Float64>(p).read(0)
            free(p)
            return if (ok == 1) { v } else { Float64(0.0) }
        }
    }

    public func read_string(): String {
        unsafe {
            let p = lfx_read_string_alloc(this.h)
            if (p.isNull()) { return "" }
            let s = CString(p).toString()
            lfx_free(p)
            return s
        }
    }

    public func read_uid(): Array<UInt8> {
        unsafe {
            let buf = malloc(32)
            let ok = lfx_read_uid(this.h, buf)
            var out = Array<UInt8>(32, repeat: 0)
            if (ok == 1) { for (i in 0..32) { out[i] = buf.read(Int64(i)) } }
            free(buf)
            return out
        }
    }

    public func p2p_uid(): Array<UInt8> {
        unsafe {
            let buf = malloc(32)
            var out = Array<UInt8>(32, repeat: 0)
            if (lfx_data_p2p_uid(this.h, buf) == 1) { for (i in 0..32) { out[i] = buf.read(Int64(i)) } }
            free(buf)
            return out
        }
    }

    public func p2p_name(): String {
        unsafe {
            let buf = malloc(512)
            buf.write(0, 0)
            lfx_data_p2p_name(this.h, buf, 512)
            let s = CString(buf).toString()
            free(buf)
            return s
        }
    }
}

// =========================================================================
// AppHandle
// =========================================================================
public class AppHandle {
    public var a: CPointer<UInt8>
    public var name: String

    public init(a: CPointer<UInt8>, name: String) {
        this.a = a
        this.name = name
    }

    public func raw(): CPointer<UInt8> { return this.a }

    public func name_from_lib(): String {
        unsafe {
            let buf = malloc(512)
            buf.write(0, 0)
            lfx_app_name(this.a, buf, 512)
            let s = CString(buf).toString()
            free(buf)
            return s
        }
    }

    public func close(): Unit { unsafe { lfx_app_free(this.a) } }
}

// =========================================================================
// Framework (registration, local dispatch, polling)
// =========================================================================
public class Framework {
    public var call_handlers: HashMap<Int32, (DataHandle, DataHandle) -> Unit> = HashMap<Int32, (DataHandle, DataHandle) -> Unit>()
    public var notify_handlers: HashMap<Int32, (DataHandle) -> Unit> = HashMap<Int32, (DataHandle) -> Unit>()
    public var async_handlers: HashMap<Int32, (Int32, DataHandle) -> Unit> = HashMap<Int32, (Int32, DataHandle) -> Unit>()
    public var call_ids: HashMap<String, Int32> = HashMap<String, Int32>()
    public var notify_ids: HashMap<String, Int32> = HashMap<String, Int32>()
    public var next_id: Int32 = 100

    public init() {}

    func alloc_id(): Int32 {
        let id = this.next_id
        this.next_id = this.next_id + 1
        return id
    }

    public func new_app(name: String, desc: String): AppHandle {
        unsafe {
            let cn = LibC.mallocCString(name)
            let cd = LibC.mallocCString(desc)
            let p = lfx_app_create(cn, cd)
            LibC.free(cn)
            LibC.free(cd)
            return AppHandle(p, name)
        }
    }

    public func register_call(app: AppHandle, method: String, desc: String, handler: (DataHandle, DataHandle) -> Unit): Bool {
        unsafe {
            let id = this.alloc_id()
            let cm = LibC.mallocCString(method)
            let cd = LibC.mallocCString(desc)
            let r = lfx_register_call(app.raw(), id, cm, cd) != 0
            LibC.free(cm)
            LibC.free(cd)
            if (r) {
                this.call_handlers[id] = handler
                this.call_ids[method.toAsciiLower()] = id
            }
            return r
        }
    }

    public func register_notify(app: AppHandle, method: String, desc: String, handler: (DataHandle) -> Unit): Bool {
        unsafe {
            let id = this.alloc_id()
            let cm = LibC.mallocCString(method)
            let cd = LibC.mallocCString(desc)
            let r = lfx_register_notify(app.raw(), id, cm, cd) != 0
            LibC.free(cm)
            LibC.free(cd)
            if (r) {
                this.notify_handlers[id] = handler
                this.notify_ids[method.toAsciiLower()] = id
            }
            return r
        }
    }

    public func unregister(app: AppHandle, method: String): Bool {
        unsafe {
            let cm = LibC.mallocCString(method)
            let r = lfx_unregister(app.raw(), cm) != 0
            LibC.free(cm)
            return r
        }
    }

    public func register_p2p_call(method: String, desc: String, handler: (DataHandle, DataHandle) -> Unit): Bool {
        unsafe {
            let id = this.alloc_id()
            let cm = LibC.mallocCString(method)
            let cd = LibC.mallocCString(desc)
            let r = lfx_register_p2p_call(id, cm, cd) != 0
            LibC.free(cm)
            LibC.free(cd)
            if (r) {
                this.call_handlers[id] = handler
                this.call_ids[method.toAsciiLower()] = id
            }
            return r
        }
    }

    public func register_p2p_notify(method: String, desc: String, handler: (DataHandle) -> Unit): Bool {
        unsafe {
            let id = this.alloc_id()
            let cm = LibC.mallocCString(method)
            let cd = LibC.mallocCString(desc)
            let r = lfx_register_p2p_notify(id, cm, cd) != 0
            LibC.free(cm)
            LibC.free(cd)
            if (r) {
                this.notify_handlers[id] = handler
                this.notify_ids[method.toAsciiLower()] = id
            }
            return r
        }
    }

    public func unregister_p2p(method: String): Bool {
        unsafe {
            let cm = LibC.mallocCString(method)
            let r = lfx_unregister_p2p(cm) != 0
            LibC.free(cm)
            return r
        }
    }

    public func register_async(tag: Int32, handler: (Int32, DataHandle) -> Unit): Unit {
        this.async_handlers[tag] = handler
    }

    public func local_call(app: AppHandle, param: DataHandle): DataHandle {
        if (!this.call_ids.contains(param.method_name.toAsciiLower())) {
            throw Exception("local_call: no handler for " + param.method_name)
        }
        let id = this.call_ids[param.method_name.toAsciiLower()]
        let res = LingoFuse.new_data_handle(param.method_name)
        let cb = this.call_handlers[id]
        cb(param, res)
        res.set_pos(0)
        return res
    }

    public func local_notify(app: AppHandle, param: DataHandle): Unit {
        if (!this.notify_ids.contains(param.method_name.toAsciiLower())) {
            throw Exception("local_notify: no handler for " + param.method_name)
        }
        let id = this.notify_ids[param.method_name.toAsciiLower()]
        let cb = this.notify_handlers[id]
        cb(param)
    }

    // Pumps one event from the bridge queue. lfx_event layout (288 bytes):
    //   0 kind:i32, 4 handler:i32, 8 event_id:i32, 12 status:i32,
    //   16 input:ptr, 24 output:ptr, 32 payload_size:i64, 40 addr[256]
    public func pump_once(timeout_ms: Int32): Bool {
        unsafe {
            let buf = malloc(288)
            let got = lfx_poll(buf, timeout_ms)
            if (got != 1) { free(buf); return false }
            let kind = CPointer<Int32>(buf).read(0)
            let handler = CPointer<Int32>(buf).read(1)
            let event_id = CPointer<Int32>(buf).read(2)
            let ev_status = CPointer<Int32>(buf).read(3)
            let input_p = CPointer<CPointer<UInt8>>(buf).read(2)
            let output_p = CPointer<CPointer<UInt8>>(buf).read(3)
            free(buf)
            if (kind == 1) {
                let inp = DataHandle(input_p, "", false)
                let outp = DataHandle(output_p, "", false)
                if (this.call_handlers.contains(handler)) {
                    let cb = this.call_handlers[handler]
                    cb(inp, outp)
                }
                lfx_event_reply(event_id)
            } else if (kind == 2 || kind == 3) {
                let inp = DataHandle(input_p, "", false)
                if (kind == 2 && this.notify_handlers.contains(handler)) {
                    let cb = this.notify_handlers[handler]
                    cb(inp)
                } else if (kind == 3 && this.async_handlers.contains(handler)) {
                    let cb = this.async_handlers[handler]
                    this.async_handlers.remove(handler)
                    cb(ev_status, inp)
                }
                lfx_event_release(event_id)
            } else {
                lfx_event_release(event_id)
            }
            return true
        }
    }

    public func pump(max_events: Int32, timeout_ms: Int32): Int32 {
        var n: Int32 = 0
        var left = max_events
        var t = timeout_ms
        while (left != 0) {
            if (!this.pump_once(t)) { break }
            n = n + 1
            left = left - 1
            t = 0
        }
        return n
    }

    public func call(app_name: String, param: DataHandle, timeout_ms: UInt64): DataHandle {
        unsafe {
            let cn = LibC.mallocCString(app_name)
            let r = lfx_call(cn, param.raw(), timeout_ms)
            LibC.free(cn)
            return DataHandle(r, param.method_name, true)
        }
    }

    public func notify(app_name: String, param: DataHandle): Unit {
        unsafe {
            let cn = LibC.mallocCString(app_name)
            lfx_notify(cn, param.raw())
            LibC.free(cn)
        }
    }

    public func async_call(app_name: String, param: DataHandle, tag: Int32): Bool {
        unsafe {
            let cn = LibC.mallocCString(app_name)
            let r = lfx_async_call(cn, param.raw(), tag) == 1
            LibC.free(cn)
            return r
        }
    }

    func make_uid(uid: Array<UInt8>): CPointer<UInt8> {
        unsafe {
            let buf = malloc(32)
            for (i in 0..32) { buf.write(Int64(i), if (i < uid.size) { uid[i] } else { 0u8 }) }
            return buf
        }
    }

    public func call_uid(uid: Array<UInt8>, param: DataHandle, timeout_ms: UInt64): DataHandle {
        unsafe {
            let u = this.make_uid(uid)
            let r = lfx_uid_call(u, param.raw(), timeout_ms)
            free(u)
            return DataHandle(r, param.method_name, true)
        }
    }

    public func notify_uid(uid: Array<UInt8>, param: DataHandle): Unit {
        unsafe {
            let u = this.make_uid(uid)
            lfx_uid_notify(u, param.raw())
            free(u)
        }
    }

    public func async_call_uid(uid: Array<UInt8>, param: DataHandle, tag: Int32): Bool {
        unsafe {
            let u = this.make_uid(uid)
            let r = lfx_uid_async_call(u, param.raw(), tag) == 1
            free(u)
            return r
        }
    }

    public func call_p2p(name: String, param: DataHandle, timeout_ms: UInt64): DataHandle {
        unsafe {
            let cn = LibC.mallocCString(name)
            let r = lfx_p2pname_call(cn, param.raw(), timeout_ms)
            LibC.free(cn)
            return DataHandle(r, param.method_name, true)
        }
    }

    public func notify_p2p(name: String, param: DataHandle): Unit {
        unsafe {
            let cn = LibC.mallocCString(name)
            lfx_p2pname_notify(cn, param.raw())
            LibC.free(cn)
        }
    }

    public func async_call_p2p(name: String, param: DataHandle, tag: Int32): Bool {
        unsafe {
            let cn = LibC.mallocCString(name)
            let r = lfx_p2pname_async_call(cn, param.raw(), tag) == 1
            LibC.free(cn)
            return r
        }
    }
}

// =========================================================================
// LingoFuse static facade
// =========================================================================
public class LingoFuse {
    public static func load_runtime(path: String): Bool {
        unsafe {
            let cs = LibC.mallocCString(path)
            let r = lfx_load(cs)
            LibC.free(cs)
            return r == 1
        }
    }

    public static func is_loaded(): Bool { return unsafe { lfx_loaded() == 1 } }
    public static func last_error(): String { return toStr(unsafe { lfx_last_error() }) }
    public static func version(): String { return toStr(unsafe { lfx_version() }) }
    public static func bridge_version(): String { return "1.0.0" }
    public static func unload(): Unit { unsafe { lfx_unload() } }
    public static func now_ms(): Int64 { return unsafe { lfx_now_ms() } }
    public static func sleep_ms(ms: Int32): Unit { unsafe { lfx_sleep_ms(ms) } }

    public static func new_data_handle(method: String): DataHandle {
        unsafe {
            let cm = LibC.mallocCString(method)
            let h = lfx_data_create(cm)
            LibC.free(cm)
            return DataHandle(h, method, true)
        }
    }

    public static func new_data_handle_permanent(method: String): DataHandle {
        unsafe {
            let cm = LibC.mallocCString(method)
            let h = lfx_data_create_permanent(cm)
            LibC.free(cm)
            return DataHandle(h, method, true)
        }
    }

    public static func generate_app_name(): String {
        unsafe {
            let buf = malloc(512)
            buf.write(0, 0)
            lfx_generate_app_name(buf, 512)
            let s = CString(buf).toString()
            free(buf)
            return s
        }
    }

    public static func set_option(name: String, value: String): Unit {
        unsafe {
            let cn = LibC.mallocCString(name)
            let cv = LibC.mallocCString(value)
            lfx_set_option(cn, cv)
            LibC.free(cn)
            LibC.free(cv)
        }
    }

    public static func get_option(name: String): String {
        unsafe {
            let cn = LibC.mallocCString(name)
            let buf = malloc(1024)
            buf.write(0, 0)
            lfx_get_option(cn, buf, 1024)
            LibC.free(cn)
            let s = CString(buf).toString()
            free(buf)
            return s
        }
    }

    public static func set_quiet(flag: Bool): Unit {
        set_option("Quiet", if (flag) { "true" } else { "false" })
    }

    public static func set_overlap_connection(flag: Bool): Unit {
        set_option("Overlap_Connection", if (flag) { "true" } else { "false" })
    }

    public static func set_wait_connection_timeout(ms: Int32): Unit {
        set_option("Wait_Connection_Timeout", ms.toString())
    }

    public static func set_p2p_name(name: String): Unit { set_option("LF_P2P_name", name) }

    public static func get_bool_option(name: String): Bool {
        let v = get_option(name).trimAscii().toAsciiLower()
        return v == "true" || v == "1"
    }

    public static func check_app(name: String): Bool {
        unsafe {
            let cn = LibC.mallocCString(name)
            let r = lfx_check_app(cn) != 0
            LibC.free(cn)
            return r
        }
    }

    public static func check_api(app: String, api: String): Bool {
        unsafe {
            let ca = LibC.mallocCString(app)
            let ci = LibC.mallocCString(api)
            let r = lfx_check_api(ca, ci) != 0
            LibC.free(ca)
            LibC.free(ci)
            return r
        }
    }

    public static func check_uid(uid: Array<UInt8>): Bool {
        unsafe {
            let buf = malloc(32)
            for (i in 0..32) { buf.write(Int64(i), if (i < uid.size) { uid[i] } else { 0 }) }
            let r = lfx_check_uid(buf) != 0
            free(buf)
            return r
        }
    }

    public static func check_p2pname(name: String): Bool {
        unsafe {
            let cn = LibC.mallocCString(name)
            let r = lfx_check_p2pname(cn) != 0
            LibC.free(cn)
            return r
        }
    }

    public static func wait_for_api(app: String, api: String, timeout_ms: Int32, step_ms: Int32): Bool {
        var waited: Int32 = 0
        while (true) {
            if (check_api(app, api)) { return true }
            if (waited >= timeout_ms) { return false }
            sleep_ms(step_ms)
            waited = waited + step_ms
        }
        return false
    }

    public static func reset_prepare(): Unit { unsafe { lfx_reset_prepare() } }
    public static func prepare_service(listen: String, physics: String): Int32 {
        unsafe {
            let a = LibC.mallocCString(listen)
            let b = LibC.mallocCString(physics)
            let r = lfx_prepare_service(a, b)
            LibC.free(a); LibC.free(b)
            return r
        }
    }
    public static func prepare_client(physics: String, app: AppHandle): Int32 {
        unsafe {
            let a = LibC.mallocCString(physics)
            let r = lfx_prepare_client(a, app.raw())
            LibC.free(a)
            return r
        }
    }
    public static func prepare_done(): Int32 { unsafe { lfx_prepare_done() } }
    public static func shutdown(): Unit { unsafe { lfx_shutdown() } }
}



