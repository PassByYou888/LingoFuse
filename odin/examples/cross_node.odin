// cross_node.odin -- worker node of the cross-language demo (Odin).
//
// Registers the two wire-contract APIs every LingoFuse binding exposes:
//   add      (int32 a, int32 b)                                    -> int32
//   inv_seri (uint8, uint16, uint32, uint64, string(NUL), float32) -> reversed
//
// Usage:
//   cross_node --endpoint:ipc:cross --app:demo --seconds:20 [--verbose:0] [--runtime:<dir>]
package main

import lf "../lingofuse"
import "core:fmt"
import "core:os"
import "core:strconv"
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

arg_f64 :: proc(key: string, fallback: f64) -> f64 {
	// arg_value returns a slice borrowed from os.args or a literal; never free it.
	s := arg_value(key, "")
	if len(s) == 0 { return fallback }
	v, ok := strconv.parse_f64(s)
	if !ok { return fallback }
	return v
}

Node_State :: struct {
	verbose: bool,
}

on_add :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	st := cast(^Node_State)user
	a, _ := lf.read_i32(inp)
	b, _ := lf.read_i32(inp)
	lf.write_i32(out, a + b)
	if st.verbose {
		fmt.printf("[Node] add(%d, %d) = %d\n", a, b, a + b)
	}
}

on_inv_seri :: proc(inp: lf.DataHandle, out: lf.DataHandle, user: rawptr) {
	st := cast(^Node_State)user
	b, _ := lf.read_u8(inp)
	w, _ := lf.read_u16(inp)
	c, _ := lf.read_u32(inp)
	uv, _ := lf.read_u64(inp)
	s := lf.read_string(inp)
	defer delete(s)
	f, _ := lf.read_f32(inp)
	if st.verbose {
		fmt.printf("[Node] inv_seri received: [%d, %d, %d, %d, \"%s\", %f]\n", b, w, c, uv, s, f)
	}
	lf.write_f32(out, f)
	lf.write_string(out, s)
	lf.write_u64(out, uv)
	lf.write_u32(out, c)
	lf.write_u16(out, w)
	lf.write_u8(out, b)
	if st.verbose {
		fmt.printf("[Node] inv_seri replied\n")
	}
}

main :: proc() {
	endpoint := arg_value("endpoint", "ipc:cross")
	app_name := arg_value("app", "demo")
	seconds := arg_f64("seconds", 0.0)
	runtime := arg_value("runtime", os.get_env_alloc("LF_RUNTIME", context.allocator))
	state := Node_State{verbose = arg_value("verbose", "1") != "0"}

	if !lf.load_runtime(runtime) {
		fmt.eprintln("[FATAL] cannot load LingoFuse runtime:", lf.last_error())
		os.exit(2)
	}
	fmt.println("=== Cross Node (Worker, Odin) ===")

	lf.set_quiet(true)
	// A node is a client: several nodes may share the endpoint and a node may
	// start before the coordinator, so PrepareDone must not block on it.
	lf.set_overlap_connection(true)
	lf.set_wait_connection_ready_ok(false)
	lf.set_wait_connection_timeout(15000)
	lf.reset_prepare()

	fw := lf.new_framework()
	app := lf.new_app(&fw, app_name, "Odin worker node")
	if !lf.register_call(&fw, app, "add", "add(int32 a, int32 b) -> int32", on_add, &state) {
		fmt.eprintln("[FATAL] register_call add failed")
		os.exit(1)
	}
	if !lf.register_call(&fw, app, "inv_seri", "inv_seri() -> reversed typed sequence", on_inv_seri, &state) {
		fmt.eprintln("[FATAL] register_call inv_seri failed")
		os.exit(1)
	}

	if lf.prepare_client(endpoint, app) < 0 {
		fmt.eprintln("[FATAL] prepare_client rejected", endpoint)
		os.exit(1)
	}
	if !lf.prepare_done() && !lf.main_thread_active() {
		fmt.eprintln("[FATAL] prepare_done failed")
		os.exit(1)
	}
	fmt.printf("[Node] registered 'add' and 'inv_seri' under application '%s'\n", app_name)
	fmt.println("[Node] online on", endpoint)

	if seconds > 0 {
		lf.pump_for(&fw, seconds)
	} else {
		for lf.main_thread_active() {
			_ = lf.pump_once(&fw, 100)
		}
	}
	fmt.println("[Node] shutting down...")
	lf.exit_main_thread()
	lf.close_app(app)
	lf.shutdown()
	fmt.println("[Node] bye.")
}