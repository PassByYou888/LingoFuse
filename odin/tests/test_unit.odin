// test_unit.odin -- in-process unit tests for the Odin LingoFuse binding.
//
// No network is started. Local API dispatch uses Framework.local_call /
// local_notify, which call the registered handler table directly (same
// semantics as the R / Julia / V bindings).
package main

import lf "../lingofuse"
import "core:fmt"
import "core:os"

Reporter :: struct {
	passed: int,
	failed: int,
}

check :: proc(r: ^Reporter, cond: bool, name: string) {
	if cond {
		fmt.println("[PASS]", name)
		r.passed += 1
	} else {
		fmt.println("[FAIL]", name)
		r.failed += 1
	}
}

Notify_State :: struct {
	value: i32,
}

on_add :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	_ = user
	a, _ := lf.read_i32(inp)
	b, _ := lf.read_i32(inp)
	lf.write_i32(out, a + b)
}

on_dup :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	_ = inp
	_ = out
	_ = user
}

on_ping :: proc(inp: lf.DataHandle, user: rawptr) {
	st := cast(^Notify_State)user
	v, _ := lf.read_i32(inp)
	st.value = v
}

on_p2p :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	_ = inp
	_ = user
	lf.write_i32(out, 7)
}

main :: proc() {
	runtime := os.get_env_alloc("LF_RUNTIME", context.allocator)
	fmt.println("=== LingoFuse Odin binding -- unit tests ===")
	rep: Reporter

	check(&rep, lf.load_runtime(runtime), "runtime loads")
	if !lf.is_loaded() {
		fmt.println("[RESULT] passed=0 failed=1")
		os.exit(1)
	}
	check(&rep, len(lf.bridge_version()) > 0, "bridge version reported")
	check(&rep, lf.is_loaded(), "is_loaded is true")

	// --- typed data handle round trip ----------------------------------------
	{
		h := lf.new_data("types")
		check(&rep, lf.write_i8(h, -8), "write i8")
		check(&rep, lf.write_u8(h, 0xFE), "write u8")
		check(&rep, lf.write_i16(h, -12345), "write i16")
		check(&rep, lf.write_u16(h, 0xABCD), "write u16")
		check(&rep, lf.write_i32(h, -123456789), "write i32")
		check(&rep, lf.write_u32(h, 0xDEADBEEF), "write u32")
		check(&rep, lf.write_i64(h, -123456789012345), "write i64")
		check(&rep, lf.write_u64(h, 0x0123456789ABCDEF), "write u64")
		check(&rep, lf.write_f32(h, 2.75), "write f32")
		check(&rep, lf.write_f64(h, 3.141592653589793), "write f64")
		text := "hello-中文-lf"
		check(&rep, lf.write_string(h, text), "write string")
		uid := [32]u8{}
		for i in 0 ..< 32 { uid[i] = u8(i + 1) }
		check(&rep, lf.write_uid(h, uid[:]), "write uid")

		expected := i64(1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + len(text) + 1 + 32)
		check(&rep, lf.size(h) == expected, "payload size matches byte count")
		check(&rep, lf.pos(h) == expected, "position advanced to the end")

		lf.set_pos(h, 0)
		v8, _ := lf.read_i8(h); check(&rep, v8 == -8, "read i8")
		u8v, _ := lf.read_u8(h); check(&rep, u8v == 0xFE, "read u8")
		v16, _ := lf.read_i16(h); check(&rep, v16 == -12345, "read i16")
		u16v, _ := lf.read_u16(h); check(&rep, u16v == 0xABCD, "read u16")
		v32, _ := lf.read_i32(h); check(&rep, v32 == -123456789, "read i32")
		u32v, _ := lf.read_u32(h); check(&rep, u32v == 0xDEADBEEF, "read u32")
		v64, _ := lf.read_i64(h); check(&rep, v64 == -123456789012345, "read i64")
		u64v, _ := lf.read_u64(h); check(&rep, u64v == 0x0123456789ABCDEF, "read u64")
		f32v, _ := lf.read_f32(h); check(&rep, f32v == 2.75, "read f32")
		f64v, _ := lf.read_f64(h); check(&rep, f64v == 3.141592653589793, "read f64")
		sv := lf.read_string(h)
		check(&rep, sv == text, "read string (UTF-8 preserved)")
		delete(sv)
		back, uok := lf.read_uid(h)
		uid_ok := uok
		for i in 0 ..< 32 { if back[i] != u8(i + 1) { uid_ok = false } }
		check(&rep, uid_ok, "read uid")
		check(&rep, lf.pos(h) == expected, "cursor at the end after reads")
		lf.destroy(h)
	}

	// --- wire format corner cases --------------------------------------------
	{
		h := lf.new_data("empty")
		check(&rep, lf.write_string(h, ""), "write empty string")
		check(&rep, lf.size(h) == 1, "empty string is a single NUL byte")
		lf.set_pos(h, 0)
		s := lf.read_string(h)
		check(&rep, len(s) == 0, "read empty string")
		delete(s)
		lf.destroy(h)
	}
	{
		// No NUL terminator: the reader must return all remaining bytes and move
		// the cursor to size + 1 (fault tolerant contract shared with Pascal).
		h := lf.new_data("nul")
		raw := [4]u8{0x4A, 0x53, 0x4F, 0x4E}
		check(&rep, lf.write_bytes_z(h, raw[:]), "write raw bytes without NUL")
		lf.set_size(h, 4)
		lf.set_pos(h, 0)
		s := lf.read_string(h)
		check(&rep, s == "JSON", "fault tolerant read without NUL returns remaining bytes")
		delete(s)
		check(&rep, lf.pos(h) == 5, "cursor moved to size + 1")
		lf.destroy(h)
	}
	{
		h := lf.new_data("seq")
		lf.write_string(h, "first")
		lf.write_string(h, "second")
		lf.set_pos(h, 0)
		a := lf.read_string(h); b := lf.read_string(h)
		check(&rep, a == "first", "first of two strings")
		check(&rep, b == "second", "second of two strings")
		delete(a); delete(b)
		lf.destroy(h)
	}
	{
		h := lf.new_data_permanent("perm")
		lf.write_i32(h, 42)
		lf.set_pos(h, 0)
		v, _ := lf.read_i32(h)
		check(&rep, v == 42, "permanent handle round trip")
		lf.destroy(h)
	}

	// --- side data on a self-created handle is the documented zero value ------
	{
		h := lf.new_data("side")
		uid := lf.p2p_uid(h)
		all_zero := true
		for b in uid { if b != 0 { all_zero = false } }
		check(&rep, all_zero, "p2p_uid on a non-input handle is zero-filled")
		nm := lf.p2p_name(h)
		check(&rep, len(nm) == 0, "p2p_name on a non-input handle is empty")
		delete(nm)
		lf.destroy(h)
	}

	// --- app handle, registration, local dispatch -----------------------------
	fw := lf.new_framework()
	app := lf.new_app(&fw, "odin_unit_app", "Odin unit test app")
	check(&rep, app.raw != nil, "app handle created")
	nm := lf.app_name(app)
	check(&rep, nm == "odin_unit_app", "app name read back")
	delete(nm)

	check(&rep, lf.register_call(&fw, app, "add", "a+b", on_add), "register call add")
	check(&rep, !lf.register_call(&fw, app, "add", "duplicate", on_dup), "duplicate registration rejected")

	nstate: Notify_State
	check(&rep, lf.register_notify(&fw, app, "ping", "one-way", on_ping, &nstate), "register notify ping")

	p := lf.new_data("add")
	lf.write_i32(p, 5)
	lf.write_i32(p, 7)
	lf.set_pos(p, 0)
	r := lf.local_call(&fw, p)
	rv, _ := lf.read_i32(r)
	check(&rep, lf.size(r) == 4 && rv == 12, "local_call add(5, 7) == 12")
	lf.destroy(r); lf.destroy(p)

	n := lf.new_data("ping")
	lf.write_i32(n, 99)
	lf.set_pos(n, 0)
	lf.local_notify(&fw, n)
	check(&rep, nstate.value == 99, "local_notify delivered value 99")
	lf.destroy(n)

	p2 := lf.new_data("ADD")
	lf.write_i32(p2, 1)
	lf.write_i32(p2, 2)
	lf.set_pos(p2, 0)
	r2 := lf.local_call(&fw, p2)
	r2v, _ := lf.read_i32(r2)
	check(&rep, r2v == 3, "local_call is case-insensitive on API name")
	lf.destroy(r2); lf.destroy(p2)

	check(&rep, lf.unregister(app, "ping"), "unregister ping succeeds")
	check(&rep, lf.register_p2p_call(&fw, "odin_p2p_probe", "p2p probe", on_p2p), "register_p2p_call accepted")
	check(&rep, lf.unregister_p2p("odin_p2p_probe"), "unregister_p2p succeeds")

	// --- options ---------------------------------------------------------------
	lf.set_quiet(true)
	check(&rep, lf.get_bool_option("Quiet"), "Quiet option round trip (true)")
	lf.set_overlap_connection(true)
	check(&rep, lf.get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip")
	lf.set_wait_connection_timeout(12345)
	wt := lf.get_option("Wait_Connection_Timeout")
	check(&rep, wt == "12345", "Wait_Connection_Timeout option round trip")
	delete(wt)
	lf.set_p2p_name("odin-unit-p2p")
	pn := lf.get_option("LF_P2P_name")
	check(&rep, pn == "odin-unit-p2p", "LF_P2P_name option round trip")
	delete(pn)

	// --- queries on an unprepared process --------------------------------------
	check(&rep, !lf.check_app("definitely_not_there"), "check_app false for unknown app")
	check(&rep, !lf.wait_for_api("definitely_not_there", "add", 300), "wait_for_api times out on unknown app")
	zero_uid: [32]u8
	check(&rep, !lf.check_uid(zero_uid[:]), "check_uid false for null uid")

	lf.close_app(app)
	lf.shutdown()

	fmt.printf("[RESULT] passed=%d failed=%d\n", rep.passed, rep.failed)
	if rep.failed > 0 { os.exit(1) }
}