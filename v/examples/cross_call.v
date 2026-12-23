module main

// -----------------------------------------------------------------------------
// cross_call.v -- client / verifier of the cross-language demo (V).
//
// Calls a live worker node (in any language) and verifies:
//   1. wait_for_api sees 'demo.add' on the cached mesh view;
//   2. 20 synchronous add calls produce the right sum;
//   3. inv_seri round-trips every scalar type + UTF-8 string in reverse order;
//   4. an async add call arrives through the event queue with tag 77;
//   5. a call to an unknown app fails softly (empty handle, size 0).
//
// Usage:
//   cross_call --endpoint:ipc:cross --app:demo [--runtime:<dir>]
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

struct Reporter {
mut:
	passed int
	failed int
}

struct AsyncState {
mut:
	value bool
}

fn (mut r Reporter) check(cond bool, name string) {
	if cond {
		println('[PASS] ${name}')
		r.passed++
	} else {
		println('[FAIL] ${name}')
		r.failed++
	}
}

fn main() {
	endpoint := arg_value('endpoint', 'ipc:cross')
	app_name := arg_value('app', 'demo')
	runtime := arg_value('runtime', os.getenv('LF_RUNTIME'))

	if !lingofuse.load_runtime(runtime) {
		eprintln('[FATAL] cannot load LingoFuse runtime: ${lingofuse.last_error()}')
		exit(2)
	}
	println('=== Cross Call (Client, V) ===')
	lingofuse.set_quiet(true)
	lingofuse.set_overlap_connection(true)
	lingofuse.set_wait_connection_ready_ok(true)
	lingofuse.set_wait_connection_timeout(15000)
	lingofuse.reset_prepare()

	mut rep := Reporter{}
	mut fw := lingofuse.new_framework()

	rep.check(lingofuse.prepare_client_no_app(endpoint) >= 0, 'prepare_client accepted ${endpoint}')
	rep.check(lingofuse.prepare_done() || lingofuse.main_thread_active(), 'prepare_done started the framework')
	rep.check(lingofuse.main_thread_active(), 'simulated main thread is running')
	rep.check(lingofuse.wait_for_api(app_name, 'add', 20000), "wait_for_api saw '${app_name}.add'")
	rep.check(lingofuse.check_app(app_name), 'check_app reports the application')
	rep.check(lingofuse.check_api(app_name, 'add'), 'check_api reports the API')

	// --- 20 synchronous add calls --------------------------------------------
	mut ok_count := 0
	for i in 1 .. 21 {
		p := lingofuse.new_data_handle('add')
		p.write_i32(i32(i))
		p.write_i32(i32(i * 10))
		r := lingofuse.call(app_name, p, 5000)
		if r.size() == 4 && r.read_i32() == i32(i + i * 10) {
			ok_count++
		}
		r.close()
		p.close()
	}
	rep.check(ok_count == 20, '20/20 add requests returned the right sum')

	// --- inv_seri round trip --------------------------------------------------
	s := '端到端-中文-ok'
	p := lingofuse.new_data_handle('inv_seri')
	p.write_u8(0xFE)
	p.write_u16(0xABCD)
	p.write_u32(0xDEADBEEF)
	p.write_u64(0x0123456789ABCDEF)
	p.write_string(s)
	p.write_f32(f32(2.75))
	r := lingofuse.call(app_name, p, 5000)
	rep.check(r.size() > 0, 'inv_seri returned a payload')
	if r.size() > 0 {
		rep.check(r.read_f32() == f32(2.75), 'inv_seri: float32 preserved')
		rep.check(r.read_string() == s, 'inv_seri: UTF-8 string preserved')
		rep.check(r.read_u64() == u64(0x0123456789ABCDEF), 'inv_seri: uint64 preserved')
		rep.check(r.read_u32() == u32(0xDEADBEEF), 'inv_seri: uint32 preserved')
		rep.check(r.read_u16() == u16(0xABCD), 'inv_seri: uint16 preserved')
		rep.check(r.read_u8() == u8(0xFE), 'inv_seri: uint8 preserved')
	}
	r.close()
	p.close()

	// --- async call through the event queue -----------------------------------
	pa := lingofuse.new_data_handle('add')
	pa.write_i32(100)
	pa.write_i32(23)
	mut async_ok := &AsyncState{}
	rc := fw.send_async(app_name, pa, 77, fn [mut async_ok] (tag int, res lingofuse.DataHandle) {
		if tag == 77 && res.size() == 4 && res.read_i32() == 123 {
			async_ok.value = true
		}
	})
	rep.check(rc == 1, 'async call submitted')
	if rc == 1 {
		end := lingofuse.now_ms() + 5000
		for !async_ok.value && lingofuse.now_ms() < end {
			_ = fw.pump_once(50)
		}
	}
	rep.check(async_ok.value, 'async add(100, 23) == 123 delivered via event queue')
	pa.close()

	// --- an unreachable target fails softly ------------------------------------
	pu := lingofuse.new_data_handle('add')
	pu.write_i32(1)
	pu.write_i32(2)
	ru := lingofuse.call('NoSuchApplication_XYZ', pu, 800)
	rep.check(ru.size() == 0, 'call to unknown app returns an empty handle')
	ru.close()
	pu.close()

	lingofuse.exit_main_thread()
	lingofuse.shutdown()
	println('[RESULT] passed=${rep.passed} failed=${rep.failed}')
	if rep.failed > 0 {
		exit(1)
	}
}