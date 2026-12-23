//// cross_service.gleam -- coordinator (beacon) process of the cross-language
//// demo, Gleam edition.
////
//// Creates the IPC endpoint (no APIs registered).  Usage:
////   cross_service --endpoint:ipc:cross --seconds:30 [--runtime:<dir>]

import lingofuse

pub fn main() {
  let endpoint = lingofuse.arg_value("endpoint", "ipc:cross")
  let seconds = lingofuse.parse_float(lingofuse.arg_value("seconds", "0"), 0.0)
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
  lingofuse.set_quiet(True)
  lingofuse.set_overlap_connection(True)
  lingofuse.reset_prepare()

  lingofuse.println("=== Cross Service (Gleam) ===")
  let rc = lingofuse.prepare_service(endpoint, endpoint)
  case rc < 0 {
    True -> {
      lingofuse.println("[FATAL] prepare_service rejected " <> endpoint)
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
  lingofuse.println("[Service] listening on " <> endpoint)

  case seconds >. 0.0 {
    True -> lingofuse.sleep_ms(lingofuse.trunc(seconds *. 1000.0))
    False -> service_loop()
  }
  lingofuse.exit_main_thread()
  lingofuse.shutdown()
  lingofuse.println("[Service] bye.")
}

fn service_loop() -> Nil {
  case lingofuse.main_thread_active() {
    True -> {
      lingofuse.sleep_ms(200)
      service_loop()
    }
    False -> Nil
  }
}