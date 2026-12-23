main(): Int64 {
    var passed: Int64 = 0
    var failed: Int64 = 0

    func check(cond: Bool, name: String): Unit {
        if (cond) {
            println("[PASS] " + name)
            passed++
        } else {
            println("[FAIL] " + name)
            failed++
        }
    }

    println("=== LingoFuse Cangjie binding -- unit tests ===")
    check(LingoFuse.load_runtime("X:\\LingoFuse\\Binary\\LingoFuse64.dll"), "runtime loads (" + LingoFuse.last_error() + ")")
    check(LingoFuse.bridge_version().size > 0, "bridge version reported")
    check(LingoFuse.is_loaded(), "is_loaded is true")

    // --- typed data handle round trip ---------------------------------------
    var h = LingoFuse.new_data_handle("types")
    check(h.write_i8(Int8(-8)), "write i8")
    check(h.write_u8(UInt8(254)), "write u8")
    check(h.write_i16(Int16(-12345)), "write i16")
    check(h.write_u16(UInt16(43981)), "write u16")
    check(h.write_i32(Int32(-123456789)), "write i32")
    check(h.write_u32(UInt32(3735928559)), "write u32")
    check(h.write_i64(Int64(-123456789012345)), "write i64")
    check(h.write_u64(UInt64(81985529216486895)), "write u64")
    check(h.write_f32(Float32(2.75)), "write f32")
    check(h.write_f64(Float64(3.141592653589793)), "write f64")
    let text = "hello-中文-lf"
    check(h.write_string(text), "write string")
    var uid = Array<UInt8>(32, repeat: 0)
    for (i in 0..32) { uid[i] = UInt8(i + 1) }
    check(h.write_uid(uid), "write uid")
    let expected: Int64 = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + 15 + 1 + 32
    check(h.size() == expected, "payload size is exactly " + expected.toString() + " bytes (got " + h.size().toString() + ")")
    check(h.pos() == expected, "position advanced to the end")

    h.set_pos(0)
    check(h.read_i8() == Int8(-8), "read i8")
    check(h.read_u8() == UInt8(254), "read u8")
    check(h.read_i16() == Int16(-12345), "read i16")
    check(h.read_u16() == UInt16(43981), "read u16")
    check(h.read_i32() == Int32(-123456789), "read i32")
    check(h.read_u32() == UInt32(3735928559), "read u32")
    check(h.read_i64() == Int64(-123456789012345), "read i64")
    check(h.read_u64() == UInt64(81985529216486895), "read u64")
    check(h.read_f32() == Float32(2.75), "read f32")
    check(h.read_f64() == Float64(3.141592653589793), "read f64")
    check(h.read_string() == text, "read string (UTF-8 preserved)")
    let back = h.read_uid()
    var uid_ok = back.size == 32
    for (i in 0..32) { if (back[i] != UInt8(i + 1)) { uid_ok = false } }
    check(uid_ok, "read uid")
    check(h.pos() == expected, "cursor at the end after reads")
    h.close()

    // --- wire format corner cases -------------------------------------------
    h = LingoFuse.new_data_handle("empty")
    check(h.write_string(""), "write empty string")
    check(h.size() == 1, "empty string is a single NUL byte")
    h.set_pos(0)
    check(h.read_string() == "", "read empty string")
    h.close()

    h = LingoFuse.new_data_handle("nul")
    check(h.write_bytes_z([0x4A, 0x53, 0x4F, 0x4E]), "write raw bytes without NUL")
    h.set_size(4)
    h.set_pos(0)
    let s = h.read_string()
    check(s == "JSON", "fault tolerant read without NUL returns remaining bytes (" + s + ")")
    check(h.pos() == 5, "cursor moved to size + 1 (got " + h.pos().toString() + ")")
    h.close()

    h = LingoFuse.new_data_handle("seq")
    h.write_string("first")
    h.write_string("second")
    h.set_pos(0)
    check(h.read_string() == "first", "first of two strings")
    check(h.read_string() == "second", "second of two strings")
    h.close()

    h = LingoFuse.new_data_handle_permanent("perm")
    h.write_i32(42)
    h.set_pos(0)
    check(h.read_i32() == 42, "permanent handle round trip")
    h.close()

    // --- side data on a self-created handle ---------------------------------
    h = LingoFuse.new_data_handle("side")
    let suid = h.p2p_uid()
    var suid_zero = suid.size == 32
    for (b in suid) { if (b != 0) { suid_zero = false } }
    check(suid_zero, "p2p_uid on a non-input handle is zero-filled")
    check(h.p2p_name() == "", "p2p_name on a non-input handle is empty")
    h.close()

    // --- app handle, registration, local dispatch ---------------------------
    let fw = Framework()
    let app = fw.new_app("cangjie_unit_app", "Cangjie unit test app")
    check(!app.raw().isNull(), "app handle created")
    check(app.name_from_lib() == "cangjie_unit_app", "app name read back")
    check(fw.register_call(app, "add", "a+b", {inp: DataHandle, o: DataHandle =>
        o.write_i32(inp.read_i32() + inp.read_i32())
    }), "register call add")
    check(!fw.register_call(app, "add", "duplicate", {inp: DataHandle, o: DataHandle =>
    }), "duplicate registration rejected")

    let notify_box = Array<Int32>(1, repeat: 0)
    check(fw.register_notify(app, "ping", "one-way", {inp: DataHandle =>
        notify_box[0] = inp.read_i32()
    }), "register notify ping")

    let p = LingoFuse.new_data_handle("add")
    p.write_i32(5)
    p.write_i32(7)
    p.set_pos(0)
    let r = fw.local_call(app, p)
    check(r.size() == 4 && r.read_i32() == 12, "local_call add(5, 7) == 12")
    r.close()
    p.close()

    let n = LingoFuse.new_data_handle("ping")
    n.write_i32(99)
    n.set_pos(0)
    fw.local_notify(app, n)
    check(notify_box[0] == 99, "local_notify delivered value 99")
    n.close()

    let p2 = LingoFuse.new_data_handle("ADD")
    p2.write_i32(1)
    p2.write_i32(2)
    p2.set_pos(0)
    let r2 = fw.local_call(app, p2)
    check(r2.read_i32() == 3, "local_call is case-insensitive on API name")
    r2.close()
    p2.close()

    check(fw.unregister(app, "ping"), "unregister ping succeeds")
    check(fw.register_p2p_call("cangjie_p2p_probe", "p2p probe", {inp: DataHandle, o: DataHandle =>
        o.write_i32(7)
    }), "register_p2p_call accepted")
    check(fw.unregister_p2p("cangjie_p2p_probe"), "unregister_p2p succeeds")

    // --- options -------------------------------------------------------------
    LingoFuse.set_quiet(true)
    check(LingoFuse.get_bool_option("Quiet"), "Quiet option round trip (true)")
    LingoFuse.set_overlap_connection(true)
    check(LingoFuse.get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip")
    LingoFuse.set_wait_connection_timeout(12345)
    check(LingoFuse.get_option("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip")
    LingoFuse.set_p2p_name("cangjie-unit-p2p")
    check(LingoFuse.get_option("LF_P2P_name") == "cangjie-unit-p2p", "LF_P2P_name option round trip")

    // --- queries on an unprepared process -----------------------------------
    check(!LingoFuse.check_app("definitely_not_there"), "check_app false for unknown app")
    check(!LingoFuse.wait_for_api("definitely_not_there", "add", 300, 50), "wait_for_api times out on unknown app")
    check(!LingoFuse.check_uid(Array<UInt8>(32, repeat: 0)), "check_uid false for null uid")

    app.close()
    LingoFuse.shutdown()
    println("[RESULT] passed=" + passed.toString() + " failed=" + failed.toString())
    if (failed > 0) { return 1 }
    return 0
}