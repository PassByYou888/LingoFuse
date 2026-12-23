# =============================================================================
# lingofuse.cr -- Crystal binding for LingoFuse (over lf_bridge.dll / .lib)
# =============================================================================
@[Link("lf_bridge")]
lib LibLF
  struct Event
    kind : Int32
    handler : Int32
    event_id : Int32
    status : Int32
    input : Void*
    output : Void*
    payload_size : Int64
    addr : StaticArray(UInt8, 256)
  end

  fun lfx_version : UInt8*
  fun lfx_last_error : UInt8*
  fun lfx_load(path : UInt8*) : Int32
  fun lfx_loaded : Int32
  fun lfx_unload : Void
  fun lfx_free(p : Void*) : Void
  fun lfx_now_ms : Int64
  fun lfx_sleep_ms(ms : Int32) : Void
  fun lfx_poll(ev : Event*, timeout_ms : Int32) : Int32
  fun lfx_event_reply(event_id : Int32) : Int32
  fun lfx_event_release(event_id : Int32) : Int32
  fun lfx_events_clear : Int32

  fun lfx_data_create(method : UInt8*) : Void*
  fun lfx_data_create_permanent(method : UInt8*) : Void*
  fun lfx_data_free(h : Void*) : Void
  fun lfx_data_pos(h : Void*) : Int64
  fun lfx_data_setpos(h : Void*, pos : Int64) : Void
  fun lfx_data_size(h : Void*) : Int64
  fun lfx_data_setsize(h : Void*, size : Int64) : Void
  fun lfx_data_p2p_uid(h : Void*, out32 : UInt8*) : Int32
  fun lfx_data_p2p_name(h : Void*, buf : UInt8*, cap : Int32) : Int32
  fun lfx_data_write(h : Void*, buf : UInt8*, size : Int64) : Int64
  fun lfx_data_read(h : Void*, buf : UInt8*, size : Int64) : Int64

  fun lfx_write_i8(h : Void*, v : Int32) : Int32
  fun lfx_write_u8(h : Void*, v : UInt32) : Int32
  fun lfx_write_i16(h : Void*, v : Int32) : Int32
  fun lfx_write_u16(h : Void*, v : UInt32) : Int32
  fun lfx_write_i32(h : Void*, v : Int32) : Int32
  fun lfx_write_u32(h : Void*, v : UInt32) : Int32
  fun lfx_write_i64(h : Void*, v : Int64) : Int32
  fun lfx_write_u64(h : Void*, v : UInt64) : Int32
  fun lfx_write_f32(h : Void*, v : Float32) : Int32
  fun lfx_write_f64(h : Void*, v : Float64) : Int32
  fun lfx_write_string(h : Void*, v : UInt8*) : Int32
  fun lfx_write_bytes_z(h : Void*, data : UInt8*, len : Int32) : Int32
  fun lfx_write_uid(h : Void*, uid : UInt8*) : Int32

  fun lfx_read_i8(h : Void*, v : Int32*) : Int32
  fun lfx_read_u8(h : Void*, v : UInt32*) : Int32
  fun lfx_read_i16(h : Void*, v : Int32*) : Int32
  fun lfx_read_u16(h : Void*, v : UInt32*) : Int32
  fun lfx_read_i32(h : Void*, v : Int32*) : Int32
  fun lfx_read_u32(h : Void*, v : UInt32*) : Int32
  fun lfx_read_i64(h : Void*, v : Int64*) : Int32
  fun lfx_read_u64(h : Void*, v : UInt64*) : Int32
  fun lfx_read_f32(h : Void*, v : Float32*) : Int32
  fun lfx_read_f64(h : Void*, v : Float64*) : Int32
  fun lfx_read_string_alloc(h : Void*) : UInt8*
  fun lfx_read_bytes_z(h : Void*, buf : UInt8*, cap : Int32) : Int64
  fun lfx_read_uid(h : Void*, out32 : UInt8*) : Int32

  fun lfx_app_create(name : UInt8*, desc : UInt8*) : Void*
  fun lfx_app_free(app : Void*) : Void
  fun lfx_app_name(app : Void*, buf : UInt8*, cap : Int32) : Int32
  fun lfx_generate_app_name(buf : UInt8*, cap : Int32) : Int32
  fun lfx_bind_app(app : Void*) : Int32
  fun lfx_register_call(app : Void*, id : Int32, method : UInt8*, desc : UInt8*) : Int32
  fun lfx_register_notify(app : Void*, id : Int32, method : UInt8*, desc : UInt8*) : Int32
  fun lfx_unregister(app : Void*, method : UInt8*) : Int32
  fun lfx_register_p2p_call(id : Int32, method : UInt8*, desc : UInt8*) : Int32
  fun lfx_register_p2p_notify(id : Int32, method : UInt8*, desc : UInt8*) : Int32
  fun lfx_unregister_p2p(method : UInt8*) : Int32
  fun lfx_reset_prepare : Void
  fun lfx_prepare_service(addr : UInt8*, phys : UInt8*) : Int32
  fun lfx_prepare_client(phys : UInt8*, app : Void*) : Int32
  fun lfx_prepare_done : Int32
  fun lfx_exit_main_thread : Void
  fun lfx_check_main_thread : Int32
  fun lfx_shutdown : Void

  fun lfx_call(app : UInt8*, param : Void*, timeout_ms : UInt64) : Void*
  fun lfx_async_call(app : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_async_sequenced_call(app : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_notify(app : UInt8*, param : Void*) : Void
  fun lfx_sequenced_notify(app : UInt8*, param : Void*) : Void
  fun lfx_uid_call(uid : UInt8*, param : Void*, timeout_ms : UInt64) : Void*
  fun lfx_uid_async_call(uid : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_uid_async_sequenced_call(uid : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_uid_notify(uid : UInt8*, param : Void*) : Void
  fun lfx_uid_sequenced_notify(uid : UInt8*, param : Void*) : Void
  fun lfx_p2pname_call(name : UInt8*, param : Void*, timeout_ms : UInt64) : Void*
  fun lfx_p2pname_async_call(name : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_p2pname_async_sequenced_call(name : UInt8*, param : Void*, tag : Int32) : Int32
  fun lfx_p2pname_notify(name : UInt8*, param : Void*) : Void
  fun lfx_p2pname_sequenced_notify(name : UInt8*, param : Void*) : Void

  fun lfx_check_app(name : UInt8*) : Int32
  fun lfx_check_api(app : UInt8*, api : UInt8*) : Int32
  fun lfx_check_uid(uid : UInt8*) : Int32
  fun lfx_check_uid_api(uid : UInt8*, api : UInt8*) : Int32
  fun lfx_check_p2pname(name : UInt8*) : Int32
  fun lfx_check_p2pname_api(name : UInt8*, api : UInt8*) : Int32
  fun lfx_set_option(name : UInt8*, value : UInt8*) : Void
  fun lfx_get_option(name : UInt8*, buf : UInt8*, cap : Int32) : Int32
  fun lfx_status_count : Int32
  fun lfx_get_status(buf : UInt8*, cap : Int32) : Int32
  fun lfx_post_status(status : UInt8*) : Void
  fun lfx_set_network_event(enable : Int32) : Void
end

module LingoFuse
  VERSION = "1.0.0"

  def self.load_runtime(path : String? = nil) : Bool
    p = path || ENV["LF_RUNTIME"]? || "Binary"
    LibLF.lfx_load(p.to_unsafe) != 0
  end
  def self.bridge_version : String
    String.new(LibLF.lfx_version)
  end
  def self.is_loaded : Bool
    LibLF.lfx_loaded != 0
  end
  def self.last_error : String
    String.new(LibLF.lfx_last_error)
  end
  def self.now_ms : Int64
    LibLF.lfx_now_ms
  end
  def self.sleep_ms(ms : Int32) : Nil
    LibLF.lfx_sleep_ms(ms)
  end
  def self.shutdown : Nil
    LibLF.lfx_events_clear
    LibLF.lfx_shutdown
  end
  def self.reset_prepare : Nil
    LibLF.lfx_reset_prepare
  end
  def self.prepare_service(listen_addr : String, phys_addr : String) : Bool
    LibLF.lfx_prepare_service(listen_addr.to_unsafe, phys_addr.to_unsafe) >= 0
  end
  def self.prepare_client(phys_addr : String, app : AppHandle) : Bool
    LibLF.lfx_prepare_client(phys_addr.to_unsafe, app.raw) >= 0
  end
  def self.prepare_done : Bool
    LibLF.lfx_prepare_done != 0
  end
  def self.set_option(name : String, value : String) : Nil
    LibLF.lfx_set_option(name.to_unsafe, value.to_unsafe)
  end
  def self.set_quiet(flag : Bool) : Nil
    LibLF.lfx_set_option("Quiet".to_unsafe, (flag ? "true" : "false").to_unsafe)
  end
  def self.set_overlap_connection(flag : Bool) : Nil
    LibLF.lfx_set_option("Overlap_Connection".to_unsafe, (flag ? "true" : "false").to_unsafe)
  end
  def self.set_wait_connection_timeout(ms : Int32) : Nil
    LibLF.lfx_set_option("Wait_Connection_Timeout".to_unsafe, ms.to_s.to_unsafe)
  end
  def self.set_p2p_name(name : String) : Nil
    LibLF.lfx_set_option("LF_P2P_name".to_unsafe, name.to_unsafe)
  end
  def self.get_option(name : String) : String
    buf = Bytes.new(1024, 0_u8)
    LibLF.lfx_get_option(name.to_unsafe, buf.to_unsafe, 1024)
    String.new(buf.to_unsafe)
  end
  def self.get_bool_option(name : String) : Bool
    v = get_option(name).strip.downcase
    v == "true" || v == "1"
  end
  def self.check_app(name : String) : Bool
    LibLF.lfx_check_app(name.to_unsafe) != 0
  end
  def self.check_api(app : String, api : String) : Bool
    LibLF.lfx_check_api(app.to_unsafe, api.to_unsafe) != 0
  end
  def self.check_uid(uid : Bytes) : Bool
    LibLF.lfx_check_uid(uid.to_unsafe) != 0
  end
  def self.wait_for_api(app : String, api : String, timeout_ms : Int32 = 1000, step_ms : Int32 = 50) : Bool
    waited = 0
    loop do
      return true if check_api(app, api)
      return false if waited >= timeout_ms
      sleep_ms(step_ms)
      waited += step_ms
    end
  end
  def self.generate_app_name : String
    buf = Bytes.new(512, 0_u8)
    LibLF.lfx_generate_app_name(buf.to_unsafe, 512)
    String.new(buf.to_unsafe)
  end

  class DataHandle
    getter raw : Void*
    getter method_name : String
    def initialize(@method_name : String, @raw : Void* = Pointer(Void).null, @owned : Bool = true)
      @raw = LibLF.lfx_data_create(@method_name.to_unsafe) if @raw.null?
    end
    def close : Nil
      if @owned && !@raw.null?
        LibLF.lfx_data_free(@raw)
        @raw = Pointer(Void).null
      end
    end
    def size : Int64
      LibLF.lfx_data_size(@raw)
    end
    def pos : Int64
      LibLF.lfx_data_pos(@raw)
    end
    def set_pos(p : Int64) : Nil
      LibLF.lfx_data_setpos(@raw, p)
    end
    def set_size(n : Int64) : Nil
      LibLF.lfx_data_setsize(@raw, n)
    end
    def write_i8(v : Int8) : Bool; LibLF.lfx_write_i8(@raw, v.to_i32) != 0; end
    def write_u8(v : UInt8) : Bool; LibLF.lfx_write_u8(@raw, v.to_u32) != 0; end
    def write_i16(v : Int16) : Bool; LibLF.lfx_write_i16(@raw, v.to_i32) != 0; end
    def write_u16(v : UInt16) : Bool; LibLF.lfx_write_u16(@raw, v.to_u32) != 0; end
    def write_i32(v : Int32) : Bool; LibLF.lfx_write_i32(@raw, v) != 0; end
    def write_u32(v : UInt32) : Bool; LibLF.lfx_write_u32(@raw, v) != 0; end
    def write_i64(v : Int64) : Bool; LibLF.lfx_write_i64(@raw, v) != 0; end
    def write_u64(v : UInt64) : Bool; LibLF.lfx_write_u64(@raw, v) != 0; end
    def write_f32(v : Float32) : Bool; LibLF.lfx_write_f32(@raw, v) != 0; end
    def write_f64(v : Float64) : Bool; LibLF.lfx_write_f64(@raw, v) != 0; end
    def write_string(v : String) : Bool; LibLF.lfx_write_string(@raw, v.to_unsafe) != 0; end
    def write_bytes_z(v : Bytes) : Bool; LibLF.lfx_write_bytes_z(@raw, v.to_unsafe, v.size) != 0; end
    def write_uid(v : Bytes) : Bool; LibLF.lfx_write_uid(@raw, v.to_unsafe) != 0; end
    def write_buffer(data : Bytes) : Int64
      return 0_i64 if data.empty?
      LibLF.lfx_data_write(@raw, data.to_unsafe, data.size.to_i64)
    end
    def read_len_bytes(n : Int64) : Bytes; read_buffer(n); end
    def read_bytes_fixed(n : Int64) : Bytes; read_buffer(n); end
    def read_buffer(max_len : Int64) : Bytes
      return Bytes.empty if max_len <= 0
      buf = Bytes.new(max_len.to_i32, 0_u8)
      n = LibLF.lfx_data_read(@raw, buf.to_unsafe, max_len)
      n > 0 ? buf[0, n.to_i].dup : Bytes.empty
    end

    def read_i8 : Int8
      v = 0_i32; LibLF.lfx_read_i8(@raw, pointerof(v)); v.to_i8
    end
    def read_u8 : UInt8
      v = 0_u32; LibLF.lfx_read_u8(@raw, pointerof(v)); v.to_u8
    end
    def read_i16 : Int16
      v = 0_i32; LibLF.lfx_read_i16(@raw, pointerof(v)); v.to_i16
    end
    def read_u16 : UInt16
      v = 0_u32; LibLF.lfx_read_u16(@raw, pointerof(v)); v.to_u16
    end
    def read_i32 : Int32
      v = 0_i32; LibLF.lfx_read_i32(@raw, pointerof(v)); v
    end
    def read_u32 : UInt32
      v = 0_u32; LibLF.lfx_read_u32(@raw, pointerof(v)); v
    end
    def read_i64 : Int64
      v = 0_i64; LibLF.lfx_read_i64(@raw, pointerof(v)); v
    end
    def read_u64 : UInt64
      v = 0_u64; LibLF.lfx_read_u64(@raw, pointerof(v)); v
    end
    def read_f32 : Float32
      v = 0.0_f32; LibLF.lfx_read_f32(@raw, pointerof(v)); v
    end
    def read_f64 : Float64
      v = 0.0_f64; LibLF.lfx_read_f64(@raw, pointerof(v)); v
    end
    def read_string : String
      p = LibLF.lfx_read_string_alloc(@raw)
      return "" if p.null?
      s = String.new(p)
      LibLF.lfx_free(p)
      s
    end
    def read_bytes_z : Bytes
      rem = size - pos
      return Bytes.empty if rem <= 0
      buf = Bytes.new(rem.to_i32, 0_u8)
      n = LibLF.lfx_read_bytes_z(@raw, buf.to_unsafe, buf.size).to_i
      n > 0 ? buf[0, n] : Bytes.empty
    end
    def read_uid : Bytes
      buf = Bytes.new(32, 0_u8)
      LibLF.lfx_read_uid(@raw, buf.to_unsafe)
      buf
    end
    def p2p_uid : Bytes
      buf = Bytes.new(32, 0_u8)
      LibLF.lfx_data_p2p_uid(@raw, buf.to_unsafe)
      buf
    end
    def p2p_name : String
      buf = Bytes.new(512, 0_u8)
      LibLF.lfx_data_p2p_name(@raw, buf.to_unsafe, 512)
      String.new(buf.to_unsafe)
    end
  end

  def self.new_data_handle(method : String) : DataHandle
    DataHandle.new(method)
  end
  def self.new_data_handle_permanent(method : String) : DataHandle
    h = LibLF.lfx_data_create_permanent(method.to_unsafe)
    DataHandle.new(method, h, true)
  end

  class AppHandle
    getter raw : Void*
    def initialize(name : String, desc : String)
      @raw = LibLF.lfx_app_create(name.to_unsafe, desc.to_unsafe)
    end
    def name_from_lib : String
      buf = Bytes.new(512, 0_u8)
      LibLF.lfx_app_name(@raw, buf.to_unsafe, 512)
      String.new(buf.to_unsafe)
    end
    def close : Nil
      unless @raw.null?
        LibLF.lfx_app_free(@raw)
        @raw = Pointer(Void).null
      end
    end
  end

  class Framework
    @call_handlers = Hash(Int32, Proc(DataHandle, DataHandle, Nil)).new
    @notify_handlers = Hash(Int32, Proc(DataHandle, Nil)).new
    @call_ids = Hash(String, Int32).new
    @notify_ids = Hash(String, Int32).new
    @next_id = 100
    @async_handlers = Hash(Int32, Proc(Int32, DataHandle, Nil)).new

    def new_app(name : String, desc : String) : AppHandle
      AppHandle.new(name, desc)
    end
    private def next_id : Int32
      @next_id += 1
    end
    def register_call(app : AppHandle, method : String, desc : String, &block : DataHandle, DataHandle -> Nil) : Bool
      id = next_id
      rc = LibLF.lfx_register_call(app.raw, id, method.to_unsafe, desc.to_unsafe) != 0
      if rc
        @call_handlers[id] = block
        @call_ids[method.downcase] = id
      end
      rc
    end
    def register_notify(app : AppHandle, method : String, desc : String, &block : DataHandle -> Nil) : Bool
      id = next_id
      rc = LibLF.lfx_register_notify(app.raw, id, method.to_unsafe, desc.to_unsafe) != 0
      if rc
        @notify_handlers[id] = block
        @notify_ids[method.downcase] = id
      end
      rc
    end
    def unregister(app : AppHandle, method : String) : Bool
      rc = LibLF.lfx_unregister(app.raw, method.to_unsafe) != 0
      k = method.downcase
      if id = @call_ids.delete(k)
        @call_handlers.delete(id)
      end
      if id = @notify_ids.delete(k)
        @notify_handlers.delete(id)
      end
      rc
    end
    def register_p2p_call(method : String, desc : String, &block : DataHandle, DataHandle -> Nil) : Bool
      id = next_id
      rc = LibLF.lfx_register_p2p_call(id, method.to_unsafe, desc.to_unsafe) != 0
      if rc
        @call_handlers[id] = block
        @call_ids[method.downcase] = id
      end
      rc
    end
    def register_p2p_notify(method : String, desc : String, &block : DataHandle -> Nil) : Bool
      id = next_id
      rc = LibLF.lfx_register_p2p_notify(id, method.to_unsafe, desc.to_unsafe) != 0
      if rc
        @notify_handlers[id] = block
        @notify_ids[method.downcase] = id
      end
      rc
    end
    def unregister_p2p(method : String) : Bool
      rc = LibLF.lfx_unregister_p2p(method.to_unsafe) != 0
      k = method.downcase
      if id = @call_ids.delete(k)
        @call_handlers.delete(id)
      end
      if id = @notify_ids.delete(k)
        @notify_handlers.delete(id)
      end
      rc
    end
    def register_async(tag : Int32, &block : Int32, DataHandle -> Nil) : Nil
      @async_handlers[tag] = block
    end
    def call(target : String, param : DataHandle, timeout_ms : UInt64 = 5000_u64) : DataHandle
      p = LibLF.lfx_call(target.to_unsafe, param.raw, timeout_ms)
      DataHandle.new(param.method_name, p, true)
    end
    def notify(target : String, param : DataHandle) : Nil
      LibLF.lfx_notify(target.to_unsafe, param.raw)
    end
    def async_call(target : String, param : DataHandle, tag : Int32) : Bool
      LibLF.lfx_async_call(target.to_unsafe, param.raw, tag) != 0
    end
    def call_uid(uid : Bytes, param : DataHandle, timeout_ms : UInt64 = 5000_u64) : DataHandle
      p = LibLF.lfx_uid_call(uid.to_unsafe, param.raw, timeout_ms)
      DataHandle.new(param.method_name, p, true)
    end
    def notify_uid(uid : Bytes, param : DataHandle) : Nil
      LibLF.lfx_uid_notify(uid.to_unsafe, param.raw)
    end
    def async_call_uid(uid : Bytes, param : DataHandle, tag : Int32) : Bool
      LibLF.lfx_uid_async_call(uid.to_unsafe, param.raw, tag) != 0
    end
    def call_p2p(name : String, param : DataHandle, timeout_ms : UInt64 = 5000_u64) : DataHandle
      p = LibLF.lfx_p2pname_call(name.to_unsafe, param.raw, timeout_ms)
      DataHandle.new(param.method_name, p, true)
    end
    def notify_p2p(name : String, param : DataHandle) : Nil
      LibLF.lfx_p2pname_notify(name.to_unsafe, param.raw)
    end
    def async_call_p2p(name : String, param : DataHandle, tag : Int32) : Bool
      LibLF.lfx_p2pname_async_call(name.to_unsafe, param.raw, tag) != 0
    end
    def local_call(app : AppHandle, param : DataHandle) : DataHandle
      method = param.method_name
      hid = @call_ids[method.downcase]?
      raise "local_call: no handler for #{method}" unless hid
      res = LingoFuse.new_data_handle(method)
      @call_handlers[hid].call(param, res)
      res.set_pos(0)
      res
    end
    def local_notify(app : AppHandle, param : DataHandle) : Nil
      hid = @notify_ids[param.method_name.downcase]?
      raise "local_notify: no handler for #{param.method_name}" unless hid
      @notify_handlers[hid].call(param)
    end
    def pump_once(timeout_ms : Int32 = 0) : Bool
      ev = LibLF::Event.new
      return false unless LibLF.lfx_poll(pointerof(ev), timeout_ms) == 1
      if ev.kind == 1
        input = DataHandle.new("", ev.input, false)
        output = DataHandle.new("", ev.output, false)
        if h = @call_handlers[ev.handler]?
          h.call(input, output)
        end
        LibLF.lfx_event_reply(ev.event_id)
      elsif ev.kind == 2
        input = DataHandle.new("", ev.input, false)
        if h = @notify_handlers[ev.handler]?
          h.call(input)
        end
        LibLF.lfx_event_release(ev.event_id)
      elsif ev.kind == 3
        input = DataHandle.new("", ev.input, false)
        if h = @async_handlers[ev.handler]?
          @async_handlers.delete(ev.handler)
          h.call(ev.status, input)
        end
        LibLF.lfx_event_release(ev.event_id)
      else
        LibLF.lfx_event_release(ev.event_id)
      end
      true
    end
  end
  def self.new_framework : Framework
    Framework.new
  end
end