import lingofuse.LingoFuse.*

object TestUnit:
  private var passed = 0
  private var failed = 0

  private def check(cond: Boolean, name: String): Unit =
    if cond then
      println(s"[PASS] $name")
      passed += 1
    else
      println(s"[FAIL] $name")
      failed += 1

  private def uid32(): Array[Byte] = Array.tabulate(32)(i => (i + 1).toByte)

  def main(args: Array[String]): Unit =
    val runtime = Option(System.getenv("LF_RUNTIME")).getOrElse("")
    println("=== LingoFuse Scala binding -- unit tests ===")

    check(loadRuntime(runtime), s"runtime loads (${lastError()})")
    check(bridgeVersion().nonEmpty, "bridge version reported")
    check(isLoaded(), "is_loaded is true")

    // --- typed data handle round trip ----------------------------------------
    val h = newDataHandle("types")
    check(h.writeI8((-8).toByte), "write i8")
    check(h.writeU8(0xFE), "write u8")
    check(h.writeI16((-12345).toShort), "write i16")
    check(h.writeU16(0xABCD), "write u16")
    check(h.writeI32(-123456789), "write i32")
    check(h.writeU32(0xDEADBEEF.toInt), "write u32")
    check(h.writeI64(-123456789012345L), "write i64")
    check(h.writeU64(0x0123456789ABCDEFL), "write u64")
    check(h.writeF32(2.75f), "write f32")
    check(h.writeF64(3.141592653589793), "write f64")
    val text = "hello-中文-lf"
    check(h.writeString(text), "write string")
    val uid = uid32()
    check(h.writeUid(uid), "write uid")
    val expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + text.getBytes("UTF-8").length + 1 + 32
    check(h.size == expected, s"payload size is exactly $expected bytes (got ${h.size})")
    check(h.pos == expected, "position advanced to the end")
    h.setPos(0)
    check(h.readI8() == (-8).toByte, "read i8")
    check(h.readU8() == 0xFE, "read u8")
    check(h.readI16() == (-12345).toShort, "read i16")
    check(h.readU16() == 0xABCD, "read u16")
    check(h.readI32() == -123456789, "read i32")
    check(h.readU32() == 0xDEADBEEF.toInt, "read u32")
    check(h.readI64() == -123456789012345L, "read i64")
    check(h.readU64() == 0x0123456789ABCDEFL, "read u64")
    check(h.readF32() == 2.75f, "read f32")
    check(h.readF64() == 3.141592653589793, "read f64")
    check(h.readString() == text, "read string (UTF-8 preserved)")
    check(java.util.Arrays.equals(h.readUid(), uid), "read uid")
    check(h.pos == expected, "cursor at the end after reads")
    h.close()

    // --- wire format corner cases --------------------------------------------
    val he = newDataHandle("empty")
    check(he.writeString(""), "write empty string")
    check(he.size == 1, "empty string is a single NUL byte")
    he.setPos(0)
    check(he.readString() == "", "read empty string")
    he.close()

    val hn = newDataHandle("nul")
    check(hn.writeBytesZ(Array[Byte](0x4A, 0x53, 0x4F, 0x4E)), "write 4 non-NUL bytes")
    hn.setSize(4); hn.setPos(0)
    val s = hn.readString()
    check(s == "JSON", s"fault tolerant read without NUL returns remaining bytes ($s)")
    check(hn.pos == 5, s"cursor moved to size + 1 (got ${hn.pos})")
    hn.close()

    val hs = newDataHandle("seq")
    hs.writeString("first"); hs.writeString("second"); hs.setPos(0)
    check(hs.readString() == "first", "first of two strings")
    check(hs.readString() == "second", "second of two strings")
    hs.close()

    val hp = newPermanentDataHandle("perm")
    hp.writeI32(42); hp.setPos(0)
    check(hp.readI32() == 42, "permanent handle round trip")
    hp.close()

    val hs2 = newDataHandle("side")
    check(hs2.p2pUid().forall(_ == 0), "p2p_uid on a non-input handle is zero-filled")
    check(hs2.p2pName() == "", "p2p_name on a non-input handle is empty")
    hs2.close()

    // --- app handle, registration, local dispatch -----------------------------
    val fw = new Framework
    val app = fw.newApp("scala_unit_app", "Scala unit test app")
    check(app.raw != null, "app handle created")
    check(app.nameFromLib() == "scala_unit_app", "app name read back")
    check(fw.registerCall(app, "add", "a+b", (inp, out) => out.writeI32(inp.readI32() + inp.readI32())), "register call add")
    check(!fw.registerCall(app, "add", "duplicate", (_, _) => ()), "duplicate registration rejected")

    var notifyValue = 0
    check(fw.registerNotify(app, "ping", "one-way", inp => notifyValue = inp.readI32()), "register notify ping")

    val p = newDataHandle("add"); p.writeI32(5); p.writeI32(7); p.setPos(0)
    val r = fw.localCall(app, p)
    check(r.size == 4 && r.readI32() == 12, "local_call add(5, 7) == 12")
    r.close(); p.close()

    val n = newDataHandle("ping"); n.writeI32(99); n.setPos(0)
    fw.localNotify(app, n)
    check(notifyValue == 99, "local_notify delivered value 99")
    n.close()

    val p2 = newDataHandle("ADD"); p2.writeI32(1); p2.writeI32(2); p2.setPos(0)
    val r2 = fw.localCall(app, p2)
    check(r2.readI32() == 3, "local_call is case-insensitive on API name")
    r2.close(); p2.close()

    check(fw.unregister(app, "ping"), "unregister ping succeeds")
    check(fw.registerP2pCall("scala_p2p_probe", "p2p probe", (_, out) => out.writeI32(7)), "register_p2p_call accepted")
    check(fw.unregisterP2p("scala_p2p_probe"), "unregister_p2p succeeds")

    // --- options ---------------------------------------------------------------
    setQuiet(true)
    check(getBoolOption("Quiet"), "Quiet option round trip (true)")
    setOverlapConnection(true)
    check(getBoolOption("Overlap_Connection"), "Overlap_Connection option round trip")
    setWaitConnectionTimeout(12345L)
    check(getOption("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip")
    setP2pName("scala-unit-p2p")
    check(getOption("LF_P2P_name") == "scala-unit-p2p", "LF_P2P_name option round trip")

    // --- queries on an unprepared process --------------------------------------
    check(!checkApp("definitely_not_there"), "check_app false for unknown app")
    check(!waitForApi("definitely_not_there", "add", 300), "wait_for_api times out on unknown app")
    check(!checkUid(new Array[Byte](32)), "check_uid false for null uid")

    app.close()
    shutdown()

    println(s"[RESULT] passed=$passed failed=$failed")
    if failed > 0 then System.exit(1)