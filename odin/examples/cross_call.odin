// cross_call.odin -- client / verifier of the cross-language demo (Odin).
//
// Calls a live worker node (written in any language) and verifies:
//   1. wait_for_api sees 'demo.add' on the cached mesh view;
//   2. 20 synchronous add calls produce the right sum;
//   3. inv_seri round-trips every scalar type + UTF-8 string in reverse order;
//   4. an async add call arrives through the event queue with tag 77;
//   5. a call to an unknown app fails softly (empty handle, size 0).
//
// Usage:
//   cross_call --endpoint:ipc:cross --app:demo [--runtime:<dir>]
package main

import lf "../lingofuse"
import "core:fmt"
import "core:os"
import "core:strings"

arg_value :: proc(key: string, fallback: string) -> string {
	prefix := strings.concatenate({"--", key, ":"})
	defer delete(prefix)
	for i in 1 ..< len(os.args) {
		if strings.has_prefix(os.args[i], prefix) {
			return os.args[i][len(prefix):]
		}
	}
	return fallback
}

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

Async_State :: struct {
	value: bool,
}

on_async :: proc(tag: int, res: lf.DataHandle, ok: bool, user: rawptr) {
	st := cast(^Async_State)user
	if ok && tag == 77 && lf.size(res) == 4 {
		v, rok := lf.read_i32(res)
		if rok && v == 123 { st.value = true }
	}
}

main :: proc() {
	endpoint := arg_value("endpoint", "ipc:cross")
	app_name := arg_value("app", "demo")
	runtime := arg_value("runtime", os.get_env_alloc("LF_RUNTIME", context.allocator))

	if !lf.load_runtime(runtime) {
		fmt.eprintln("[FATAL] cannot load LingoFuse runtime:", lf.last_error())
		os.exit(2)
	}
	fmt.println("=== Cross Call (Client, Odin) ===")
	lf.set_quiet(true)
	lf.set_overlap_connection(true)
	lf.set_wait_connection_ready_ok(true)
	lf.set_wait_connection_timeout(15000)
	lf.reset_prepare()

	rep: Reporter
	fw := lf.new_framework()

	check(&rep, lf.prepare_client_no_app(endpoint) >= 0, "prepare_client accepted endpoint")
	check(&rep, lf.prepare_done() || lf.main_thread_active(), "prepare_done started the framework")
	check(&rep, lf.main_thread_active(), "simulated main thread is running")
	check(&rep, lf.wait_for_api(app_name, "add", 20000), "wait_for_api saw app.add")
	check(&rep, lf.check_app(app_name), "check_app reports the application")
	check(&rep, lf.check_api(app_name, "add"), "check_api reports the API")

	// --- 20 synchronous add calls --------------------------------------------
	ok_count := 0
	for i in 1 ..= 20 {
		p := lf.new_data("add")
		lf.write_i32(p, i32(i))
		lf.write_i32(p, i32(i * 10))
		r := lf.call(app_name, p, 5000)
		v, rok := lf.read_i32(r)
		if lf.size(r) == 4 && rok && v == i32(i + i * 10) { ok_count += 1 }
		lf.destroy(r)
		lf.destroy(p)
	}
	check(&rep, ok_count == 20, "20/20 add requests returned the right sum")

	// --- inv_seri round trip --------------------------------------------------
	s := "端到端-中文-ok"
	p := lf.new_data("inv_seri")
	lf.write_u8(p, 0xFE)
	lf.write_u16(p, 0xABCD)
	lf.write_u32(p, 0xDEADBEEF)
	lf.write_u64(p, 0x0123456789ABCDEF)
	lf.write_string(p, s)
	lf.write_f32(p, 2.75)
	r := lf.call(app_name, p, 5000)
	check(&rep, lf.size(r) > 0, "inv_seri returned a payload")
	if lf.size(r) > 0 {
		fv, _ := lf.read_f32(r)
		sv := lf.read_string(r)
		uv, _ := lf.read_u64(r)
		cv, _ := lf.read_u32(r)
		wv, _ := lf.read_u16(r)
		bv, _ := lf.read_u8(r)
		check(&rep, fv == 2.75, "inv_seri: float32 preserved")
		check(&rep, sv == s, "inv_seri: UTF-8 string preserved")
		delete(sv)
		check(&rep, uv == 0x0123456789ABCDEF, "inv_seri: uint64 preserved")
		check(&rep, cv == 0xDEADBEEF, "inv_seri: uint32 preserved")
		check(&rep, wv == 0xABCD, "inv_seri: uint16 preserved")
		check(&rep, bv == 0xFE, "inv_seri: uint8 preserved")
	}
	lf.destroy(r)
	lf.destroy(p)

	// --- async call through the event queue -----------------------------------
	pa := lf.new_data("add")
	lf.write_i32(pa, 100)
	lf.write_i32(pa, 23)
	astate := Async_State{}
	ok := lf.async_call(&fw, app_name, pa, 77, on_async, &astate)
	check(&rep, ok, "async call submitted")
	if ok {
		end := lf.now_ms() + 5000
		for !astate.value && lf.now_ms() < end {
			_ = lf.pump_once(&fw, 50)
		}
	}
	check(&rep, astate.value, "async add(100, 23) == 123 delivered via event queue")
	lf.destroy(pa)

	// --- unreachable target fails softly ---------------------------------------
	pu := lf.new_data("add")
	lf.write_i32(pu, 1)
	lf.write_i32(pu, 2)
	ru := lf.call("NoSuchApplication_XYZ", pu, 800)
	check(&rep, lf.size(ru) == 0, "call to unknown app returns an empty handle")
	lf.destroy(ru)
	lf.destroy(pu)

	lf.exit_main_thread()
	lf.shutdown()
	fmt.printf("[RESULT] passed=%d failed=%d\n", rep.passed, rep.failed)
	if rep.failed > 0 { os.exit(1) }
}