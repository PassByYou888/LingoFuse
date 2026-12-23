// -----------------------------------------------------------------------------
// test_unit.d -- in-process unit tests for the D LingoFuse binding.
// -----------------------------------------------------------------------------
module test_unit;

import std.stdio : writeln, writefln;
import std.conv : to;
import std.process : environment;
import lingofuse;

int passed = 0, failed = 0;

void check(bool cond, string name) {
    if (cond) { writeln("[PASS] ", name); passed++; }
    else { writeln("[FAIL] ", name); failed++; }
}

int main() {
    auto runtime = environment.get("LF_RUNTIME", "");
    writeln("=== LingoFuse D binding -- unit tests ===");

    check(loadRuntime(runtime), "runtime loads (" ~ lastError() ~ ")");
    check(bridgeVersion().length > 0, "bridge version reported");
    check(isLoaded(), "is_loaded is true");

    // --- typed data handle round trip ----------------------------------------
    {
        auto h = newDataHandle("types");
        check(h.writeI8(-8), "write i8");
        check(h.writeU8(0xFE), "write u8");
        check(h.writeI16(-12345), "write i16");
        check(h.writeU16(0xABCD), "write u16");
        check(h.writeI32(-123456789), "write i32");
        check(h.writeU32(0xDEADBEEF), "write u32");
        check(h.writeI64(-123456789012345L), "write i64");
        check(h.writeU64(0x0123456789ABCDEFUL), "write u64");
        check(h.writeF32(2.75f), "write f32");
        check(h.writeF64(3.141592653589793), "write f64");
        string text = "hello-中文-lf";
        check(h.writeString(text), "write string");
        ubyte[32] uid;
        foreach (i; 0 .. 32) uid[i] = cast(ubyte)(i + 1);
        check(h.writeUid(uid[]), "write uid");
        int expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + cast(int) text.length + 1 + 32;
        check(h.size() == expected, "payload size is exactly " ~ to!string(expected) ~ " bytes (got " ~ to!string(h.size()) ~ ")");
        check(h.pos() == expected, "position advanced to the end");
        h.setPos(0);
        check(h.readI8() == -8, "read i8");
        check(h.readU8() == 0xFE, "read u8");
        check(h.readI16() == -12345, "read i16");
        check(h.readU16() == 0xABCD, "read u16");
        check(h.readI32() == -123456789, "read i32");
        check(h.readU32() == 0xDEADBEEF, "read u32");
        check(h.readI64() == -123456789012345L, "read i64");
        check(h.readU64() == 0x0123456789ABCDEFUL, "read u64");
        check(h.readF32() == 2.75f, "read f32");
        check(h.readF64() == 3.141592653589793, "read f64");
        check(h.readString() == text, "read string (UTF-8 preserved)");
        auto back = h.readUid();
        check(back[] == uid[], "read uid");
        check(h.pos() == expected, "cursor at the end after reads");
        h.close();
    }

    // --- wire format corner cases --------------------------------------------
    {
        auto h = newDataHandle("empty");
        check(h.writeString(""), "write empty string");
        check(h.size() == 1, "empty string is a single NUL byte");
        h.setPos(0);
        check(h.readString() == "", "read empty string");
        h.close();
    }
    {
        auto h = newDataHandle("nul");
        ubyte[4] raw = [0x4A, 0x53, 0x4F, 0x4E];
        check(h.writeBytesZ(raw[]), "write 4 non-NUL bytes");
        h.setSize(4); h.setPos(0);
        auto s = h.readString();
        check(s == "JSON", "fault tolerant read without NUL returns remaining bytes (" ~ s ~ ")");
        check(h.pos() == 5, "cursor moved to size + 1 (got " ~ to!string(h.pos()) ~ ")");
        h.close();
    }
    {
        auto h = newDataHandle("seq");
        h.writeString("first"); h.writeString("second"); h.setPos(0);
        check(h.readString() == "first", "first of two strings");
        check(h.readString() == "second", "second of two strings");
        h.close();
    }
    {
        auto h = newDataHandlePermanent("perm");
        h.writeI32(42); h.setPos(0);
        check(h.readI32() == 42, "permanent handle round trip");
        h.close();
    }
    {
        auto h = newDataHandle("side");
        auto uid = h.p2pUid();
        bool allZero = true;
        foreach (b; uid) if (b != 0) allZero = false;
        check(allZero, "p2p_uid on a non-input handle is zero-filled");
        check(h.p2pName() == "", "p2p_name on a non-input handle is empty");
        h.close();
    }

    // --- app handle, registration, local dispatch -----------------------------
    auto fw = new Framework();
    auto app = fw.newApp("d_unit_app", "D unit test app");
    check(app.raw !is null, "app handle created");
    check(app.nameFromLib() == "d_unit_app", "app name read back");
    check(fw.registerCall(app, "add", "a+b", (DataHandle inp, DataHandle outH) {
        outH.writeI32(inp.readI32() + inp.readI32());
    }), "register call add");
    check(!fw.registerCall(app, "add", "duplicate", (DataHandle a, DataHandle b) {}), "duplicate registration rejected");

    int notifyValue = 0;
    check(fw.registerNotify(app, "ping", "one-way", (DataHandle inp) {
        notifyValue = inp.readI32();
    }), "register notify ping");

    {
        auto p = newDataHandle("add"); p.writeI32(5); p.writeI32(7); p.setPos(0);
        auto r = fw.localCall(app, p);
        check(r.size() == 4 && r.readI32() == 12, "local_call add(5, 7) == 12");
        r.close(); p.close();
    }
    {
        auto n = newDataHandle("ping"); n.writeI32(99); n.setPos(0);
        fw.localNotify(app, n);
        check(notifyValue == 99, "local_notify delivered value 99");
        n.close();
    }
    {
        auto p2 = newDataHandle("ADD"); p2.writeI32(1); p2.writeI32(2); p2.setPos(0);
        auto r2 = fw.localCall(app, p2);
        check(r2.readI32() == 3, "local_call is case-insensitive on API name");
        r2.close(); p2.close();
    }

    check(fw.unregister(app, "ping"), "unregister ping succeeds");
    check(fw.registerP2pCall("d_p2p_probe", "p2p probe", (DataHandle inp, DataHandle outH) { outH.writeI32(7); }), "register_p2p_call accepted");
    check(fw.unregisterP2p("d_p2p_probe"), "unregister_p2p succeeds");

    // --- options ---------------------------------------------------------------
    setQuiet(true);
    check(getBoolOption("Quiet"), "Quiet option round trip (true)");
    setOverlapConnection(true);
    check(getBoolOption("Overlap_Connection"), "Overlap_Connection option round trip");
    setWaitConnectionTimeout(12345);
    check(getOption("Wait_Connection_Timeout") == "12345", "Wait_Connection_Timeout option round trip");
    setP2pName("d-unit-p2p");
    check(getOption("LF_P2P_name") == "d-unit-p2p", "LF_P2P_name option round trip");

    // --- queries on an unprepared process --------------------------------------
    check(!checkApp("definitely_not_there"), "check_app false for unknown app");
    check(!waitForApi("definitely_not_there", "add", 300), "wait_for_api times out on unknown app");
    ubyte[32] zeroUid;
    check(!checkUid(zeroUid[]), "check_uid false for null uid");

    app.close();
    shutdown();

    writefln("[RESULT] passed=%d failed=%d", passed, failed);
    return failed > 0 ? 1 : 0;
}