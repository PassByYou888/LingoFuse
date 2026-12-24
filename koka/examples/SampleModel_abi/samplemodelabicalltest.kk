module samplemodelabicalltest

import lingofuse
import std/core/show
import std/num/float64

val endpoint = "ipc:SampleModel_abi"
val app_name = "SampleModel_abi"
val p2p_name_test = "SampleModel_service_test_p2p"

fun ok_status(h : lfhandle) : int
  if data_size(h) < 1 then 0 else
    val _ = data_setpos(h, 0)
    val s = read_u8(h)
    if s == 0 then 1 else 0

fun addint_req(a : int, b : int) : lfhandle
  val h = data_create("AddInt")
  val _ = write_i64(h, a)
  val _ = write_i64(h, b)
  val _ = data_setpos(h, 0)
  h

fun concat_req(s : string, n : int) : lfhandle
  val h = data_create("ConcatStr")
  val _ = write_string(h, s)
  val _ = write_i64(h, n)
  val _ = data_setpos(h, 0)
  h

fun scale_req(v : float64) : lfhandle
  val h = data_create("Scale")
  val _ = write_f64(h, v)
  val _ = data_setpos(h, 0)
  h

fun donothing_req(v : float64) : lfhandle
  val h = data_create("DoNothing")
  val _ = write_f64(h, v)
  val _ = data_setpos(h, 0)
  h

fun check_addint_res(h : lfhandle) : int
  if ok_status(h) == 0 then 0 else
    val _ = data_setpos(h, 1)
    val r = read_i64(h)
    if r == 3 then 1 else 0

fun check_concat_res(h : lfhandle) : int
  if ok_status(h) == 0 then 0 else
    val _ = data_setpos(h, 1)
    val r = read_string(h)
    if r == "test" then 1 else 0

fun check_scale_res(h : lfhandle) : int
  if ok_status(h) == 0 then 0 else
    val _ = data_setpos(h, 1)
    val r = read_f64(h)
    if r > 1.49 && r < 1.51 then 1 else 0

fun sync_call(app : string, uid : string, p2pn : string, mode : int, req : lfhandle, kind : int) : <div> int
  val res = if mode == 0 then call(app, req, 5000)
    elif mode == 1 then p2pname_call(p2pn, req, 5000)
    else uid_call(uid, req, 5000)
  val r = if is_null(res) != 0 then 0
    elif kind == 1 then check_addint_res(res)
    elif kind == 2 then check_concat_res(res)
    else check_scale_res(res)
  val _ = if is_null(res) == 0 then data_free(res) else 0
  r

fun test_sync(kind : int, uid : string) : <div> int
  val m0 = if kind == 1 then sync_call(app_name, uid, p2p_name_test, 0, addint_req(1, 2), kind)
    elif kind == 2 then sync_call(app_name, uid, p2p_name_test, 0, concat_req("test", 2), kind)
    else sync_call(app_name, uid, p2p_name_test, 0, scale_req(1.5), kind)
  val m1 = if kind == 1 then sync_call(app_name, uid, p2p_name_test, 1, addint_req(1, 2), kind)
    elif kind == 2 then sync_call(app_name, uid, p2p_name_test, 1, concat_req("test", 2), kind)
    else sync_call(app_name, uid, p2p_name_test, 1, scale_req(1.5), kind)
  val m2 = if uid.count < 64 then 0
    elif kind == 1 then sync_call(app_name, uid, p2p_name_test, 2, addint_req(1, 2), kind)
    elif kind == 2 then sync_call(app_name, uid, p2p_name_test, 2, concat_req("test", 2), kind)
    else sync_call(app_name, uid, p2p_name_test, 2, scale_req(1.5), kind)
  m0 + m1 + m2

fun async_wait(tag : int, kind : int) : <div> int
  fun loop(deadline : int) : <div> int
    if now_ms() > deadline then 0 else
      val n = poll(50)
      if n > 0 then
        val k = ev_kind()
        val eid = ev_event_id()
        if k == 3 && ev_handler() == tag then
          val res = ev_input()
          val ok = if ev_status() < 0 then 0
            elif kind == 1 then check_addint_res(res)
            elif kind == 2 then check_concat_res(res)
            else check_scale_res(res)
          val _ = ev_release(eid)
          ok
        else
          val _ = ev_release(eid)
          loop(deadline)
      else loop(deadline)
  loop(now_ms() + 5000)

fun test_async(kind : int, uid : string) : <div> int
  val req = if kind == 1 then addint_req(1, 2)
    elif kind == 2 then concat_req("test", 2)
    else scale_req(1.5)
  val tag = 700000 + kind
  val acc = async_call(app_name, req, tag)
  val _ = data_free(req)
  if acc == 0 then 0 else async_wait(tag, kind)

