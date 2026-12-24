module samplemodelabiservice

import lingofuse

pub val abi_default_app_name = "SampleModel_abi"
pub val abi_default_app_desc = "ABI service for SampleModel"

fun internal_call_addint(uid : string, p2p_name : string, p_a : int, p_b : int) : int
  val _ = uid
  val _ = p2p_name
  p_a + p_b

fun internal_call_concatstr(uid : string, p2p_name : string, p_s : string, p_n : int) : string
  val _ = uid
  val _ = p2p_name
  val _ = p_s
  val _ = p_n
  p_s

fun internal_call_scale(uid : string, p2p_name : string, p_v : float64) : float64
  val _ = uid
  val _ = p2p_name
  val _ = p_v
  p_v

fun internal_call_donothing(uid : string, p2p_name : string, p_x : float64) : int
  val _ = uid
  val _ = p2p_name
  val _ = p_x
  0

fun callback_addint(inp : lfhandle, outp : lfhandle) : int
  val p_a = read_i64(inp)
  val p_b = read_i64(inp)
  val ret = internal_call_addint(p2p_uid(inp), p2p_name(inp), p_a, p_b)
  val _ = write_u8(outp, 0)
  write_i64(outp, ret)

fun callback_concatstr(inp : lfhandle, outp : lfhandle) : int
  val p_s = read_string(inp)
  val p_n = read_i64(inp)
  val ret = internal_call_concatstr(p2p_uid(inp), p2p_name(inp), p_s, p_n)
  val _ = write_u8(outp, 0)
  write_string(outp, ret)

fun callback_scale(inp : lfhandle, outp : lfhandle) : int
  val p_v = read_f64(inp)
  val ret = internal_call_scale(p2p_uid(inp), p2p_name(inp), p_v)
  val _ = write_u8(outp, 0)
  write_f64(outp, ret)

fun callback_donothing(inp : lfhandle) : int
  val p_x = read_f64(inp)
  internal_call_donothing(p2p_uid(inp), p2p_name(inp), p_x)

pub fun abi_register_all_apis(app : lfhandle) : int
  val r1 = register_call(app, 1, "AddInt", "ABI api for AddInt")
  val r2 = register_call(app, 2, "ConcatStr", "ABI api for ConcatStr")
  val r3 = register_call(app, 3, "Scale", "ABI api for Scale")
  val r4 = register_notify(app, 4, "DoNothing", "ABI api for DoNothing")
  if r1 != 0 && r2 != 0 && r3 != 0 && r4 != 0 then 1 else 0

pub fun abi_register_all_p2p_apis() : int
  val r1 = register_p2p_call(1, "AddInt", "ABI api for AddInt")
  val r2 = register_p2p_call(2, "ConcatStr", "ABI api for ConcatStr")
  val r3 = register_p2p_call(3, "Scale", "ABI api for Scale")
  val r4 = register_p2p_notify(4, "DoNothing", "ABI api for DoNothing")
  if r1 != 0 && r2 != 0 && r3 != 0 && r4 != 0 then 1 else 0

pub fun abi_create_and_register_app() : lfhandle
  val app = app_create(abi_default_app_name, abi_default_app_desc)
  val _ = abi_register_all_apis(app)
  app

pub fun abi_dispatch_call(hid : int, inp : lfhandle, outp : lfhandle) : int
  if hid == 1 then callback_addint(inp, outp)
  elif hid == 2 then callback_concatstr(inp, outp)
  elif hid == 3 then callback_scale(inp, outp)
  else 0

pub fun abi_dispatch_notify(hid : int, inp : lfhandle) : int
  if hid == 4 then callback_donothing(inp)
  else 0