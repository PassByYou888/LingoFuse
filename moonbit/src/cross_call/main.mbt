// cross_call.mbt -- client / verifier of the cross-language demo (MoonBit).
//
// Calls a live worker node (in any language) and verifies:
//   1. wait_for_api sees 'demo.add' on the cached mesh view;
//   2. 20 synchronous add calls produce the right sum;
//   3. inv_seri round-trips every scalar type + UTF-8 string in reverse order;
//   4. an async add call arrives through the event queue with tag 77;
//   5. a call to an unknown app fails softly (empty handle, size 0).
//
// Positional arguments:
//   cross_call.exe <endpoint> <app_name> <runtime_dir>

struct Reporter {
  mut passed : Int32
  mut failed : Int32
}

fn new_reporter() -> Reporter {
  { passed: 0, failed: 0 }
}

fn Reporter::check(self : Reporter, cond : Bool, name : String) -> Unit {
  if cond {
    println("[PASS] " + name)
    self.passed = self.passed + 1
  } else {
    println("[FAIL] " + name)
    self.failed = self.failed + 1
  }
}

fn arg_or(args : Array[String], idx : Int32, fallback : String) -> String {
  if idx < args.length() && args[idx] != "" {
    args[idx]
  } else {
    fallback
  }
}

fn main {
  let args = @env.args()
  let endpoint = arg_or(args, 1, "ipc:cross")
  let app_name = arg_or(args, 2, "demo")
  let runtime = arg_or(args, 3, "")
  if !@lingofuse.load_runtime(runtime) {
    eprintln("[FATAL] cannot load LingoFuse runtime: " + @lingofuse.last_error())
    return
  }
  println("=== Cross Call (Client, MoonBit) ===")
  @lingofuse.set_quiet(true)
  @lingofuse.set_overlap_connection(true)
  @lingofuse.set_wait_connection_ready_ok(true)
  @lingofuse.set_wait_connection_timeout(15000)
  @lingofuse.reset_prepare()

  let rep = new_reporter()
  let fw = @lingofuse.new_framework()

  rep.check(@lingofuse.prepare_client_no_app(endpoint) >= 0, "prepare_client accepted " + endpoint)
  rep.check(@lingofuse.prepare_done() || @lingofuse.main_thread_active(), "prepare_done started the framework")
  rep.check(@lingofuse.main_thread_active(), "simulated main thread is running")
  rep.check(@lingofuse.wait_for_api(app_name, "add", 20000), "wait_for_api saw '" + app_name + ".add'")
  rep.check(@lingofuse.check_app(app_name), "check_app reports the application")
  rep.check(@lingofuse.check_api(app_name, "add"), "check_api reports the API")

  // --- 20 synchronous add calls ---------------------------------------------
  let mut ok_count : Int32 = 0
  for i in 1..<21 {
    let p = @lingofuse.new_data_handle("add")
    let _ = p.write_i32(i)
    let _ = p.write_i32(i * 10)
    let r = @lingofuse.call(app_name, p, 5000)
    if r.size() == 4 && r.read_i32() == i + i * 10 {
      ok_count = ok_count + 1
    }
    r.close()
    p.close()
  }
  rep.check(ok_count == 20, "20/20 add requests returned the right sum")

  // --- inv_seri round trip --------------------------------------------------
  let s = "端到端-中文-ok"
  let p = @lingofuse.new_data_handle("inv_seri")
  let _ = p.write_u8(0xFE)
  let _ = p.write_u16(0xABCD)
  let _ = p.write_u32(-559038737)
  let _ = p.write_u64(81985529216486895)
  let _ = p.write_string(s)
  let _ = p.write_f32(2.75)
  let r = @lingofuse.call(app_name, p, 5000)
  rep.check(r.size() > 0, "inv_seri returned a payload")
  if r.size() > 0 {
    rep.check(r.read_f32() == 2.75, "inv_seri: float32 preserved")
    rep.check(r.read_string() == s, "inv_seri: UTF-8 string preserved")
    rep.check(r.read_u64() == 81985529216486895, "inv_seri: uint64 preserved")
    rep.check(r.read_u32() == -559038737, "inv_seri: uint32 preserved")
    rep.check(r.read_u16() == 0xABCD, "inv_seri: uint16 preserved")
    rep.check(r.read_u8() == 0xFE, "inv_seri: uint8 preserved")
  }
  r.close()
  p.close()

  // --- async call through the event queue -----------------------------------
  let pa = @lingofuse.new_data_handle("add")
  let _ = pa.write_i32(100)
  let _ = pa.write_i32(23)
  let async_ok : Array[Bool] = [false]
  let rc = fw.send_async(app_name, pa, 77, (tag, res) => {
    if tag == 77 && res.size() == 4 && res.read_i32() == 123 {
      async_ok[0] = true
    }
  })
  rep.check(rc == 1, "async call submitted")
  if rc == 1 {
    let end = @lingofuse.now_ms() + 5000
    while !async_ok[0] && @lingofuse.now_ms() < end {
      let _ = fw.pump_once(50)
    }
  }
  rep.check(async_ok[0], "async add(100, 23) == 123 delivered via event queue")
  pa.close()

  // --- an unreachable target fails softly -----------------------------------
  let pu = @lingofuse.new_data_handle("add")
  let _ = pu.write_i32(1)
  let _ = pu.write_i32(2)
  let ru = @lingofuse.call("NoSuchApplication_XYZ", pu, 800)
  rep.check(ru.size() == 0, "call to unknown app returns an empty handle")
  ru.close()
  pu.close()

  @lingofuse.exit_main_thread()
  @lingofuse.shutdown()
  println("[RESULT] passed=\{rep.passed} failed=\{rep.failed}")
}