fun test_p2p_async(kind : int) : <div> int
  val req = if kind == 1 then addint_req(1, 2)
    elif kind == 2 then concat_req("test", 2)
    else scale_req(1.5)
  val tag = 710000 + kind
  val acc = p2pname_async_call(p2p_name_test, req, tag)
  val _ = data_free(req)
  if acc == 0 then 0 else async_wait(tag, kind)

fun test_notify() : int
  val req = donothing_req(1.5)
  val a = notify(app_name, req)
  val _ = data_free(req)
  val req2 = donothing_req(1.5)
  val b = p2pname_notify(p2p_name_test, req2)
  val _ = data_free(req2)
  if a != 0 && b != 0 then 1 else 0

fun probe_uid() : string
  val req = data_create("LF_TEST_WHOAMI")
  val _ = data_setpos(req, 0)
  val res = call(app_name, req, 5000)
  val _ = data_free(req)
  if is_null(res) != 0 then ""
  elif ok_status(res) == 0 then ""
  else
    val _ = data_setpos(res, 1)
    val u = read_uid_hex(res)
    val _ = data_free(res)
    u


fun wait_ready(deadline : int) : <div> int
  if check_api(app_name, "AddInt") != 0 then 1
  elif now_ms() > deadline then 0
  else
    val _ = sleep_ms(100)
    wait_ready(deadline)
fun wait_service_uid(deadline : int) : <div> string
  if now_ms() > deadline then "" else
    val n = poll(50)
    if n > 0 then
      val k = ev_kind()
      val eid = ev_event_id()
      val hid = ev_handler()
      if k == 1 && hid == 10 then
        val inp = ev_input()
        val outp = ev_output()
        val u = p2p_uid(inp)
        val _ = write_u8(outp, 0)
        val _ = write_string(outp, "identity received")
        val _ = ev_reply(eid)
        u
      else
        val _ = ev_release(eid)
        wait_service_uid(deadline)
    else wait_service_uid(deadline)

fun ask_service_uid() : <div> string
  val req = data_create("LF_TEST_ASK_SERVICE_CALL_ME")
  val _ = write_string(req, "LF_TEST_REPORT_SERVICE_IDENTITY")
  val _ = data_setpos(req, 0)
  val acc = notify(app_name, req)
  val _ = data_free(req)
  if acc == 0 then "" else wait_service_uid(now_ms() + 5000)
pub fun main()
  println("=== SampleModel ABI client test (Koka) ===")
  val rt = getenv("LF_RUNTIME")
  if load(rt) == 0 then
    println("[FATAL] LingoFuse64.dll not found: " ++ last_error())
    flush()
  else
    set_option("Quiet", "True")
    set_option("Overlap_Connection", "True")
    set_option("Wait_Connection_ReadyOk", "False")
    reset_prepare()
    val app = app_create("LF_TEST_CLIENT_KOKA", "Koka ABI client")
    val _ = register_call(app, 10, "LF_TEST_REPORT_SERVICE_IDENTITY", "report identity")
    val pc = prepare_client(endpoint, app)
    val pd = prepare_done()
    if pc < 0 || pd == 0 then
      println("[FATAL] prepareClient/prepareDone failed")
      val _ = app_free(app)
      val _ = shutdown()
      flush()
    else
      val _ = sleep_ms(4000)
      val _ = wait_ready(now_ms() + 20000)
      val uid = ask_service_uid()
      val has_uid = if uid.count >= 64 then 1 else 0
      println(if has_uid == 1 then "[INFO] service uid captured" else "[WARN] no service uid")
      val a1 = test_sync(1, uid)
      println("[TEST] AddInt sync (app/p2p/uid) = " ++ show(a1) ++ "/3")
      val a2 = test_sync(2, uid)
      println("[TEST] ConcatStr sync (app/p2p/uid) = " ++ show(a2) ++ "/3")
      val a3 = test_sync(3, uid)
      println("[TEST] Scale sync (app/p2p/uid) = " ++ show(a3) ++ "/3")
      val a4 = test_async(1, uid)
      val a5 = test_async(2, uid)
      val a6 = test_async(3, uid)
      println("[TEST] Async (addint/concat/scale) = " ++ show((a4 + a5) + a6) ++ "/3")
      val a7 = test_p2p_async(1)
      val a8 = test_p2p_async(2)
      val a9 = test_p2p_async(3)
      println("[TEST] P2P async = " ++ show((a7 + a8) + a9) ++ "/3")
      val a10 = test_notify()
      println("[TEST] Notify = " ++ show(a10) ++ "/1")
      val total = ((((((((a1 + a2) + a3) + a4) + a5) + a6) + a7) + a8) + a9) + a10
      println("[SUMMARY] Passed: " ++ show(total) ++ " / 16")
      val _ = app_free(app)
      val _ = shutdown()
      println("[OK] Client test complete")
      flush()

