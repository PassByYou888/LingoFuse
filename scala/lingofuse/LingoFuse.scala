package lingofuse

// -----------------------------------------------------------------------------
// LingoFuse.scala -- Scala 3 (JVM / JNA) binding for LingoFuse.
//
// Calls the flat C bridge (lf_bridge.dll, compiled from lf_bridge.c) through
// JNA.  All char* arguments are passed as UTF-8 byte arrays and returned
// pointers are decoded as UTF-8, so no platform codepage is involved.
// -----------------------------------------------------------------------------

import com.sun.jna.{Library, Memory, Native, Pointer}
import java.io.ByteArrayOutputStream
import java.nio.charset.StandardCharsets.UTF_8
import scala.collection.mutable

trait BridgeLib extends Library:
  def lfx_load(path: Array[Byte]): Int
  def lfx_loaded(): Int
  def lfx_last_error(): Pointer
  def lfx_version(): Pointer
  def lfx_free(p: Pointer): Unit
  def lfx_unload(): Unit
  def lfx_now_ms(): Long
  def lfx_sleep_ms(ms: Int): Unit

  def lfx_poll(ev: Pointer, timeoutMs: Int): Int
  def lfx_event_reply(eventId: Int): Int
  def lfx_event_release(eventId: Int): Int
  def lfx_events_clear(): Int

  def lfx_data_create(name: Array[Byte]): Pointer
  def lfx_data_create_permanent(name: Array[Byte]): Pointer
  def lfx_data_free(h: Pointer): Unit
  def lfx_data_buffer(h: Pointer): Pointer
  def lfx_data_pos(h: Pointer): Long
  def lfx_data_setpos(h: Pointer, pos: Long): Unit
  def lfx_data_size(h: Pointer): Long
  def lfx_data_setsize(h: Pointer, size: Long): Unit
  def lfx_data_p2p_uid(h: Pointer, out32: Array[Byte]): Int
  def lfx_data_p2p_name(h: Pointer, buf: Array[Byte], cap: Int): Int
  def lfx_data_write(h: Pointer, buf: Array[Byte], size: Long): Long
  def lfx_data_read(h: Pointer, buf: Array[Byte], size: Long): Long

  def lfx_write_i8(h: Pointer, v: Int): Int
  def lfx_write_u8(h: Pointer, v: Int): Int
  def lfx_write_i16(h: Pointer, v: Int): Int
  def lfx_write_u16(h: Pointer, v: Int): Int
  def lfx_write_i32(h: Pointer, v: Int): Int
  def lfx_write_u32(h: Pointer, v: Int): Int
  def lfx_write_i64(h: Pointer, v: Long): Int
  def lfx_write_u64(h: Pointer, v: Long): Int
  def lfx_write_f32(h: Pointer, v: Float): Int
  def lfx_write_f64(h: Pointer, v: Double): Int
  def lfx_write_string(h: Pointer, v: Array[Byte]): Int
  def lfx_write_bytes_z(h: Pointer, data: Array[Byte], len: Int): Int
  def lfx_write_uid(h: Pointer, uid32: Array[Byte]): Int

  def lfx_read_i8(h: Pointer, out: Array[Int]): Int
  def lfx_read_u8(h: Pointer, out: Array[Int]): Int
  def lfx_read_i16(h: Pointer, out: Array[Int]): Int
  def lfx_read_u16(h: Pointer, out: Array[Int]): Int
  def lfx_read_i32(h: Pointer, out: Array[Int]): Int
  def lfx_read_u32(h: Pointer, out: Array[Int]): Int
  def lfx_read_i64(h: Pointer, out: Array[Long]): Int
  def lfx_read_u64(h: Pointer, out: Array[Long]): Int
  def lfx_read_f32(h: Pointer, out: Array[Float]): Int
  def lfx_read_f64(h: Pointer, out: Array[Double]): Int
  def lfx_read_bytes_z(h: Pointer, buf: Array[Byte], cap: Int): Long
  def lfx_read_uid(h: Pointer, out32: Array[Byte]): Int
  def lfx_read_string_alloc(h: Pointer): Pointer

  def lfx_app_create(name: Array[Byte], desc: Array[Byte]): Pointer
  def lfx_app_free(app: Pointer): Unit
  def lfx_app_name(app: Pointer, buf: Array[Byte], cap: Int): Int
  def lfx_generate_app_name(buf: Array[Byte], cap: Int): Int
  def lfx_bind_app(app: Pointer): Int
  def lfx_register_call(app: Pointer, id: Int, method: Array[Byte], desc: Array[Byte]): Int
  def lfx_register_notify(app: Pointer, id: Int, method: Array[Byte], desc: Array[Byte]): Int
  def lfx_unregister(app: Pointer, method: Array[Byte]): Int
  def lfx_register_p2p_call(id: Int, method: Array[Byte], desc: Array[Byte]): Int
  def lfx_register_p2p_notify(id: Int, method: Array[Byte], desc: Array[Byte]): Int
  def lfx_unregister_p2p(method: Array[Byte]): Int

  def lfx_reset_prepare(): Unit
  def lfx_prepare_service(listen: Array[Byte], physics: Array[Byte]): Int
  def lfx_prepare_client(physics: Array[Byte], app: Pointer): Int
  def lfx_prepare_done(): Int
  def lfx_exit_main_thread(): Unit
  def lfx_check_main_thread(): Int
  def lfx_shutdown(): Unit

  def lfx_call(app: Array[Byte], param: Pointer, timeoutMs: Long): Pointer
  def lfx_async_call(app: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_async_sequenced_call(app: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_notify(app: Array[Byte], param: Pointer): Unit
  def lfx_sequenced_notify(app: Array[Byte], param: Pointer): Unit
  def lfx_uid_call(uid: Array[Byte], param: Pointer, timeoutMs: Long): Pointer
  def lfx_uid_async_call(uid: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_uid_async_sequenced_call(uid: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_uid_notify(uid: Array[Byte], param: Pointer): Unit
  def lfx_uid_sequenced_notify(uid: Array[Byte], param: Pointer): Unit
  def lfx_p2pname_call(name: Array[Byte], param: Pointer, timeoutMs: Long): Pointer
  def lfx_p2pname_async_call(name: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_p2pname_async_sequenced_call(name: Array[Byte], param: Pointer, tag: Int): Int
  def lfx_p2pname_notify(name: Array[Byte], param: Pointer): Unit
  def lfx_p2pname_sequenced_notify(name: Array[Byte], param: Pointer): Unit

  def lfx_check_app(name: Array[Byte]): Int
  def lfx_check_api(app: Array[Byte], api: Array[Byte]): Int
  def lfx_check_uid(uid: Array[Byte]): Int
  def lfx_check_uid_api(uid: Array[Byte], api: Array[Byte]): Int
  def lfx_check_p2pname(name: Array[Byte]): Int
  def lfx_check_p2pname_api(name: Array[Byte], api: Array[Byte]): Int

  def lfx_set_option(option: Array[Byte], value: Array[Byte]): Unit
  def lfx_get_option(option: Array[Byte], buf: Array[Byte], cap: Int): Int
  def lfx_status_count(): Int
  def lfx_get_status(buf: Array[Byte], cap: Int): Int
  def lfx_post_status(status: Array[Byte]): Unit
  def lfx_set_network_event(enable: Int): Unit

object LingoFuse:
  val EV_CALL = 1
  val EV_NOTIFY = 2
  val EV_ASYNC = 3
  val EV_CONNECT = 4
  val EV_DISCONNECT = 5

  private def bridgePath(): String =
    val env = System.getenv("LF_BRIDGE")
    if env != null && env.nonEmpty then env else "lf_bridge.dll"

  lazy val bridge: BridgeLib = Native.load(bridgePath(), classOf[BridgeLib])

  private def z(s: String): Array[Byte] = (s + "\u0000").getBytes(UTF_8)

  private def cstr(p: Pointer): String =
    if p == null then ""
    else
      val out = new ByteArrayOutputStream()
      var off = 0L
      var b = p.getByte(off)
      while b != 0 do
        out.write(b)
        off += 1
        b = p.getByte(off)
      new String(out.toByteArray, UTF_8)

  private def bufToStr(buf: Array[Byte]): String =
    val idx = buf.indexOf(0.toByte)
    val n = if idx < 0 then buf.length else idx
    new String(buf, 0, n, UTF_8)

  // ---- lifecycle -----------------------------------------------------------
  def bridgeVersion(): String = cstr(bridge.lfx_version())
  def lastError(): String = cstr(bridge.lfx_last_error())
  def loadRuntime(pathOrDir: String): Boolean =
    val p = if pathOrDir == null || pathOrDir.isEmpty then null else z(pathOrDir)
    bridge.lfx_load(p) == 1
  def isLoaded(): Boolean = bridge.lfx_loaded() == 1
  def unloadRuntime(): Unit = { bridge.lfx_events_clear(); bridge.lfx_unload() }
  def nowMs(): Long = bridge.lfx_now_ms()
  def sleepMs(ms: Int): Unit = bridge.lfx_sleep_ms(ms)

  // ---- options -------------------------------------------------------------
  def setOption(name: String, value: String): Unit = bridge.lfx_set_option(z(name), z(value))
  def getOption(name: String): String =
    val buf = new Array[Byte](1024)
    bridge.lfx_get_option(z(name), buf, buf.length)
    bufToStr(buf)
  def setBoolOption(name: String, v: Boolean): Unit = setOption(name, if v then "1" else "0")
  def getBoolOption(name: String): Boolean =
    val v = getOption(name); v.nonEmpty && v != "0" && v.toLowerCase != "false"
  def setPassword(v: String): Unit = setOption("password", v)
  def setQuiet(v: Boolean): Unit = setBoolOption("Quiet", v)
  def setOverlapConnection(v: Boolean): Unit = setBoolOption("Overlap_Connection", v)
  def setWaitConnectionReadyOk(v: Boolean): Unit = setBoolOption("Wait_Connection_ReadyOk", v)
  def setWaitConnectionTimeout(ms: Long): Unit = setOption("Wait_Connection_Timeout", ms.toString)
  def setP2pName(v: String): Unit = setOption("LF_P2P_name", v)
  def applyStandardClientProfile(waitReady: Boolean, timeoutMs: Long): Unit =
    setQuiet(true); setOverlapConnection(true)
    setWaitConnectionReadyOk(waitReady); setWaitConnectionTimeout(timeoutMs)

  // ---- DataHandle ----------------------------------------------------------
  final class DataHandle(val raw: Pointer, val api: String, val owned: Boolean):
    def isNil: Boolean = raw == null
    def size: Int = bridge.lfx_data_size(raw).toInt
    def pos: Int = bridge.lfx_data_pos(raw).toInt
    def setPos(p: Int): Unit = bridge.lfx_data_setpos(raw, p.toLong)
    def setSize(n: Int): Unit = bridge.lfx_data_setsize(raw, n.toLong)
    def rewind(): Unit = setPos(0)
    def buffer(): Pointer = bridge.lfx_data_buffer(raw)
    def close(): Unit = if owned && raw != null then bridge.lfx_data_free(raw)

    def writeI8(v: Byte): Boolean = bridge.lfx_write_i8(raw, v.toInt) == 1
    def writeU8(v: Int): Boolean = bridge.lfx_write_u8(raw, v & 0xFF) == 1
    def writeI16(v: Short): Boolean = bridge.lfx_write_i16(raw, v.toInt) == 1
    def writeU16(v: Int): Boolean = bridge.lfx_write_u16(raw, v & 0xFFFF) == 1
    def writeI32(v: Int): Boolean = bridge.lfx_write_i32(raw, v) == 1
    def writeU32(v: Int): Boolean = bridge.lfx_write_u32(raw, v) == 1
    def writeI64(v: Long): Boolean = bridge.lfx_write_i64(raw, v) == 1
    def writeU64(v: Long): Boolean = bridge.lfx_write_u64(raw, v) == 1
    def writeF32(v: Float): Boolean = bridge.lfx_write_f32(raw, v) == 1
    def writeF64(v: Double): Boolean = bridge.lfx_write_f64(raw, v) == 1
    def writeString(v: String): Boolean = bridge.lfx_write_string(raw, z(v)) == 1
    def writeBytesZ(data: Array[Byte]): Boolean = bridge.lfx_write_bytes_z(raw, data, data.length) == 1
    def writeUid(uid: Array[Byte]): Boolean = uid.length >= 32 && bridge.lfx_write_uid(raw, uid) == 1
    def writeBuffer(data: Array[Byte]): Int = bridge.lfx_data_write(raw, data, data.length.toLong).toInt
    def readBuffer(n: Int): Array[Byte] =
      if n <= 0 then Array.emptyByteArray
      else
        val b = new Array[Byte](n)
        val got = bridge.lfx_data_read(raw, b, n.toLong).toInt
        if got <= 0 then Array.emptyByteArray else b.slice(0, got)

    def readI8(): Byte = { val o = new Array[Int](1); bridge.lfx_read_i8(raw, o); o(0).toByte }
    def readU8(): Int = { val o = new Array[Int](1); bridge.lfx_read_u8(raw, o); o(0) & 0xFF }
    def readI16(): Short = { val o = new Array[Int](1); bridge.lfx_read_i16(raw, o); o(0).toShort }
    def readU16(): Int = { val o = new Array[Int](1); bridge.lfx_read_u16(raw, o); o(0) & 0xFFFF }
    def readI32(): Int = { val o = new Array[Int](1); bridge.lfx_read_i32(raw, o); o(0) }
    def readU32(): Int = { val o = new Array[Int](1); bridge.lfx_read_u32(raw, o); o(0) }
    def readI64(): Long = { val o = new Array[Long](1); bridge.lfx_read_i64(raw, o); o(0) }
    def readU64(): Long = { val o = new Array[Long](1); bridge.lfx_read_u64(raw, o); o(0) }
    def readF32(): Float = { val o = new Array[Float](1); bridge.lfx_read_f32(raw, o); o(0) }
    def readF64(): Double = { val o = new Array[Double](1); bridge.lfx_read_f64(raw, o); o(0) }
    def readString(): String =
      val p = bridge.lfx_read_string_alloc(raw)
      if p == null then ""
      else
        val s = cstr(p)
        bridge.lfx_free(p)
        s
    def readBytesZ(): Array[Byte] =
      val rem = size - pos
      if rem <= 0 then Array.emptyByteArray
      else
        val buf = new Array[Byte](rem)
        val n = bridge.lfx_read_bytes_z(raw, buf, rem).toInt
        if n <= 0 then Array.emptyByteArray else buf.slice(0, n)
    def readUid(): Array[Byte] =
      val u = new Array[Byte](32); bridge.lfx_read_uid(raw, u); u
    def p2pUid(): Array[Byte] =
      val u = new Array[Byte](32); bridge.lfx_data_p2p_uid(raw, u); u
    def p2pName(): String =
      val buf = new Array[Byte](512); bridge.lfx_data_p2p_name(raw, buf, buf.length); bufToStr(buf)

  def newDataHandle(api: String): DataHandle = DataHandle(bridge.lfx_data_create(z(api)), api, true)
  def newPermanentDataHandle(api: String): DataHandle = DataHandle(bridge.lfx_data_create_permanent(z(api)), api, true)
  def wrapBorrowed(raw: Pointer, api: String): DataHandle = DataHandle(raw, api, false)

  // ---- AppHandle -----------------------------------------------------------
  final class AppHandle(val raw: Pointer, val name: String):
    def nameFromLib(): String =
      val buf = new Array[Byte](512); bridge.lfx_app_name(raw, buf, buf.length); bufToStr(buf)
    def bindToClients(): Int = bridge.lfx_bind_app(raw)
    def close(): Unit = if raw != null then bridge.lfx_app_free(raw)

  // ---- Framework -----------------------------------------------------------
  type CallHandler = (DataHandle, DataHandle) => Unit
  type NotifyHandler = DataHandle => Unit
  type AsyncHandler = (Int, DataHandle) => Unit
  type NetworkHandler = String => Unit

  final class Framework:
    private val callHandlers = mutable.HashMap.empty[Int, CallHandler]
    private val notifyHandlers = mutable.HashMap.empty[Int, NotifyHandler]
    private val asyncHandlers = mutable.HashMap.empty[Int, AsyncHandler]
    private val callByName = mutable.HashMap.empty[String, Int]
    private val notifyByName = mutable.HashMap.empty[String, Int]
    var onConnect: Option[NetworkHandler] = None
    var onDisconnect: Option[NetworkHandler] = None
    private var nextHandlerId = 1

    private def allocId(): Int = { val id = nextHandlerId; nextHandlerId += 1; id }

    def newApp(name: String, desc: String): AppHandle =
      AppHandle(bridge.lfx_app_create(z(name), z(desc)), name)

    def registerCall(app: AppHandle, method: String, desc: String, handler: CallHandler): Boolean =
      val id = allocId()
      if bridge.lfx_register_call(app.raw, id, z(method), z(desc)) != 1 then false
      else
        callHandlers(id) = handler
        callByName(method.toLowerCase) = id
        true

    def registerNotify(app: AppHandle, method: String, desc: String, handler: NotifyHandler): Boolean =
      val id = allocId()
      if bridge.lfx_register_notify(app.raw, id, z(method), z(desc)) != 1 then false
      else
        notifyHandlers(id) = handler
        notifyByName(method.toLowerCase) = id
        true

    def registerP2pCall(method: String, desc: String, handler: CallHandler): Boolean =
      val id = allocId()
      if bridge.lfx_register_p2p_call(id, z(method), z(desc)) != 1 then false
      else callHandlers(id) = handler; true

    def registerP2pNotify(method: String, desc: String, handler: NotifyHandler): Boolean =
      val id = allocId()
      if bridge.lfx_register_p2p_notify(id, z(method), z(desc)) != 1 then false
      else notifyHandlers(id) = handler; true

    def unregister(app: AppHandle, method: String): Boolean = bridge.lfx_unregister(app.raw, z(method)) == 1
    def unregisterP2p(method: String): Boolean = bridge.lfx_unregister_p2p(z(method)) == 1

    def setNetworkHandlers(conn: Option[NetworkHandler], disc: Option[NetworkHandler]): Unit =
      onConnect = conn; onDisconnect = disc; bridge.lfx_set_network_event(1)

    def localCall(app: AppHandle, param: DataHandle): DataHandle =
      val out = newDataHandle(param.api)
      callByName.get(param.api.toLowerCase).flatMap(callHandlers.get) match
        case Some(h) =>
          h(param, wrapBorrowed(out.raw, param.api))
          out.setPos(0)
        case None => ()
      out

    def localNotify(app: AppHandle, param: DataHandle): Unit =
      notifyByName.get(param.api.toLowerCase).flatMap(notifyHandlers.get) match
        case Some(h) => h(param)
        case None => ()

    def pumpOnce(timeoutMs: Int): Boolean =
      val mem = new Memory(512)
      mem.clear()
      if bridge.lfx_poll(mem, timeoutMs) != 1 then false
      else
        val kind = mem.getInt(0)
        val handler = mem.getInt(4)
        val eventId = mem.getInt(8)
        val status = mem.getInt(12)
        val input = mem.getPointer(16)
        val output = mem.getPointer(24)
        kind match
          case EV_CALL =>
            callHandlers.get(handler).foreach(h => h(wrapBorrowed(input, ""), wrapBorrowed(output, "")))
            bridge.lfx_event_reply(eventId)
          case EV_NOTIFY =>
            notifyHandlers.get(handler).foreach(h => h(wrapBorrowed(input, "")))
            bridge.lfx_event_release(eventId)
          case EV_ASYNC =>
            asyncHandlers.get(handler).foreach(h =>
              h(handler, if status != 0 then wrapBorrowed(input, "") else wrapBorrowed(null, "")))
            bridge.lfx_event_release(eventId)
          case EV_CONNECT =>
            val addr = mem.getString(40)
            onConnect.foreach(h => h(addr))
            bridge.lfx_event_release(eventId)
          case EV_DISCONNECT =>
            val addr = mem.getString(40)
            onDisconnect.foreach(h => h(addr))
            bridge.lfx_event_release(eventId)
          case _ => bridge.lfx_event_release(eventId)
        true

    def pumpFor(seconds: Double): Unit =
      val endAt = nowMs() + (seconds * 1000.0).toLong
      while nowMs() < endAt do pumpOnce(50)

    def sendAsync(appName: String, param: DataHandle, tag: Int, handler: AsyncHandler): Int =
      asyncHandlers(tag) = handler
      bridge.lfx_async_call(z(appName), param.raw, tag)
    def sendAsyncSequenced(appName: String, param: DataHandle, tag: Int, handler: AsyncHandler): Int =
      asyncHandlers(tag) = handler
      bridge.lfx_async_sequenced_call(z(appName), param.raw, tag)
    def sendUidAsync(uid: Array[Byte], param: DataHandle, tag: Int, handler: AsyncHandler): Int =
      asyncHandlers(tag) = handler
      bridge.lfx_uid_async_call(uid, param.raw, tag)
    def sendP2pNameAsync(name: String, param: DataHandle, tag: Int, handler: AsyncHandler): Int =
      asyncHandlers(tag) = handler
      bridge.lfx_p2pname_async_call(z(name), param.raw, tag)

  // ---- framework-level operations --------------------------------------------
  def resetPrepare(): Unit = bridge.lfx_reset_prepare()
  def prepareService(listen: String, physics: String): Int = bridge.lfx_prepare_service(z(listen), z(physics))
  def prepareClient(physics: String, app: AppHandle): Int = bridge.lfx_prepare_client(z(physics), app.raw)
  def prepareClientNoApp(physics: String): Int = bridge.lfx_prepare_client(z(physics), null)
  def prepareDone(): Boolean = bridge.lfx_prepare_done() == 1
  def mainThreadActive(): Boolean = bridge.lfx_check_main_thread() == 1
  def exitMainThread(): Unit = bridge.lfx_exit_main_thread()
  def shutdown(): Unit = bridge.lfx_shutdown()
  def generateAppName(): String =
    val buf = new Array[Byte](512); bridge.lfx_generate_app_name(buf, buf.length); bufToStr(buf)
  def checkApp(name: String): Boolean = bridge.lfx_check_app(z(name)) == 1
  def checkApi(app: String, api: String): Boolean = bridge.lfx_check_api(z(app), z(api)) == 1
  def checkUid(uid: Array[Byte]): Boolean = uid.length >= 32 && bridge.lfx_check_uid(uid) == 1
  def checkUidApi(uid: Array[Byte], api: String): Boolean = uid.length >= 32 && bridge.lfx_check_uid_api(uid, z(api)) == 1
  def checkP2pName(name: String): Boolean = bridge.lfx_check_p2pname(z(name)) == 1
  def checkP2pNameApi(name: String, api: String): Boolean = bridge.lfx_check_p2pname_api(z(name), z(api)) == 1
  def waitForApi(app: String, api: String, timeoutMs: Int): Boolean =
    val endAt = nowMs() + timeoutMs
    var res = false
    var go = true
    while go do
      if checkApi(app, api) then { res = true; go = false }
      else if nowMs() >= endAt then go = false
      else sleepMs(100)
    res
  def call(appName: String, param: DataHandle, timeoutMs: Long): DataHandle =
    DataHandle(bridge.lfx_call(z(appName), param.raw, timeoutMs), param.api, true)
  def notify(appName: String, param: DataHandle): Unit = bridge.lfx_notify(z(appName), param.raw)
  def sequencedNotify(appName: String, param: DataHandle): Unit = bridge.lfx_sequenced_notify(z(appName), param.raw)
  def uidCall(uid: Array[Byte], param: DataHandle, timeoutMs: Long): DataHandle =
    DataHandle(bridge.lfx_uid_call(uid, param.raw, timeoutMs), param.api, true)
  def uidNotify(uid: Array[Byte], param: DataHandle): Unit = bridge.lfx_uid_notify(uid, param.raw)
  def p2pNameCall(name: String, param: DataHandle, timeoutMs: Long): DataHandle =
    DataHandle(bridge.lfx_p2pname_call(z(name), param.raw, timeoutMs), param.api, true)
  def p2pNameNotify(name: String, param: DataHandle): Unit = bridge.lfx_p2pname_notify(z(name), param.raw)
  def statusCount(): Int = bridge.lfx_status_count()
  def postStatus(msg: String): Unit = bridge.lfx_post_status(z(msg))
  def getStatus(): String =
    val buf = new Array[Byte](1024); bridge.lfx_get_status(buf, buf.length); bufToStr(buf)