//// test_unit.gleam -- in-process unit tests for the Gleam LingoFuse binding.
////
//// No network is started.  Local API dispatch uses lingofuse.local_call /
//// local_notify, which call the registered handler table directly (same
//// semantics as the R / Julia bindings).  Prints a [RESULT] line and exits
//// non-zero when any assertion failed.

import lingofuse

pub fn main() {
  let runtime = lingofuse.env("LF_RUNTIME", "")
  lingofuse.println("=== LingoFuse Gleam binding -- unit tests ===")
  let passed = lingofuse.cell_new(0)
  let failed = lingofuse.cell_new(0)
  let check = fn(cond: Bool, name: String) -> Nil {
    case cond {
      True -> {
        lingofuse.println("[PASS] " <> name)
        lingofuse.cell_set(passed, lingofuse.cell_get(passed) + 1)
      }
      False -> {
        lingofuse.println("[FAIL] " <> name)
        lingofuse.cell_set(failed, lingofuse.cell_get(failed) + 1)
      }
    }
  }

  check(lingofuse.load_runtime(runtime), "runtime loads (" <> lingofuse.last_error() <> ")")
  check(
    lingofuse.str_len(lingofuse.bridge_version()) > 0,
    "bridge version reported",
  )
  check(lingofuse.is_loaded(), "is_loaded is true")

  // --- typed data handle round trip ----------------------------------------
  {
    let h = lingofuse.new_data("types")
    check(lingofuse.write_i8(h, -8), "write i8")
    check(lingofuse.write_u8(h, 254), "write u8")
    check(lingofuse.write_i16(h, -12345), "write i16")
    check(lingofuse.write_u16(h, 43981), "write u16")
    check(lingofuse.write_i32(h, -123456789), "write i32")
    check(lingofuse.write_u32(h, 3735928559), "write u32")
    check(lingofuse.write_i64(h, -123456789012345), "write i64")
    check(lingofuse.write_u64(h, 81985529216486895), "write u64")
    check(lingofuse.write_f32(h, 2.75), "write f32")
    check(lingofuse.write_f64(h, 3.141592653589793), "write f64")
    let text = "hello-中文-lf"
    check(lingofuse.write_string(h, text), "write string")
    let uid = lingofuse.seq_bytes(1, 32)
    check(lingofuse.write_uid(h, uid), "write uid")

    let expected =
      1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + lingofuse.str_len(text) + 1 + 32
    check(
      lingofuse.data_size(h) == expected,
      "payload size is exactly "
      <> lingofuse.int_to_str(expected)
      <> " bytes (got "
      <> lingofuse.int_to_str(lingofuse.data_size(h))
      <> ")",
    )
    check(lingofuse.data_pos(h) == expected, "position advanced to the end")

    lingofuse.set_pos(h, 0)
    check(lingofuse.read_i8(h) == Ok(-8), "read i8")
    check(lingofuse.read_u8(h) == Ok(254), "read u8")
    check(lingofuse.read_i16(h) == Ok(-12345), "read i16")
    check(lingofuse.read_u16(h) == Ok(43981), "read u16")
    check(lingofuse.read_i32(h) == Ok(-123456789), "read i32")
    check(lingofuse.read_u32(h) == Ok(3735928559), "read u32")
    check(lingofuse.read_i64(h) == Ok(-123456789012345), "read i64")
    check(lingofuse.read_u64(h) == Ok(81985529216486895), "read u64")
    check(lingofuse.read_f32(h) == Ok(2.75), "read f32")
    check(lingofuse.read_f64(h) == Ok(3.141592653589793), "read f64")
    check(lingofuse.read_string(h) == text, "read string (UTF-8 preserved)")
    check(lingofuse.read_uid(h) == uid, "read uid")
    check(lingofuse.data_pos(h) == expected, "cursor at the end after reads")
    lingofuse.close_data(h)
  }

  // --- wire format corner cases ----------------------------------------------
  {
    let h = lingofuse.new_data("empty")
    check(lingofuse.write_string(h, ""), "write empty string")
    check(lingofuse.data_size(h) == 1, "empty string is a single NUL byte")
    lingofuse.set_pos(h, 0)
    check(lingofuse.read_string(h) == "", "read empty string")
    lingofuse.close_data(h)
  }
  {
    // No NUL terminator: the reader must return all remaining bytes and move
    // the cursor to size + 1 (fault tolerant contract shared with Pascal).
    let h = lingofuse.new_data("nul")
    let raw = lingofuse.seq_bytes(0x4A, 1) <> "SON"
    check(lingofuse.write_bytes_z(h, raw), "write raw bytes")
    lingofuse.set_size(h, 4)
    lingofuse.set_pos(h, 0)
    let s = lingofuse.read_string(h)
    check(
      s == "JSON",
      "fault tolerant read without NUL returns remaining bytes (" <> s <> ")",
    )
    check(
      lingofuse.data_pos(h) == 5,
      "cursor moved to size + 1 (got " <> lingofuse.int_to_str(lingofuse.data_pos(h)) <> ")",
    )
    lingofuse.close_data(h)
  }
  {
    // Two consecutive strings: the cursor must stop right after the first NUL.
    let h = lingofuse.new_data("seq")
    let _ = lingofuse.write_string(h, "first")
    let _ = lingofuse.write_string(h, "second")
    lingofuse.set_pos(h, 0)
    check(lingofuse.read_string(h) == "first", "first of two strings")
    check(lingofuse.read_string(h) == "second", "second of two strings")
    lingofuse.close_data(h)
  }
  {
    let h = lingofuse.new_data_permanent("perm")
    let _ = lingofuse.write_i32(h, 42)
    lingofuse.set_pos(h, 0)
    check(lingofuse.read_i32(h) == Ok(42), "permanent handle round trip")
    lingofuse.close_data(h)
  }

  // --- side data on a self-created handle is zero / empty --------------------
  {
    let h = lingofuse.new_data("side")
    check(
      lingofuse.p2p_uid(h) == lingofuse.zero_bytes(32),
      "p2p_uid on a non-input handle is zero-filled",
    )
    check(
      lingofuse.p2p_name(h) == "",
      "p2p_name on a non-input handle is empty",
    )
    lingofuse.close_data(h)
  }

  // --- app handle, registration, local dispatch -------------------------------
  {
    let fw0 = lingofuse.new_framework()
    let app = lingofuse.new_app("gleam_unit_app", "Gleam unit test app")
    check(!lingofuse.app_is_nil(app), "app handle created")
    check(lingofuse.app_name(app) == "gleam_unit_app", "app name read back")

    let #(reg_add, fw1) =
      lingofuse.register_call(fw0, app, "add", "a+b", fn(inp, out) {
        let a =
          case lingofuse.read_i32(inp) {
            Ok(v) -> v
            Error(_) -> 0
          }
        let b =
          case lingofuse.read_i32(inp) {
            Ok(v) -> v
            Error(_) -> 0
          }
        let _ = lingofuse.write_i32(out, a + b)
        Nil
      })
    check(reg_add, "register call add")
    let #(reg_dup, fw2) =
      lingofuse.register_call(fw1, app, "add", "duplicate", fn(_inp, _out) {
        Nil
      })
    check(!reg_dup, "duplicate registration rejected")

    let notify_state = lingofuse.cell_new(0)
    let #(reg_ping, fw3) =
      lingofuse.register_notify(fw2, app, "ping", "one-way", fn(inp) {
        case lingofuse.read_i32(inp) {
          Ok(v) -> lingofuse.cell_set(notify_state, v)
          Error(_) -> Nil
        }
      })
    check(reg_ping, "register notify ping")

    let p = lingofuse.new_data("add")
    let _ = lingofuse.write_i32(p, 5)
    let _ = lingofuse.write_i32(p, 7)
    lingofuse.set_pos(p, 0)
    let r = lingofuse.local_call(fw3, app, p)
    let sum =
      case lingofuse.read_i32(r) {
        Ok(v) -> v
        Error(_) -> -1
      }
    check(
      lingofuse.data_size(r) == 4 && sum == 12,
      "local_call add(5, 7) == 12",
    )
    lingofuse.close_data(r)
    lingofuse.close_data(p)

    let n = lingofuse.new_data("ping")
    let _ = lingofuse.write_i32(n, 99)
    lingofuse.set_pos(n, 0)
    lingofuse.local_notify(fw3, app, n)
    check(
      lingofuse.cell_get(notify_state) == 99,
      "local_notify delivered value 99",
    )
    lingofuse.close_data(n)

    // Case-insensitive API name lookup in the local dispatcher.
    let p2 = lingofuse.new_data("ADD")
    let _ = lingofuse.write_i32(p2, 1)
    let _ = lingofuse.write_i32(p2, 2)
    lingofuse.set_pos(p2, 0)
    let r2 = lingofuse.local_call(fw3, app, p2)
    let sum2 =
      case lingofuse.read_i32(r2) {
        Ok(v) -> v
        Error(_) -> -1
      }
    check(sum2 == 3, "local_call is case-insensitive on API name")
    lingofuse.close_data(r2)
    lingofuse.close_data(p2)

    check(lingofuse.unregister(app, "ping"), "unregister ping succeeds")
    let #(reg_p2p, fw4) =
      lingofuse.register_p2p_call(fw3, "gleam_p2p_probe", "p2p probe", fn(_inp, out) {
        let _ = lingofuse.write_i32(out, 7)
        Nil
      })
    let _ = fw4
    check(reg_p2p, "register_p2p_call accepted")
    check(lingofuse.unregister_p2p("gleam_p2p_probe"), "unregister_p2p succeeds")

    lingofuse.close_app(app)
  }

  // --- options ----------------------------------------------------------------
  {
    lingofuse.set_quiet(True)
    check(lingofuse.get_bool_option("Quiet"), "Quiet option round trip (true)")
    lingofuse.set_overlap_connection(True)
    check(
      lingofuse.get_bool_option("Overlap_Connection"),
      "Overlap_Connection option round trip",
    )
    lingofuse.set_wait_connection_timeout(12345)
    check(
      lingofuse.get_option("Wait_Connection_Timeout") == "12345",
      "Wait_Connection_Timeout option round trip",
    )
    lingofuse.set_p2p_name("gleam-unit-p2p")
    check(
      lingofuse.get_option("LF_P2P_name") == "gleam-unit-p2p",
      "LF_P2P_name option round trip",
    )
  }

  // --- queries on an unprepared process ---------------------------------------
  check(
    !lingofuse.check_app("definitely_not_there"),
    "check_app false for unknown app",
  )
  check(
    !lingofuse.wait_for_api("definitely_not_there", "add", 300),
    "wait_for_api times out on unknown app",
  )
  check(
    !lingofuse.check_uid(lingofuse.zero_bytes(32)),
    "check_uid false for null uid",
  )

  lingofuse.shutdown()
  lingofuse.println(
    "[RESULT] passed="
    <> lingofuse.int_to_str(lingofuse.cell_get(passed))
    <> " failed="
    <> lingofuse.int_to_str(lingofuse.cell_get(failed)),
  )
  case lingofuse.cell_get(failed) > 0 {
    True -> lingofuse.halt(1)
    False -> Nil
  }
}