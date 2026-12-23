//// cross_call.gleam -- client / verifier of the cross-language demo (Gleam).
////
//// Calls a live worker node (in any language) and verifies:
////   1. wait_for_api sees 'demo.add' on the cached mesh view;
////   2. 20 synchronous add calls produce the right sum;
////   3. inv_seri round-trips every scalar type + UTF-8 string in reverse order;
////   4. an async add call arrives through the event queue with tag 77;
////   5. a call to an unknown app fails softly (empty handle, size 0).
////
//// Usage:
////   cross_call --endpoint:ipc:cross --app:demo [--runtime:<dir>]

import lingofuse

pub fn main() {
  let endpoint = lingofuse.arg_value("endpoint", "ipc:cross")
  let app_name = lingofuse.arg_value("app", "demo")
  let runtime = lingofuse.arg_value("runtime", lingofuse.env("LF_RUNTIME", ""))

  case lingofuse.load_runtime(runtime) {
    False -> {
      lingofuse.println(
        "[FATAL] cannot load LingoFuse runtime: " <> lingofuse.last_error(),
      )
      lingofuse.halt(2)
    }
    True -> Nil
  }
  lingofuse.println("=== Cross Call (Client, Gleam) ===")
  lingofuse.set_quiet(True)
  lingofuse.set_overlap_connection(True)
  lingofuse.set_wait_connection_ready_ok(True)
  lingofuse.set_wait_connection_timeout(15000)
  lingofuse.reset_prepare()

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
  let fw0 = lingofuse.new_framework()

  check(
    lingofuse.prepare_client_no_app(endpoint) >= 0,
    "prepare_client accepted " <> endpoint,
  )
  check(
    lingofuse.prepare_done() || lingofuse.main_thread_active(),
    "prepare_done started the framework",
  )
  check(lingofuse.main_thread_active(), "simulated main thread is running")
  check(
    lingofuse.wait_for_api(app_name, "add", 20000),
    "wait_for_api saw '" <> app_name <> ".add'",
  )
  check(lingofuse.check_app(app_name), "check_app reports the application")
  check(lingofuse.check_api(app_name, "add"), "check_api reports the API")

  // --- 20 synchronous add calls ---------------------------------------------
  let ok_count = lingofuse.cell_new(0)
  add_loop(app_name, 1, 21, ok_count)
  check(
    lingofuse.cell_get(ok_count) == 20,
    "20/20 add requests returned the right sum",
  )

  // --- inv_seri round trip ---------------------------------------------------
  let s = "端到端-中文-ok"
  let p = lingofuse.new_data("inv_seri")
  let _ = lingofuse.write_u8(p, 254)
  let _ = lingofuse.write_u16(p, 43981)
  let _ = lingofuse.write_u32(p, 3735928559)
  let _ = lingofuse.write_u64(p, 81985529216486895)
  let _ = lingofuse.write_string(p, s)
  let _ = lingofuse.write_f32(p, 2.75)
  let r = lingofuse.call(app_name, p, 5000)
  check(lingofuse.data_size(r) > 0, "inv_seri returned a payload")
  case lingofuse.data_size(r) > 0 {
    True -> {
      check(lingofuse.read_f32(r) == Ok(2.75), "inv_seri: float32 preserved")
      check(
        lingofuse.read_string(r) == s,
        "inv_seri: UTF-8 string preserved",
      )
      check(
        lingofuse.read_u64(r) == Ok(81985529216486895),
        "inv_seri: uint64 preserved",
      )
      check(
        lingofuse.read_u32(r) == Ok(3735928559),
        "inv_seri: uint32 preserved",
      )
      check(lingofuse.read_u16(r) == Ok(43981), "inv_seri: uint16 preserved")
      check(lingofuse.read_u8(r) == Ok(254), "inv_seri: uint8 preserved")
    }
    False -> Nil
  }
  lingofuse.close_data(r)
  lingofuse.close_data(p)

  // --- async call through the event queue ------------------------------------
  let pa = lingofuse.new_data("add")
  let _ = lingofuse.write_i32(pa, 100)
  let _ = lingofuse.write_i32(pa, 23)
  let async_ok = lingofuse.cell_new(False)
  let #(rc, fw1) =
    lingofuse.send_async(fw0, app_name, pa, 77, fn(tag, res) {
      let good =
        case lingofuse.read_i32(res) {
          Ok(v) -> tag == 77 && lingofuse.data_size(res) == 4 && v == 123
          Error(_) -> False
        }
      case good {
        True -> lingofuse.cell_set(async_ok, True)
        False -> Nil
      }
    })
  check(rc, "async call submitted")
  case rc {
    True -> wait_async(fw1, async_ok, lingofuse.now_ms() + 5000)
    False -> Nil
  }
  check(
    lingofuse.cell_get(async_ok),
    "async add(100, 23) == 123 delivered via event queue",
  )
  lingofuse.close_data(pa)

  // --- an unreachable target fails softly ------------------------------------
  let pu = lingofuse.new_data("add")
  let _ = lingofuse.write_i32(pu, 1)
  let _ = lingofuse.write_i32(pu, 2)
  let ru = lingofuse.call("NoSuchApplication_XYZ", pu, 800)
  check(
    lingofuse.data_size(ru) == 0,
    "call to unknown app returns an empty handle",
  )
  lingofuse.close_data(ru)
  lingofuse.close_data(pu)

  lingofuse.exit_main_thread()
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

fn add_loop(app_name: String, i: Int, limit: Int, ok_count: lingofuse.Cell(Int)) -> Nil {
  case i >= limit {
    True -> Nil
    False -> {
      let p = lingofuse.new_data("add")
      let _ = lingofuse.write_i32(p, i)
      let _ = lingofuse.write_i32(p, i * 10)
      let r = lingofuse.call(app_name, p, 5000)
      let good =
        case lingofuse.read_i32(r) {
          Ok(v) -> lingofuse.data_size(r) == 4 && v == i + i * 10
          Error(_) -> False
        }
      case good {
        True -> lingofuse.cell_set(ok_count, lingofuse.cell_get(ok_count) + 1)
        False -> Nil
      }
      lingofuse.close_data(r)
      lingofuse.close_data(p)
      add_loop(app_name, i + 1, limit, ok_count)
    }
  }
}

fn wait_async(fw: lingofuse.Framework, flag: lingofuse.Cell(Bool), end: Int) -> Nil {
  case lingofuse.cell_get(flag) {
    True -> Nil
    False ->
      case lingofuse.now_ms() >= end {
        True -> Nil
        False -> {
          let _ = lingofuse.pump_once(fw, 50)
          wait_async(fw, flag, end)
        }
      }
  }
}