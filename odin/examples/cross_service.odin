// cross_service.odin -- coordinator process of the cross-language demo (Odin).
//
// Starts the ipc:cross service and keeps pumping its main thread until the
// configured lifetime expires. Usage:
//   cross_service --endpoint:ipc:cross --seconds:30 [--runtime:<dir>]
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

main :: proc() {
	endpoint := arg_value("endpoint", "ipc:cross")
	seconds := arg_f64("seconds", 30.0)
	runtime := arg_value("runtime", os.get_env_alloc("LF_RUNTIME", context.allocator))

	if !lf.load_runtime(runtime) {
		fmt.eprintln("[FATAL] cannot load LingoFuse runtime:", lf.last_error())
		os.exit(2)
	}
	fmt.println("=== Cross Service (Coordinator, Odin) ===")
	lf.set_quiet(true)
	lf.reset_prepare()
	if lf.prepare_service(endpoint, endpoint) < 0 {
		fmt.eprintln("[FATAL] prepare_service rejected", endpoint)
		os.exit(1)
	}
	if !lf.prepare_done() && !lf.main_thread_active() {
		fmt.eprintln("[FATAL] prepare_done failed")
		os.exit(1)
	}
	fmt.println("[Service] listening on", endpoint)

	fw := lf.new_framework()
	// A service without an application still needs its main thread pumped.
	lf.pump_for(&fw, seconds)
	fmt.println("[Service] shutting down...")
	lf.exit_main_thread()
	lf.shutdown()
	fmt.println("[Service] bye.")
}