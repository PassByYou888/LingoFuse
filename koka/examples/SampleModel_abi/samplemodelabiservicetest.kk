module samplemodelabiservicetest

import lingofuse
import samplemodelabiservice

val service_endpoint = "ipc:SampleModel_abi"
val service_app_name = "SampleModel_abi"
val service_p2p_name = "SampleModel_service_test_p2p"

fun service_whoami(inp : lfhandle, outp : lfhandle) : int
  val uid = p2p_uid(inp)
  val name = p2p_name(inp)
  val _ = write_u8(outp, 0)
  val _ = write_uid_hex(outp, uid)
  write_string(outp, name)

fun service_report_identity(inp : lfhandle, outp : lfhandle) : int
  val _ = inp
  val _ = write_u8(outp, 0)
  write_string(outp, "identity received")

fun service_ask_call_me(inp : lfhandle) : int
  val uid = p2p_uid(inp)
  val _ = read_string(inp)
  if uid.count < 64 then 0 else
    val req = data_create("LF_TEST_REPORT_SERVICE_IDENTITY")
    val _ = write_string(req, "service initiates call")
    val _ = data_setpos(req, 0)
    val acc = uid_async_call(uid, req, 900001)
    val _ = data_free(req)
    acc

fun dispatch_call_event(hid : int, inp : lfhandle, outp : lfhandle) : int
  if hid == 5 then service_whoami(inp, outp)
  elif hid == 7 then service_report_identity(inp, outp)
  else abi_dispatch_call(hid, inp, outp)

fun dispatch_notify_event(hid : int, inp : lfhandle) : int
  if hid == 6 then service_ask_call_me(inp)
  else abi_dispatch_notify(hid, inp)

pub fun main()
  println("=== SampleModel ABI service test (Koka) ===")
  val rt = getenv("LF_RUNTIME")
  if load(rt) == 0 then
    println("[FATAL] LingoFuse64.dll not found: " ++ last_error())
    flush()
  else
    set_option("Quiet", "True")
    set_option("Overlap_Connection", "True")
    set_option("Wait_Connection_ReadyOk", "False")
    reset_prepare()
    val ps = prepare_service(service_endpoint, service_endpoint)
    if ps < 0 then
      println("[FATAL] prepareService failed")
      flush()
    else
      val app = abi_create_and_register_app()
      val r0 = register_call(app, 5, "LF_TEST_WHOAMI", "service-side whoami helper")
      val r1 = register_notify(app, 6, "LF_TEST_ASK_SERVICE_CALL_ME", "ask service to call back client")
      val r2 = register_call(app, 7, "LF_TEST_REPORT_SERVICE_IDENTITY", "report identity")
      set_option("LF_P2P_name", service_p2p_name)
      val r3 = abi_register_all_p2p_apis()
      val r4 = register_p2p_call(5, "LF_TEST_WHOAMI", "service-side whoami helper")
      val r5 = register_p2p_notify(6, "LF_TEST_ASK_SERVICE_CALL_ME", "ask service to call back client")
      val pc = prepare_client(service_endpoint, app)
      val pd = prepare_done()
      if pc < 0 || pd == 0 || r0 == 0 || r1 == 0 || r2 == 0 || r3 == 0 || r4 == 0 || r5 == 0 then
        println("[FATAL] prepareClient/prepareDone failed")
        val _ = app_free(app)
        val _ = shutdown()
        flush()
      else
        println("[OK] Service ready on " ++ service_endpoint)
        println("[OK] App name : " ++ service_app_name)
        println("[OK] P2P name : " ++ service_p2p_name)
        flush()
        val secs = getenv_int("LF_TEST_SECONDS", 25)
        val end_at = now_ms() + secs * 1000
        fun run_loop()
          if now_ms() < end_at then
            val n = poll(50)
            if n > 0 then
              val kind = ev_kind()
              val eid = ev_event_id()
              val hid = ev_handler()
              if kind == 1 then
                val _ = dispatch_call_event(hid, ev_input(), ev_output())
                val _ = ev_reply(eid)
                ()
              elif kind == 2 then
                val _ = dispatch_notify_event(hid, ev_input())
                val _ = ev_release(eid)
                ()
              else
                val _ = ev_release(eid)
                ()
            run_loop()
          else
            0
        val _ = run_loop()
        val _ = app_free(app)
        val _ = shutdown()
        println("[OK] Shutdown complete")
        flush()
