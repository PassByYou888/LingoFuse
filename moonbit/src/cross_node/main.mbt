// cross_node.mbt -- worker node of the cross-language demo (MoonBit native).
//
// Registers the two wire-contract APIs every LingoFuse binding exposes:
//   add      (int32 a, int32 b)                                    -> int32
//   inv_seri (uint8, uint16, uint32, uint64, string(NUL), float32) -> reversed
//
// Positional arguments:
//   cross_node.exe <endpoint> <app_name> <verbose> <runtime_dir>
// Runs until terminated; the polling loop services C4 worker callbacks.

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
  let verbose = arg_or(args, 3, "1") != "0"
  let runtime = arg_or(args, 4, "")
  if !@lingofuse.load_runtime(runtime) {
    eprintln("[FATAL] cannot load LingoFuse runtime: " + @lingofuse.last_error())
    return
  }
  println("=== Cross Node (Worker, MoonBit) ===")
  @lingofuse.set_quiet(true)
  @lingofuse.set_overlap_connection(true)
  @lingofuse.set_wait_connection_ready_ok(false)
  @lingofuse.set_wait_connection_timeout(15000)
  @lingofuse.reset_prepare()

  let fw = @lingofuse.new_framework()
  let app = fw.new_app(app_name, "MoonBit worker node")
  let _ = fw.register_call(app, "add", "add(int32 a, int32 b) -> int32", (inp, out) => {
    let a = inp.read_i32()
    let b = inp.read_i32()
    let _ = out.write_i32(a + b)
    if verbose {
      println("[Node] add(\{a}, \{b}) = \{a + b}")
    }
  })
  let _ = fw.register_call(app, "inv_seri", "inv_seri() -> reversed typed sequence", (inp, out) => {
    let b = inp.read_u8()
    let w = inp.read_u16()
    let c = inp.read_u32()
    let uv = inp.read_u64()
    let s = inp.read_string()
    let f = inp.read_f32()
    if verbose {
      println("[Node] inv_seri received: [\{b}, \{w}, \{c}, \{uv}, \"\{s}\", \{f}]")
    }
    let _ = out.write_f32(f)
    let _ = out.write_string(s)
    let _ = out.write_u64(uv)
    let _ = out.write_u32(c)
    let _ = out.write_u16(w)
    let _ = out.write_u8(b)
    if verbose {
      println("[Node] inv_seri replied")
    }
  })

  if @lingofuse.prepare_client(endpoint, app) < 0 {
    eprintln("[FATAL] prepare_client rejected " + endpoint)
    @lingofuse.shutdown()
    return
  }
  if !@lingofuse.prepare_done() && !@lingofuse.main_thread_active() {
    eprintln("[FATAL] prepare_done failed")
    @lingofuse.shutdown()
    return
  }
  println("[Node] registered 'add' and 'inv_seri' under application '" + app_name + "'")
  println("[Node] online on " + endpoint)
  while @lingofuse.main_thread_active() {
    let _ = fw.pump_once(200)
  }
  println("[Node] shutting down...")
  @lingofuse.exit_main_thread()
  app.close()
  @lingofuse.shutdown()
  println("[Node] bye.")
}