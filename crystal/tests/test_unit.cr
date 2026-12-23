require "../lingofuse/lingofuse"

passed = 0
failed = 0
check = ->(cond : Bool, name : String) do
  if cond
    puts "[PASS] #{name}"
    passed += 1
  else
    puts "[FAIL] #{name}"
    failed += 1
  end
end

puts "=== LingoFuse Crystal binding -- unit tests ==="
check.call(LingoFuse.load_runtime, "runtime loads (#{LingoFuse.last_error})")
check.call(LingoFuse.bridge_version.size > 0, "bridge version reported")
check.call(LingoFuse.is_loaded, "is_loaded is true")

# --- typed data handle round trip -------------------------------------------
h = LingoFuse.new_data_handle("types")
check.call(h.write_i8(-8_i8), "write i8")
check.call(h.write_u8(0xFE_u8), "write u8")
check.call(h.write_i16(-12345_i16), "write i16")
check.call(h.write_u16(0xABCD_u16), "write u16")
check.call(h.write_i32(-123456789_i32), "write i32")
check.call(h.write_u32(0xDEADBEEF_u32), "write u32")
check.call(h.write_i64(-123456789012345_i64), "write i64")
check.call(h.write_u64(0x0123456789ABCDEF_u64), "write u64")
check.call(h.write_f32(2.75_f32), "write f32")
check.call(h.write_f64(3.141592653589793_f64), "write f64")
text = "hello-中文-lf"
check.call(h.write_string(text), "write string")
uid = Bytes.new(32) { |i| (i + 1).to_u8 }
check.call(h.write_uid(uid), "write uid")
expected = 1_i64 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + text.bytesize + 1 + 32
check.call(h.size == expected, "payload size is exactly #{expected} bytes (got #{h.size})")
check.call(h.pos == expected, "position advanced to the end")

h.set_pos(0)
check.call(h.read_i8 == -8_i8, "read i8")
check.call(h.read_u8 == 0xFE_u8, "read u8")
check.call(h.read_i16 == -12345_i16, "read i16")
check.call(h.read_u16 == 0xABCD_u16, "read u16")
check.call(h.read_i32 == -123456789_i32, "read i32")
check.call(h.read_u32 == 0xDEADBEEF_u32, "read u32")
check.call(h.read_i64 == -123456789012345_i64, "read i64")
check.call(h.read_u64 == 0x0123456789ABCDEF_u64, "read u64")
check.call(h.read_f32 == 2.75_f32, "read f32")
check.call(h.read_f64 == 3.141592653589793_f64, "read f64")
check.call(h.read_string == text, "read string (UTF-8 preserved)")
back = h.read_uid
uid_ok = back.size == 32 && (0...32).all? { |i| back[i] == (i + 1).to_u8 }
check.call(uid_ok, "read uid")
check.call(h.pos == expected, "cursor at the end after reads")
h.close

# --- wire format corner cases -----------------------------------------------
h = LingoFuse.new_data_handle("empty")
check.call(h.write_string(""), "write empty string")
check.call(h.size == 1, "empty string is a single NUL byte")
h.set_pos(0)
check.call(h.read_string == "", "read empty string")
h.close

h = LingoFuse.new_data_handle("nul")
check.call(h.write_bytes_z(Bytes[0x4A_u8, 0x53_u8, 0x4F_u8, 0x4E_u8]), "write raw bytes without NUL")
h.set_size(4)
h.set_pos(0)
s = h.read_string
check.call(s == "JSON", "fault tolerant read without NUL returns remaining bytes (#{s})")
check.call(h.pos == 5, "cursor moved to size + 1 (got #{h.pos})")
h.close

h = LingoFuse.new_data_handle("seq")
h.write_string("first")
h.write_string("second")
h.set_pos(0)
check.call(h.read_string == "first", "first of two strings")
check.call(h.read_string == "second", "second of two strings")
h.close

h = LingoFuse.new_data_handle_permanent("perm")
h.write_i32(42)
h.set_pos(0)
check.call(h.read_i32 == 42, "permanent handle round trip")
h.close

# --- side data on a self-created handle is the documented zero value --------
h = LingoFuse.new_data_handle("side")
suid = h.p2p_uid
check.call(suid.size == 32 && suid.all? { |b| b == 0_u8 }, "p2p_uid on a non-input handle is zero-filled")
check.call(h.p2p_name == "", "p2p_name on a non-input handle is empty")
h.close

# --- app handle, registration, local dispatch -------------------------------
fw = LingoFuse.new_framework
app = fw.new_app("crystal_unit_app", "Crystal unit test app")
check.call(!app.raw.null?, "app handle created")
check.call(app.name_from_lib == "crystal_unit_app", "app name read back")
check.call(fw.register_call(app, "add", "a+b") { |inp, o| o.write_i32(inp.read_i32 + inp.read_i32) }, "register call add")
check.call(!fw.register_call(app, "add", "duplicate") { |inp, o| }, "duplicate registration rejected")

notify_value = 0_i32
check.call(fw.register_notify(app, "ping", "one-way") { |inp| notify_value = inp.read_i32 }, "register notify ping")

p = LingoFuse.new_data_handle("add")
p.write_i32(5)
p.write_i32(7)
p.set_pos(0)
r = fw.local_call(app, p)
check.call(r.size == 4 && r.read_i32 == 12, "local_call add(5, 7) == 12")
r.close
p.close

n = LingoFuse.new_data_handle("ping")
n.write_i32(99)
n.set_pos(0)
fw.local_notify(app, n)
check.call(notify_value == 99, "local_notify delivered value 99")
n.close

p2 = LingoFuse.new_data_handle("ADD")
p2.write_i32(1)
p2.write_i32(2)
p2.set_pos(0)
r2 = fw.local_call(app, p2)
check.call(r2.read_i32 == 3, "local_call is case-insensitive on API name")
r2.close
p2.close

check.call(fw.unregister(app, "ping"), "unregister ping succeeds")
check.call(fw.register_p2p_call("crystal_p2p_probe", "p2p probe") { |inp, o| o.write_i32(7) }, "register_p2p_call accepted")
check.call(fw.unregister_p2p("crystal_p2p_probe"), "unregister_p2p succeeds")

# --- options -----------------------------------------------------------------
LingoFuse.set_quiet(true)
check.call(LingoFuse.get_bool_option("Quiet"), "Quiet option round trip (true)")
LingoFuse.set_overlap_connection(true)
check.call(LingoFuse.get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip")
LingoFuse.set_wait_connection_timeout(12345)
check.call(LingoFuse.get_option("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip")
LingoFuse.set_p2p_name("crystal-unit-p2p")
check.call(LingoFuse.get_option("LF_P2P_name") == "crystal-unit-p2p", "LF_P2P_name option round trip")

# --- queries on an unprepared process ---------------------------------------
check.call(!LingoFuse.check_app("definitely_not_there"), "check_app false for unknown app")
check.call(!LingoFuse.wait_for_api("definitely_not_there", "add", 300), "wait_for_api times out on unknown app")
check.call(!LingoFuse.check_uid(Bytes.new(32, 0_u8)), "check_uid false for null uid")

app.close
LingoFuse.shutdown
puts "[RESULT] passed=#{passed} failed=#{failed}"
exit 1 if failed > 0