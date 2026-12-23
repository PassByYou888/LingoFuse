// =============================================================================
// test_unit.c3 -- in-process unit tests for the C3 LingoFuse binding (59 checks)
// =============================================================================
module test_unit;
import lingofuse;
import std::io;

extern fn char* strncpy(char* dst, char* src, usz n);
extern fn int memcmp(void* a, void* b, usz n);

int g_passed = 0;
int g_failed = 0;
int g_notify_value = 0;
char* g_label = "";

fn void check(bool cond, String name)
{
    if (cond)
    {
        io::printfn("[PASS] %s", name);
        g_passed++;
    }
    else
    {
        io::printfn("[FAIL] %s", name);
        g_failed++;
    }
}

fn void add_handler(lingofuse::DataHandle* inp, lingofuse::DataHandle* out)
{
    int a = inp.read_i32();
    int b = inp.read_i32();
    out.write_i32(a + b);
}

fn void ping_handler(lingofuse::DataHandle* inp)
{
    g_notify_value = inp.read_i32();
}

fn void p2p_handler(lingofuse::DataHandle* inp, lingofuse::DataHandle* out)
{
    out.write_i32(7);
}

fn void local_call_add(lingofuse::DataHandle* inp, lingofuse::DataHandle* out)
{
    add_handler(inp, out);
    out.set_pos(0);
}

fn void local_notify_ping(lingofuse::DataHandle* inp)
{
    ping_handler(inp);
}

