// cross_service.mbt -- coordinator (beacon) process of the cross-language demo.
//
// Creates the IPC endpoint without registering any API. Positional arguments:
//   cross_service.exe <endpoint> <runtime_dir>
// The process runs until it is terminated by the test driver.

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
  let runtime = arg_or(args, 2, "")
  if !@lingofuse.load_runtime(runtime) {
    eprintln("[FATAL] cannot load LingoFuse runtime: " + @lingofuse.last_error())
    return
  }
  @lingofuse.set_quiet(true)
  @lingofuse.set_overlap_connection(true)
  @lingofuse.reset_prepare()

  println("=== Cross Service (MoonBit) ===")
  let rc = @lingofuse.prepare_service(endpoint, endpoint)
  if rc < 0 {
    eprintln("[FATAL] prepare_service rejected " + endpoint)
    @lingofuse.shutdown()
    return
  }
  if !@lingofuse.prepare_done() && !@lingofuse.main_thread_active() {
    eprintln("[FATAL] prepare_done failed")
    @lingofuse.shutdown()
    return
  }
  println("[Service] listening on " + endpoint)
  while @lingofuse.main_thread_active() {
    @lingofuse.sleep_ms(200)
  }
  @lingofuse.exit_main_thread()
  @lingofuse.shutdown()
  println("[Service] bye.")
}