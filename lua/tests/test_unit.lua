-- -----------------------------------------------------------------------------
-- test_unit.lua -- in-process unit tests for the LuaJIT LingoFuse binding.
-- Run: luajit tests/test_unit.lua   (LF_RUNTIME may point at the runtime dir)
-- -----------------------------------------------------------------------------
package.path = (debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\][^/\\]*$") or ".") .. "/../lingofuse/?.lua;" .. package.path
local lf = require("lingofuse")

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        io.stdout:write("[PASS] " .. name .. "\n")
        passed = passed + 1
    else
        io.stdout:write("[FAIL] " .. name .. "\n")
        failed = failed + 1
    end
end

io.stdout:write("=== LingoFuse LuaJIT binding -- unit tests ===\n")
local runtime = os.getenv("LF_RUNTIME") or ""
check(lf.load_runtime(runtime), "runtime loads (" .. lf.last_error() .. ")")
check(#lf.bridge_version() > 0, "bridge version reported")
check(lf.is_loaded(), "is_loaded is true")

-- --- typed data handle round trip --------------------------------------------
do
    local h = lf.new_data_handle("types")
    check(h:write_i8(-8), "write i8")
    check(h:write_u8(0xFE), "write u8")
    check(h:write_i16(-12345), "write i16")
    check(h:write_u16(0xABCD), "write u16")
    check(h:write_i32(-123456789), "write i32")
    check(h:write_u32(0xDEADBEEF), "write u32")
    check(h:write_i64(-123456789012345), "write i64")
    check(h:write_u64(0x00123456789ABCDE), "write u64")
    check(h:write_f32(2.75), "write f32")
    check(h:write_f64(3.141592653589793), "write f64")
    local text = "hello-中文-lf"
    check(h:write_string(text), "write string")
    local uid = {}
    for i = 1, 32 do uid[i] = string.char(i) end
    uid = table.concat(uid)
    check(h:write_uid(uid), "write uid")
    local expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + #text + 1 + 32
    check(h:size() == expected, "payload size is exactly " .. expected .. " bytes (got " .. h:size() .. ")")
    check(h:pos() == expected, "position advanced to the end")
    h:set_pos(0)
    check(h:read_i8() == -8, "read i8")
    check(h:read_u8() == 0xFE, "read u8")
    check(h:read_i16() == -12345, "read i16")
    check(h:read_u16() == 0xABCD, "read u16")
    check(h:read_i32() == -123456789, "read i32")
    check(h:read_u32() == 0xDEADBEEF, "read u32")
    check(h:read_i64() == -123456789012345, "read i64")
    check(h:read_u64() == 0x00123456789ABCDE, "read u64")
    check(h:read_f32() == 2.75, "read f32")
    check(h:read_f64() == 3.141592653589793, "read f64")
    check(h:read_string() == text, "read string (UTF-8 preserved)")
    check(h:read_uid() == uid, "read uid")
    check(h:pos() == expected, "cursor at the end after reads")
    h:close()
end

-- --- wire format corner cases ------------------------------------------------
do
    local h = lf.new_data_handle("empty")
    check(h:write_string(""), "write empty string")
    check(h:size() == 1, "empty string is a single NUL byte")
    h:set_pos(0)
    check(h:read_string() == "", "read empty string")
    h:close()
end
do
    local h = lf.new_data_handle("nul")
    check(h:write_bytes_z({0x4A, 0x53, 0x4F, 0x4E}), "write 4 non-NUL bytes")
    h:set_size(4); h:set_pos(0)
    local s = h:read_string()
    check(s == "JSON", "fault tolerant read without NUL returns remaining bytes (" .. s .. ")")
    check(h:pos() == 5, "cursor moved to size + 1 (got " .. h:pos() .. ")")
    h:close()
end
do
    local h = lf.new_data_handle("seq")
    h:write_string("first"); h:write_string("second"); h:set_pos(0)
    check(h:read_string() == "first", "first of two strings")
    check(h:read_string() == "second", "second of two strings")
    h:close()
end
do
    local h = lf.new_data_handle_permanent("perm")
    h:write_i32(42); h:set_pos(0)
    check(h:read_i32() == 42, "permanent handle round trip")
    h:close()
end
do
    local h = lf.new_data_handle("side")
    check(h:p2p_uid() == string.rep("\0", 32), "p2p_uid on a non-input handle is zero-filled")
    check(h:p2p_name() == "", "p2p_name on a non-input handle is empty")
    h:close()
end

-- --- app handle, registration, local dispatch ---------------------------------
local fw = lf.new_framework()
local app = fw:new_app("lua_unit_app", "LuaJIT unit test app")
check(app.raw ~= nil, "app handle created")
check(app:name_from_lib() == "lua_unit_app", "app name read back")
check(fw:register_call(app, "add", "a+b", function(inp, out)
    out:write_i32(inp:read_i32() + inp:read_i32())
end), "register call add")
check(not fw:register_call(app, "add", "duplicate", function() end), "duplicate registration rejected")

local notify_value = 0
check(fw:register_notify(app, "ping", "one-way", function(inp) notify_value = inp:read_i32() end), "register notify ping")

local p = lf.new_data_handle("add"); p:write_i32(5); p:write_i32(7); p:set_pos(0)
local r = fw:local_call(app, p)
check(r:size() == 4 and r:read_i32() == 12, "local_call add(5, 7) == 12")
r:close(); p:close()

local n = lf.new_data_handle("ping"); n:write_i32(99); n:set_pos(0)
fw:local_notify(app, n)
check(notify_value == 99, "local_notify delivered value 99")
n:close()

local p2 = lf.new_data_handle("ADD"); p2:write_i32(1); p2:write_i32(2); p2:set_pos(0)
local r2 = fw:local_call(app, p2)
check(r2:read_i32() == 3, "local_call is case-insensitive on API name")
r2:close(); p2:close()

check(fw:unregister(app, "ping"), "unregister ping succeeds")
check(fw:register_p2p_call("lua_p2p_probe", "p2p probe", function(inp, out) out:write_i32(7) end), "register_p2p_call accepted")
check(fw:unregister_p2p("lua_p2p_probe"), "unregister_p2p succeeds")

-- --- options -------------------------------------------------------------------
lf.set_quiet(true)
check(lf.get_bool_option("Quiet"), "Quiet option round trip (true)")
lf.set_overlap_connection(true)
check(lf.get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip")
lf.set_wait_connection_timeout(12345)
check(lf.get_option("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip")
lf.set_p2p_name("lua-unit-p2p")
check(lf.get_option("LF_P2P_name") == "lua-unit-p2p", "LF_P2P_name option round trip")

-- --- queries on an unprepared process ------------------------------------------
check(not lf.check_app("definitely_not_there"), "check_app false for unknown app")
check(not lf.wait_for_api("definitely_not_there", "add", 300), "wait_for_api times out on unknown app")
check(not lf.check_uid(string.rep("\0", 32)), "check_uid false for null uid")

app:close()
lf.shutdown()

io.stdout:write(string.format("[RESULT] passed=%d failed=%d\n", passed, failed))
os.exit(failed > 0 and 1 or 0)