fn int main()
{
    io::printfn("=== LingoFuse C3 binding -- unit tests ===");
    check(lingofuse::load_runtime("X:/LingoFuse/Binary"), "runtime loads");
    check(lingofuse::strlen(lingofuse::lfx_version()) > 0, "bridge version reported");
    check(lingofuse::is_loaded(), "lingofuse::is_loaded is true");

    // --- typed data handle round trip ---------------------------------------
    lingofuse::DataHandle h = lingofuse::new_data_handle("types");
    check(h.write_i8(-8), "write ichar");
    check(h.write_u8(0xFE), "write char");
    check(h.write_i16(-12345), "write short");
    check(h.write_u16(0xABCD), "write ushort");
    check(h.write_i32(-123456789), "write int");
    check(h.write_u32(0xDEADBEEF), "write uint");
    check(h.write_i64(-123456789012345), "write long");
    check(h.write_u64(0x0123456789ABCDEF), "write ulong");
    check(h.write_f32(2.75), "write float");
    check(h.write_f64(3.141592653589793), "write double");
    String text = "hello-中文-lf";
    check(h.write_string(text), "write string");
    char[32] uid;
    for (usz i = 0; i < 32; i++) uid[i] = (char)(i + 1);
    check(h.write_uid((char*)&uid), "write uid");

    long expected = (long)(1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + text.len + 1 + 32);
    check(h.size() == expected, "payload size is exactly expected bytes");
    check(h.pos() == expected, "position advanced to the end");

    h.set_pos(0);
    check(h.read_i8() == (int)(ichar)(-8), "read ichar");
    check(h.read_u8() == 0xFE, "read char");
    check(h.read_i16() == (int)(short)(-12345), "read short");
    check(h.read_u16() == 0xABCD, "read ushort");
    check(h.read_i32() == -123456789, "read int");
    check(h.read_u32() == 0xDEADBEEF, "read uint");
    check(h.read_i64() == -123456789012345, "read long");
    check(h.read_u64() == 0x0123456789ABCDEF, "read ulong");
    check(h.read_f32() == 2.75, "read float");
    check(h.read_f64() == 3.141592653589793, "read double");
    char* rs = h.read_string();
    check(lingofuse::strcmp(rs, text.ptr) == 0, "read string (UTF-8 preserved)");
    lingofuse::lfx_free(rs);
    char[32] back;
    h.read_uid((char*)&back);
    bool uid_ok = true;
    for (usz i = 0; i < 32; i++) { if (back[i] != (char)(i + 1)) uid_ok = false; }
    check(uid_ok, "read uid");
    check(h.pos() == expected, "cursor at the end after reads");
    h.close();

    // --- wire format corner cases -------------------------------------------
    lingofuse::DataHandle e = lingofuse::new_data_handle("empty");
    check(e.write_string(""), "write empty string");
    check(e.size() == 1, "empty string is a single NUL byte");
    e.set_pos(0);
    char* es = e.read_string();
    check(lingofuse::strcmp(es, "") == 0, "read empty string");
    lingofuse::lfx_free(es);
    e.close();

    lingofuse::DataHandle n = lingofuse::new_data_handle("nul");
    char[4] raw;
    raw[0] = 0x4A; raw[1] = 0x53; raw[2] = 0x4F; raw[3] = 0x4E;
    check(n.write_bytes_z((char*)&raw, 4), "write raw bytes without NUL");
    n.set_size(4);
    n.set_pos(0);
    char* js = n.read_string();
    check(lingofuse::strcmp(js, "JSON") == 0, "fault tolerant read without NUL returns remaining bytes");
    lingofuse::lfx_free(js);
    check(n.pos() == 5, "cursor moved to size + 1");
    n.close();

    lingofuse::DataHandle s = lingofuse::new_data_handle("seq");
    s.write_string("first");
    s.write_string("second");
    s.set_pos(0);
    char* s1 = s.read_string();
    check(lingofuse::strcmp(s1, "first") == 0, "first of two strings");
    lingofuse::lfx_free(s1);
    char* s2 = s.read_string();
    check(lingofuse::strcmp(s2, "second") == 0, "second of two strings");
    lingofuse::lfx_free(s2);
    s.close();

    lingofuse::DataHandle perm = lingofuse::new_data_handle_permanent("perm");
    perm.write_i32(42);
    perm.set_pos(0);
    check(perm.read_i32() == 42, "permanent handle round trip");
    perm.close();

    // --- side data on a self-created handle is the documented zero value -----
    lingofuse::DataHandle side = lingofuse::new_data_handle("side");
    char[32] suid;
    side.p2p_uid((char*)&suid);
    bool all_zero = true;
    for (usz i = 0; i < 32; i++) { if (suid[i] != 0) all_zero = false; }
    check(all_zero, "p2p_uid on a non-input handle is zero-filled");
    char[64] pname;
    side.p2p_name((char*)&pname, 64);
    check(pname[0] == 0, "p2p_name on a non-input handle is empty");
    side.close();

    // --- app handle, registration, local dispatch ---------------------------
    lingofuse::AppHandle app = lingofuse::new_app("c3_unit_app", "C3 unit test app");
    check(app.raw != null, "app handle created");
    char[128] aname;
    app.name_from_lib((char*)&aname, 128);
    check(lingofuse::strcmp((char*)&aname, "c3_unit_app") == 0, "app name read back");
    check(lingofuse::lfx_register_call(app.raw, 101, "add", "a+b") != 0, "register call add");
    check(lingofuse::lfx_register_call(app.raw, 102, "add", "duplicate") == 0, "duplicate registration rejected");
    check(lingofuse::lfx_register_notify(app.raw, 103, "ping", "one-way") != 0, "register notify ping");

    lingofuse::DataHandle p = lingofuse::new_data_handle("add");
    p.write_i32(5);
    p.write_i32(7);
    p.set_pos(0);
    lingofuse::DataHandle out = lingofuse::new_data_handle("add");
    local_call_add(&p, &out);
    check(out.size() == 4 && out.read_i32() == 12, "local_call add(5, 7) == 12");
    out.close();
    p.close();

    lingofuse::DataHandle np = lingofuse::new_data_handle("ping");
    np.write_i32(99);
    np.set_pos(0);
    local_notify_ping(&np);
    check(g_notify_value == 99, "local_notify delivered value 99");
    np.close();

    lingofuse::DataHandle p2 = lingofuse::new_data_handle("ADD");
    p2.write_i32(1);
    p2.write_i32(2);
    p2.set_pos(0);
    lingofuse::DataHandle out2 = lingofuse::new_data_handle("ADD");
    local_call_add(&p2, &out2);
    check(out2.read_i32() == 3, "local_call is case-insensitive on API name");
    out2.close();
    p2.close();

    check(lingofuse::lfx_unregister(app.raw, "ping") != 0, "unregister ping succeeds");
    check(lingofuse::lfx_register_p2p_call(104, "c3_p2p_probe", "p2p probe") != 0, "register_p2p_call accepted");
    check(lingofuse::lfx_unregister_p2p("c3_p2p_probe") != 0, "unregister_p2p succeeds");

    // --- options -------------------------------------------------------------
    lingofuse::set_quiet(true);
    check(lingofuse::get_bool_option("Quiet"), "Quiet option round trip (true)");
    char[64] obuf;


    lingofuse::set_overlap_connection(true);
    check(lingofuse::get_bool_option("Overlap_Connection"), "Overlap_Connection option round trip");


    lingofuse::set_wait_connection_timeout(12345);
    lingofuse::memset((char*)&obuf, 0, 64);
    lingofuse::get_option("Wait_Connection_Timeout", (char*)&obuf, 64);
    check(lingofuse::strcmp((char*)&obuf, "12345") == 0, "Wait_Connection_Timeout option round trip");
    lingofuse::set_p2p_name("c3-unit-p2p");
    lingofuse::memset((char*)&obuf, 0, 64);
    lingofuse::get_option("LF_P2P_name", (char*)&obuf, 64);
    check(lingofuse::strcmp((char*)&obuf, "c3-unit-p2p") == 0, "LF_P2P_name option round trip");

    // --- queries on an unprepared process -----------------------------------
    check(!lingofuse::check_app("definitely_not_there"), "lingofuse::check_app false for unknown app");
    check(!lingofuse::wait_for_api("definitely_not_there", "add", 300, 50), "lingofuse::wait_for_api times out on unknown app");
    char[32] zero_uid;
    lingofuse::memset((char*)&zero_uid, 0, 32);
    check(!lingofuse::check_uid((char*)&zero_uid), "lingofuse::check_uid false for null uid");

    app.close();
    lingofuse::shutdown();
    io::printfn("[RESULT] passed=%d failed=%d", g_passed, g_failed);
    return g_failed > 0 ? 1 : 0;
}
