module main

// -----------------------------------------------------------------------------
// cross_service.v -- coordinator (beacon) process of the cross-language demo.
//
// Creates the IPC endpoint (no APIs registered).  Usage:
//   cross_service --endpoint:ipc:cross --seconds:30 [--runtime:<dir>]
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
	seconds := arg_value('seconds', '0').f64()
	runtime := arg_value('runtime', os.getenv('LF_RUNTIME'))

	if !lingofuse.load_runtime(runtime) {
		eprintln('[FATAL] cannot load LingoFuse runtime: ${lingofuse.last_error()}')
		exit(2)
	}
	lingofuse.set_quiet(true)
	lingofuse.set_overlap_connection(true)
	lingofuse.reset_prepare()

	println('=== Cross Service (V) ===')
	rc := lingofuse.prepare_service(endpoint, endpoint)
	if rc < 0 {
		eprintln('[FATAL] prepare_service rejected ${endpoint}')
		exit(1)
	}
	if !lingofuse.prepare_done() && !lingofuse.main_thread_active() {
		eprintln('[FATAL] prepare_done failed')
		exit(1)
	}
	println('[Service] listening on ${endpoint}')

	if seconds > 0 {
		lingofuse.sleep_ms(int(seconds * 1000.0))
	} else {
		for lingofuse.main_thread_active() {
			lingofuse.sleep_ms(200)
		}
	}
	lingofuse.exit_main_thread()
	lingofuse.shutdown()
	println('[Service] bye.')
}