//// cross_node.gleam -- worker node of the cross-language demo (Gleam).
////
//// Registers the two wire-contract APIs every LingoFuse binding exposes:
////   add      (int32 a, int32 b)                                    -> int32
////   inv_seri (uint8, uint16, uint32, uint64, string(NUL), float32) -> reversed
////
//// Because the binding is polling based, the node's main process pumps the
//// bridge event queue (lingofuse.pump_once / pump_for) while C4 worker
//// threads enqueue requests.  Usage:
////   cross_node --endpoint:ipc:cross --app:demo --seconds:20 [--runtime:<dir>]

import lingofuse

pub fn main() {
  let endpoint = lingofuse.arg_value("endpoint", "ipc:cross")
  let app_name = lingofuse.arg_value("app", "demo")
  let seconds = lingofuse.parse_float(lingofuse.arg_value("seconds", "0"), 0.0)
  let verbose = lingofuse.arg_value("verbose", "1") != "0"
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
  lingofuse.println("=== Cross Node (Worker, Gleam) ===")

  lingofuse.set_quiet(True)
  // A node is a client; several nodes may share a host, and a node may start
  // before the coordinator, so PrepareDone must not block waiting for it.
  lingofuse.set_overlap_connection(True)
  lingofuse.set_wait_connection_ready_ok(False)
  lingofuse.set_wait_connection_timeout(15000)
  lingofuse.reset_prepare()

  let fw0 = lingofuse.new_framework()
  let app = lingofuse.new_app(app_name, "Gleam worker node")

  let #(ok_add, fw1) =
    lingofuse.register_call(
      fw0,
      app,
      "add",
      "add(int32 a, int32 b) -> int32",
      fn(inp, out) {
        let a = int_or(lingofuse.read_i32(inp), 0)
        let b = int_or(lingofuse.read_i32(inp), 0)
        let _ = lingofuse.write_i32(out, a + b)
        case verbose {
          True ->
            lingofuse.println(
              "[Node] add("
              <> lingofuse.int_to_str(a)
              <> ", "
              <> lingofuse.int_to_str(b)
              <> ") = "
              <> lingofuse.int_to_str(a + b),
            )
          False -> Nil
        }
      },
    )
  let #(ok_inv, fw2) =
    lingofuse.register_call(
      fw1,
      app,
      "inv_seri",
      "inv_seri() -> reversed typed sequence",
      fn(inp, out) {
        let b = int_or(lingofuse.read_u8(inp), 0)
        let w = int_or(lingofuse.read_u16(inp), 0)
        let c = int_or(lingofuse.read_u32(inp), 0)
        let uv = int_or(lingofuse.read_u64(inp), 0)
        let s = lingofuse.read_string(inp)
        let f = float_or(lingofuse.read_f32(inp), 0.0)
        case verbose {
          True ->
            lingofuse.println(
              "[Node] inv_seri received: ["
              <> lingofuse.int_to_str(b)
              <> ", "
              <> lingofuse.int_to_str(w)
              <> ", "
              <> lingofuse.int_to_str(c)
              <> ", "
              <> lingofuse.int_to_str(uv)
              <> ", \""
              <> s
              <> "\", "
              <> lingofuse.fmt_float(f)
              <> "]",
            )
          False -> Nil
        }
        let _ = lingofuse.write_f32(out, f)
        let _ = lingofuse.write_string(out, s)
        let _ = lingofuse.write_u64(out, uv)
        let _ = lingofuse.write_u32(out, c)
        let _ = lingofuse.write_u16(out, w)
        let _ = lingofuse.write_u8(out, b)
        case verbose {
          True ->
            lingofuse.println(
              "[Node] inv_seri replied:  ["
              <> lingofuse.fmt_float(f)
              <> ", \""
              <> s
              <> "\", "
              <> lingofuse.int_to_str(uv)
              <> ", "
              <> lingofuse.int_to_str(c)
              <> ", "
              <> lingofuse.int_to_str(w)
              <> ", "
              <> lingofuse.int_to_str(b)
              <> "]",
            )
          False -> Nil
        }
      },
    )
  let _ = ok_add
  let _ = ok_inv

  case lingofuse.prepare_client(endpoint, app) < 0 {
    True -> {
      lingofuse.println("[FATAL] prepare_client rejected " <> endpoint)
      lingofuse.halt(1)
    }
    False -> Nil
  }
  case lingofuse.prepare_done() || lingofuse.main_thread_active() {
    False -> {
      lingofuse.println("[FATAL] prepare_done failed")
      lingofuse.halt(1)
    }
    True -> Nil
  }
  lingofuse.println(
    "[Node] registered 'add' and 'inv_seri' under application '"
    <> app_name
    <> "'",
  )
  lingofuse.println("[Node] online on " <> endpoint)

  case seconds >. 0.0 {
    True -> lingofuse.pump_for(fw2, seconds)
    False -> node_loop(fw2)
  }
  lingofuse.println("[Node] shutting down...")
  lingofuse.exit_main_thread()
  lingofuse.close_app(app)
  lingofuse.shutdown()
  lingofuse.println("[Node] bye.")
}

fn node_loop(fw: lingofuse.Framework) -> Nil {
  case lingofuse.main_thread_active() {
    True -> {
      let _ = lingofuse.pump_once(fw, 100)
      node_loop(fw)
    }
    False -> Nil
  }
}

fn int_or(r: Result(Int, Nil), fallback: Int) -> Int {
  case r {
    Ok(v) -> v
    Error(_) -> fallback
  }
}

fn float_or(r: Result(Float, Nil), fallback: Float) -> Float {
  case r {
    Ok(v) -> v
    Error(_) -> fallback
  }
}