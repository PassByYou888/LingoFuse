// In-process unit tests for the MoonBit LingoFuse binding.
// No network is started here; cross-process dispatch is covered by test.ps1.
//
// Usage: test_unit.exe <runtime_dir>
//   <runtime_dir> is the directory containing LingoFuse64.dll (or empty to
//   fall back to LF_RUNTIME).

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

fn positional_or_env(idx : Int32, env_key : String, fallback : String) -> String {
  let args = @env.args()
  if idx < args.length() && args[idx] != "" {
    return args[idx]
  }
  match @env.get_env_var(env_key) {
    Some(v) => if v == "" { fallback } else { v }
    None => fallback
  }
}

fn main {
  let rt = positional_or_env(1, "LF_RUNTIME", "")
  println("=== LingoFuse MoonBit binding -- unit tests ===")
  let rep = new_reporter()
  rep.check(@lingofuse.load_runtime(rt), "runtime loads (" + @lingofuse.last_error() + ")")
  rep.check(@lingofuse.bridge_version().length() > 0, "bridge version reported")
  rep.check(@lingofuse.is_loaded(), "is_loaded is true")
  rep.check(@lingofuse.runtime_version().length() > 0, "runtime version reported")

  // --- typed data handle round trip -----------------------------------------
  let h = @lingofuse.new_data_handle("types")
  rep.check(h.write_i8(-8), "write i8")
  rep.check(h.write_u8(0xFE), "write u8")
  rep.check(h.write_i16(-12345), "write i16")
  rep.check(h.write_u16(0xABCD), "write u16")
  rep.check(h.write_i32(-123456789), "write i32")
  rep.check(h.write_u32(-559038737), "write u32 (0xDEADBEEF)")
  rep.check(h.write_i64(-123456789012345), "write i64")
  rep.check(h.write_u64(81985529216486895), "write u64 (0x0123456789ABCDEF)")
  rep.check(h.write_f32(2.75), "write f32")
  rep.check(h.write_f64(3.141592653589793), "write f64")
  let text = "hello-中文-lf"
  rep.check(h.write_string(text), "write string")
  let uid = b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x0C\x0D\x0E\x0F\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1A\x1B\x1C\x1D\x1E\x1F\x20"
  rep.check(h.write_uid(uid), "write uid")
  let expected : Int64 = 42 + 15 + 1 + 32
  rep.check(h.size() == expected, "payload size is exactly 90 bytes (got \{h.size()})")
  rep.check(h.pos() == expected, "position advanced to the end")
  h.set_pos(0)
  rep.check(h.read_i8() == -8, "read i8")
  rep.check(h.read_u8() == 0xFE, "read u8")
  rep.check(h.read_i16() == -12345, "read i16")
  rep.check(h.read_u16() == 0xABCD, "read u16")
  rep.check(h.read_i32() == -123456789, "read i32")
  rep.check(h.read_u32() == -559038737, "read u32 (0xDEADBEEF)")
  rep.check(h.read_i64() == -123456789012345, "read i64")
  rep.check(h.read_u64() == 81985529216486895, "read u64 (0x0123456789ABCDEF)")
  rep.check(h.read_f32() == 2.75, "read f32")
  rep.check(h.read_f64() == 3.141592653589793, "read f64")
  rep.check(h.read_string() == text, "read string (UTF-8 preserved)")
  let back = h.read_uid()
  let mut uid_ok = back.length() == 32 && @lingofuse.last_read_ok()
  if uid_ok {
    for i in 0..<32 {
      if back[i].to_int() != i + 1 {
        uid_ok = false
      }
    }
  }
  rep.check(uid_ok, "read uid")
  rep.check(h.pos() == expected, "cursor at the end after reads")
  h.close()

  // --- wire format corner cases ---------------------------------------------
  let he = @lingofuse.new_data_handle("empty")
  rep.check(he.write_string(""), "write empty string")
  rep.check(he.size() == 1, "empty string is a single NUL byte")
  he.set_pos(0)
  rep.check(he.read_string() == "", "read empty string")
  he.close()

  let hn = @lingofuse.new_data_handle("nul")
  let raw = b"\x4A\x53\x4F\x4E"
  let _ = hn.write_bytes_z(raw)
  hn.set_size(4)
  hn.set_pos(0)
  let s = hn.read_string()
  rep.check(s == "JSON", "fault tolerant read without NUL returns remaining bytes (" + s + ")")
  rep.check(hn.pos() == 5, "cursor moved to size + 1 (got \{hn.pos()})")
  hn.close()

  let hs = @lingofuse.new_data_handle("seq")
  let _ = hs.write_string("first")
  let _ = hs.write_string("second")
  hs.set_pos(0)
  rep.check(hs.read_string() == "first", "first of two strings")
  rep.check(hs.read_string() == "second", "second of two strings")
  hs.close()

  let hp = @lingofuse.new_data_handle_permanent("perm")
  let _ = hp.write_i32(42)
  hp.set_pos(0)
  rep.check(hp.read_i32() == 42, "permanent handle round trip")
  hp.close()

  // --- side data on a self-created handle is the documented zero value ------
  let hz = @lingofuse.new_data_handle("side")
  let side_uid = hz.p2p_uid()
  let mut all_zero = side_uid.length() == 32
  if all_zero {
    for i in 0..<32 {
      if side_uid[i].to_int() != 0 {
        all_zero = false
      }
    }
  }
  rep.check(all_zero, "p2p_uid on a non-input handle is zero-filled")
  rep.check(hz.p2p_name() == "", "p2p_name on a non-input handle is empty")
  hz.close()

  // --- app handle, registration, local dispatch -----------------------------
  let fw = @lingofuse.new_framework()
  let app = fw.new_app("moonbit_unit_app", "MoonBit unit test app")
  rep.check(!app.is_nil(), "app handle created")
  rep.check(app.name_from_lib() == "moonbit_unit_app", "app name read back")

  rep.check(
    fw.register_call(app, "add", "a+b", (inp, out) => {
      let a = inp.read_i32()
      let b = inp.read_i32()
      let _ = out.write_i32(a + b)
    }),
    "register call add",
  )
  rep.check(
    !fw.register_call(app, "add", "duplicate", (inp, out) => {
      let _ = inp
      let _ = out
    }),
    "duplicate registration rejected",
  )

  let notify_state : Array[Int32] = [0]
  rep.check(
    fw.register_notify(app, "ping", "one-way", (inp) => {
      notify_state[0] = inp.read_i32()
    }),
    "register notify ping",
  )

  let p = @lingofuse.new_data_handle("add")
  let _ = p.write_i32(5)
  let _ = p.write_i32(7)
  p.set_pos(0)
  let r = fw.local_call(app, p)
  rep.check(r.size() == 4 && r.read_i32() == 12, "local_call add(5, 7) == 12")
  r.close()
  p.close()

  let n = @lingofuse.new_data_handle("ping")
  let _ = n.write_i32(99)
  n.set_pos(0)
  fw.local_notify(app, n)
  rep.check(notify_state[0] == 99, "local_notify delivered value 99")
  n.close()

  // Case-insensitive API name lookup in the local dispatcher.
  let p2 = @lingofuse.new_data_handle("ADD")
  let _ = p2.write_i32(1)
  let _ = p2.write_i32(2)
  p2.set_pos(0)
  let r2 = fw.local_call(app, p2)
  rep.check(r2.read_i32() == 3, "local_call is case-insensitive on API name")
  r2.close()
  p2.close()

  rep.check(fw.unregister(app, "ping"), "unregister ping succeeds")
  rep.check(
    fw.register_p2p_call("moonbit_p2p_probe", "p2p probe", (inp, out) => {
      let _ = inp
      let _ = out.write_i32(7)
    }),
    "register_p2p_call accepted",
  )
  rep.check(fw.unregister_p2p("moonbit_p2p_probe"), "unregister_p2p succeeds")

  // --- options ---------------------------------------------------------------
  @lingofuse.set_quiet(true)
  rep.check(@lingofuse.get_bool_option("Quiet"), "Quiet option round trip (true)")
  @lingofuse.set_overlap_connection(true)
  rep.check(@lingofuse.get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip")
  @lingofuse.set_wait_connection_timeout(12345)
  rep.check(@lingofuse.get_option("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip")
  @lingofuse.set_p2p_name("moonbit-unit-p2p")
  rep.check(@lingofuse.get_option("LF_P2P_name") == "moonbit-unit-p2p", "LF_P2P_name option round trip")

  // --- queries on an unprepared process --------------------------------------
  rep.check(!@lingofuse.check_app("definitely_not_there"), "check_app false for unknown app")
  rep.check(!@lingofuse.wait_for_api("definitely_not_there", "add", 300), "wait_for_api times out on unknown app")
  let zero_uid = b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  rep.check(!@lingofuse.check_uid(zero_uid), "check_uid false for null uid")
  rep.check(!@lingofuse.check_uid(b"\x01\x02"), "check_uid rejects short uid")

  app.close()
  @lingofuse.unload_runtime()
  println("[RESULT] passed=\{rep.passed} failed=\{rep.failed}")
}