module main

// -----------------------------------------------------------------------------
// cross_node.v -- worker node of the cross-language demo (V).
//
// Registers the two wire-contract APIs every LingoFuse binding exposes:
//   add      (int32 a, int32 b)                                    -> int32
//   inv_seri (uint8, uint16, uint32, uint64, string(NUL), float32) -> reversed
//
// Because the binding is polling based, the node's main thread pumps the
// bridge event queue (fw.pump_once / fw.pump_for) while C4 worker threads
// enqueue requests.  Usage:
//   cross_node --endpoint:ipc:cross --app:demo --seconds:20 [--runtime:<dir>]
// -----------------------------------------------------------------------------

import os
import lingofuse

fn arg_value(key string, fallback string) string {
	prefix := '--${key}:'
	for i in 1 .. os.args.len {
		if os.args[i].starts_with(prefix) {
			return os.args[i][prefix.len..]
		}
	}
	return fallback
}

fn main() {
	endpoint := arg_value('endpoint', 'ipc:cross')
	app_name := arg_value('app', 'demo')
	seconds := arg_value('seconds', '0').f64()
	verbose := arg_value('verbose', '1') != '0'
	runtime := arg_value('runtime', os.getenv('LF_RUNTIME'))

	if !lingofuse.load_runtime(runtime) {
		eprintln('[FATAL] cannot load LingoFuse runtime: ${lingofuse.last_error()}')
		exit(2)
	}
	println('=== Cross Node (Worker, V) ===')

	lingofuse.set_quiet(true)
	// A node is a client; several nodes may share a host, and a node may start
	// before the coordinator, so PrepareDone must not block waiting for it.
	lingofuse.set_overlap_connection(true)
	lingofuse.set_wait_connection_ready_ok(false)
	lingofuse.set_wait_connection_timeout(15000)
	lingofuse.reset_prepare()

	mut fw := lingofuse.new_framework()
	app := fw.new_app(app_name, 'V worker node')
	fw.register_call(app, 'add', 'add(int32 a, int32 b) -> int32', fn [verbose] (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
		a := inp.read_i32()
		b := inp.read_i32()
		out.write_i32(a + b)
		if verbose {
			println('[Node] add(${a}, ${b}) = ${a + b}')
		}
	})
	fw.register_call(app, 'inv_seri', 'inv_seri() -> reversed typed sequence', fn [verbose] (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
		b := inp.read_u8()
		w := inp.read_u16()
		c := inp.read_u32()
		uv := inp.read_u64()
		s := inp.read_string()
		f := inp.read_f32()
		if verbose {
			println('[Node] inv_seri received: [${b}, ${w}, ${c}, ${uv}, "${s}", ${f}]')
		}
		out.write_f32(f)
		out.write_string(s)
		out.write_u64(uv)
		out.write_u32(c)
		out.write_u16(w)
		out.write_u8(b)
		if verbose {
			println('[Node] inv_seri replied:  [${f}, "${s}", ${uv}, ${c}, ${w}, ${b}]')
		}
	})

	if lingofuse.prepare_client(endpoint, app) < 0 {
		eprintln('[FATAL] prepare_client rejected ${endpoint}')
		exit(1)
	}
	if !lingofuse.prepare_done() && !lingofuse.main_thread_active() {
		eprintln('[FATAL] prepare_done failed')
		exit(1)
	}
	println("[Node] registered 'add' and 'inv_seri' under application '${app_name}'")
	println('[Node] online on ${endpoint}')

	if seconds > 0 {
		fw.pump_for(seconds)
	} else {
		for lingofuse.main_thread_active() {
			_ = fw.pump_once(100)
		}
	}
	println('[Node] shutting down...')
	lingofuse.exit_main_thread()
	app.close()
	lingofuse.shutdown()
	println('[Node] bye.')
}