/* -----------------------------------------------------------------------------
 * lingofuse_tcl.c -- Tcl 9 extension exposing the LingoFuse flat C bridge.
 *
 * One Tcl command `lfx <op> ?args...?` dispatches to lf_bridge.dll (compiled
 * from lf_bridge.c and linked against tclstub.lib).  The high-level OO API
 * lives in lingofuse.tcl; this file is the FFI shim equivalent to LuaJIT FFI /
 * FFI::Platypus / JNA.
 * ---------------------------------------------------------------------------*/
#include <tcl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "lf_bridge.h"


static void *ptr_arg(Tcl_Interp *ip, Tcl_Obj *o) { Tcl_WideInt v = 0; Tcl_GetWideIntFromObj(ip, o, &v); return (void *)(uintptr_t)v; }
static Tcl_WideInt int_arg(Tcl_Interp *ip, Tcl_Obj *o) { Tcl_WideInt v = 0; Tcl_GetWideIntFromObj(ip, o, &v); return v; }
static double dbl_arg(Tcl_Interp *ip, Tcl_Obj *o) { double v = 0; Tcl_GetDoubleFromObj(ip, o, &v); return v; }
#define P(i)  ptr_arg(interp, objv[i])
#define W(i)  int_arg(interp, objv[i])
#define S(i)  Tcl_GetString(objv[i])
#define D(i)  dbl_arg(interp, objv[i])
#define BA(i,len) ((unsigned char *)Tcl_GetByteArrayFromObj(objv[i], &len))

static Tcl_Obj *new_bytes(const void *p, int n) { return Tcl_NewByteArrayObj((const unsigned char *)p, n); }
static Tcl_Obj *new_ptr(void *p) { return Tcl_NewWideIntObj((Tcl_WideInt)(uintptr_t)p); }

static int cmd_lfx(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    static const char *ops =
        "version last_error load loaded unload now_ms sleep_ms free events_clear poll_event event_reply event_release "
        "data_create data_create_permanent data_free data_pos data_setpos data_size data_setsize data_p2p_uid data_p2p_name data_write data_read "
        "write_i8 write_u8 write_i16 write_u16 write_i32 write_u32 write_i64 write_u64 write_f32 write_f64 write_string write_bytes_z write_uid "
        "read_i8 read_u8 read_i16 read_u16 read_i32 read_u32 read_i64 read_u64 read_f32 read_f64 read_string read_bytes_z read_uid "
        "app_create app_free app_name generate_app_name bind_app register_call register_notify unregister register_p2p_call register_p2p_notify unregister_p2p "
        "reset_prepare prepare_service prepare_client prepare_done exit_main_thread check_main_thread shutdown "
        "call async_call async_sequenced_call notify sequenced_notify uid_call uid_async_call uid_async_sequenced_call uid_notify uid_sequenced_notify "
        "p2pname_call p2pname_async_call p2pname_async_sequenced_call p2pname_notify p2pname_sequenced_notify "
        "check_app check_api check_uid check_uid_api check_p2pname check_p2pname_api "
        "set_option get_option status_count get_status post_status set_network_event";
    (void)cd;
    if (objc < 2) { Tcl_WrongNumArgs(interp, 1, objv, "op ?args...?"); return TCL_ERROR; }
    const char *op = Tcl_GetString(objv[1]);
    Tcl_Size len = 0;
    Tcl_Obj *r = NULL;

    if (!strcmp(op, "version")) { r = Tcl_NewStringObj(lfx_version(), -1); }
    else if (!strcmp(op, "last_error")) { r = Tcl_NewStringObj(lfx_last_error(), -1); }
    else if (!strcmp(op, "load")) { r = Tcl_NewIntObj(lfx_load(S(2))); }
    else if (!strcmp(op, "loaded")) { r = Tcl_NewIntObj(lfx_loaded()); }
    else if (!strcmp(op, "unload")) { lfx_unload(); r = Tcl_NewObj(); }
    else if (!strcmp(op, "now_ms")) { r = Tcl_NewWideIntObj(lfx_now_ms()); }
    else if (!strcmp(op, "sleep_ms")) { lfx_sleep_ms((int32_t)W(2)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "free")) { lfx_free(P(2)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "events_clear")) { r = Tcl_NewIntObj(lfx_events_clear()); }
    else if (!strcmp(op, "poll_event")) {
        lfx_event ev; memset(&ev, 0, sizeof(ev));
        if (lfx_poll(&ev, (int32_t)W(2)) != 1) { r = Tcl_NewListObj(0, NULL); }
        else {
            Tcl_Obj *l = Tcl_NewListObj(0, NULL);
            Tcl_ListObjAppendElement(interp, l, Tcl_NewIntObj(ev.kind));
            Tcl_ListObjAppendElement(interp, l, Tcl_NewIntObj(ev.handler));
            Tcl_ListObjAppendElement(interp, l, Tcl_NewIntObj(ev.event_id));
            Tcl_ListObjAppendElement(interp, l, Tcl_NewIntObj(ev.status));
            Tcl_ListObjAppendElement(interp, l, new_ptr(ev.input));
            Tcl_ListObjAppendElement(interp, l, new_ptr(ev.output));
            Tcl_ListObjAppendElement(interp, l, Tcl_NewWideIntObj(ev.payload_size));
            Tcl_ListObjAppendElement(interp, l, Tcl_NewStringObj(ev.addr, -1));
            r = l;
        }
    }
    else if (!strcmp(op, "event_reply")) { r = Tcl_NewIntObj(lfx_event_reply((int32_t)W(2))); }
    else if (!strcmp(op, "event_release")) { r = Tcl_NewIntObj(lfx_event_release((int32_t)W(2))); }
    else if (!strcmp(op, "data_create")) { r = new_ptr(lfx_data_create(S(2))); }
    else if (!strcmp(op, "data_create_permanent")) { r = new_ptr(lfx_data_create_permanent(S(2))); }
    else if (!strcmp(op, "data_free")) { lfx_data_free(P(2)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "data_pos")) { r = Tcl_NewWideIntObj(lfx_data_pos(P(2))); }
    else if (!strcmp(op, "data_setpos")) { lfx_data_setpos(P(2), W(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "data_size")) { r = Tcl_NewWideIntObj(lfx_data_size(P(2))); }
    else if (!strcmp(op, "data_setsize")) { lfx_data_setsize(P(2), W(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "data_p2p_uid")) { unsigned char u[32]; lfx_data_p2p_uid(P(2), u); r = new_bytes(u, 32); }
    else if (!strcmp(op, "data_p2p_name")) { char b[512]; lfx_data_p2p_name(P(2), b, 512); r = Tcl_NewStringObj(b, -1); }
    else if (!strcmp(op, "write_i8")) { r = Tcl_NewIntObj(lfx_write_i8(P(2), (int32_t)W(3))); }
    else if (!strcmp(op, "write_u8")) { r = Tcl_NewIntObj(lfx_write_u8(P(2), (uint32_t)W(3))); }
    else if (!strcmp(op, "write_i16")) { r = Tcl_NewIntObj(lfx_write_i16(P(2), (int32_t)W(3))); }
    else if (!strcmp(op, "write_u16")) { r = Tcl_NewIntObj(lfx_write_u16(P(2), (uint32_t)W(3))); }
    else if (!strcmp(op, "write_i32")) { r = Tcl_NewIntObj(lfx_write_i32(P(2), (int32_t)W(3))); }
    else if (!strcmp(op, "write_u32")) { r = Tcl_NewIntObj(lfx_write_u32(P(2), (uint32_t)W(3))); }
    else if (!strcmp(op, "write_i64")) { r = Tcl_NewIntObj(lfx_write_i64(P(2), (int64_t)W(3))); }
    else if (!strcmp(op, "write_u64")) { r = Tcl_NewIntObj(lfx_write_u64(P(2), (uint64_t)W(3))); }
    else if (!strcmp(op, "write_f32")) { r = Tcl_NewIntObj(lfx_write_f32(P(2), (float)D(3))); }
    else if (!strcmp(op, "write_f64")) { r = Tcl_NewIntObj(lfx_write_f64(P(2), D(3))); }
    else if (!strcmp(op, "write_string")) { r = Tcl_NewIntObj(lfx_write_string(P(2), S(3))); }
    else if (!strcmp(op, "write_bytes_z")) { unsigned char *b = BA(3, len); r = Tcl_NewIntObj(lfx_write_bytes_z(P(2), b, len)); }
    else if (!strcmp(op, "write_uid")) { unsigned char *b = BA(3, len); r = Tcl_NewIntObj(lfx_write_uid(P(2), b)); }
    else if (!strcmp(op, "data_write")) { unsigned char *b = BA(3, len); r = Tcl_NewWideIntObj(lfx_data_write(P(2), b, len)); }
    else if (!strcmp(op, "read_i8")) { int32_t v = 0; lfx_read_i8(P(2), &v); r = Tcl_NewIntObj(v); }
    else if (!strcmp(op, "read_u8")) { uint32_t v = 0; lfx_read_u8(P(2), &v); r = Tcl_NewWideIntObj(v); }
    else if (!strcmp(op, "read_i16")) { int32_t v = 0; lfx_read_i16(P(2), &v); r = Tcl_NewIntObj(v); }
    else if (!strcmp(op, "read_u16")) { uint32_t v = 0; lfx_read_u16(P(2), &v); r = Tcl_NewWideIntObj(v); }
    else if (!strcmp(op, "read_i32")) { int32_t v = 0; void* hh = P(2); int rc = lfx_read_i32(hh, &v); r = Tcl_NewIntObj(v); }
    else if (!strcmp(op, "read_u32")) { uint32_t v = 0; lfx_read_u32(P(2), &v); r = Tcl_NewWideIntObj(v); }
    else if (!strcmp(op, "read_i64")) { int64_t v = 0; lfx_read_i64(P(2), &v); r = Tcl_NewWideIntObj(v); }
    else if (!strcmp(op, "read_u64")) { uint64_t v = 0; lfx_read_u64(P(2), &v); r = Tcl_NewWideIntObj((Tcl_WideInt)v); }
    else if (!strcmp(op, "read_f32")) { float v = 0; lfx_read_f32(P(2), &v); r = Tcl_NewDoubleObj(v); }
    else if (!strcmp(op, "read_f64")) { double v = 0; lfx_read_f64(P(2), &v); r = Tcl_NewDoubleObj(v); }
    else if (!strcmp(op, "read_string")) {
        char *p = lfx_read_string_alloc(P(2));
        r = p ? Tcl_NewStringObj(p, -1) : Tcl_NewStringObj("", 0);
        if (p) lfx_free(p);
    }
    else if (!strcmp(op, "read_bytes_z")) {
        void *h = P(2);
        int64_t rem = lfx_data_size(h) - lfx_data_pos(h);
        if (rem <= 0) r = new_bytes("", 0);
        else {
            unsigned char *buf = (unsigned char *)malloc((size_t)rem);
            int64_t n = lfx_read_bytes_z(h, buf, (int32_t)rem);
            r = n > 0 ? new_bytes(buf, (int)n) : new_bytes("", 0);
            free(buf);
        }
    }
    else if (!strcmp(op, "read_uid")) { unsigned char u[32]; lfx_read_uid(P(2), u); r = new_bytes(u, 32); }
    else if (!strcmp(op, "data_read")) { int64_t n = W(3); unsigned char *b = (unsigned char *)malloc((size_t)(n > 0 ? n : 1)); int64_t got = lfx_data_read(P(2), b, n); r = got > 0 ? new_bytes(b, (int)got) : new_bytes("", 0); free(b); }
    else if (!strcmp(op, "app_create")) { r = new_ptr(lfx_app_create(S(2), S(3))); }
    else if (!strcmp(op, "app_free")) { lfx_app_free(P(2)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "app_name")) { char b[512]; lfx_app_name(P(2), b, 512); r = Tcl_NewStringObj(b, -1); }
    else if (!strcmp(op, "generate_app_name")) { char b[512]; lfx_generate_app_name(b, 512); r = Tcl_NewStringObj(b, -1); }
    else if (!strcmp(op, "bind_app")) { r = Tcl_NewIntObj(lfx_bind_app(P(2))); }
    else if (!strcmp(op, "register_call")) { r = Tcl_NewIntObj(lfx_register_call(P(2), (int32_t)W(3), S(4), S(5))); }
    else if (!strcmp(op, "register_notify")) { r = Tcl_NewIntObj(lfx_register_notify(P(2), (int32_t)W(3), S(4), S(5))); }
    else if (!strcmp(op, "unregister")) { r = Tcl_NewIntObj(lfx_unregister(P(2), S(3))); }
    else if (!strcmp(op, "register_p2p_call")) { r = Tcl_NewIntObj(lfx_register_p2p_call((int32_t)W(2), S(3), S(4))); }
    else if (!strcmp(op, "register_p2p_notify")) { r = Tcl_NewIntObj(lfx_register_p2p_notify((int32_t)W(2), S(3), S(4))); }
    else if (!strcmp(op, "unregister_p2p")) { r = Tcl_NewIntObj(lfx_unregister_p2p(S(2))); }
    else if (!strcmp(op, "reset_prepare")) { lfx_reset_prepare(); r = Tcl_NewObj(); }
    else if (!strcmp(op, "prepare_service")) { r = Tcl_NewIntObj(lfx_prepare_service(S(2), S(3))); }
    else if (!strcmp(op, "prepare_client")) { r = Tcl_NewIntObj(lfx_prepare_client(S(2), P(3))); }
    else if (!strcmp(op, "prepare_done")) { r = Tcl_NewIntObj(lfx_prepare_done()); }
    else if (!strcmp(op, "exit_main_thread")) { lfx_exit_main_thread(); r = Tcl_NewObj(); }
    else if (!strcmp(op, "check_main_thread")) { r = Tcl_NewIntObj(lfx_check_main_thread()); }
    else if (!strcmp(op, "shutdown")) { lfx_shutdown(); r = Tcl_NewObj(); }
    else if (!strcmp(op, "call")) { r = new_ptr(lfx_call(S(2), P(3), (uint64_t)W(4))); }
    else if (!strcmp(op, "async_call")) { r = Tcl_NewIntObj(lfx_async_call(S(2), P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "async_sequenced_call")) { r = Tcl_NewIntObj(lfx_async_sequenced_call(S(2), P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "notify")) { lfx_notify(S(2), P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "sequenced_notify")) { lfx_sequenced_notify(S(2), P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "uid_call")) { unsigned char *b = BA(2, len); r = new_ptr(lfx_uid_call(b, P(3), (uint64_t)W(4))); }
    else if (!strcmp(op, "uid_async_call")) { unsigned char *b = BA(2, len); r = Tcl_NewIntObj(lfx_uid_async_call(b, P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "uid_async_sequenced_call")) { unsigned char *b = BA(2, len); r = Tcl_NewIntObj(lfx_uid_async_sequenced_call(b, P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "uid_notify")) { unsigned char *b = BA(2, len); lfx_uid_notify(b, P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "uid_sequenced_notify")) { unsigned char *b = BA(2, len); lfx_uid_sequenced_notify(b, P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "p2pname_call")) { r = new_ptr(lfx_p2pname_call(S(2), P(3), (uint64_t)W(4))); }
    else if (!strcmp(op, "p2pname_async_call")) { r = Tcl_NewIntObj(lfx_p2pname_async_call(S(2), P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "p2pname_async_sequenced_call")) { r = Tcl_NewIntObj(lfx_p2pname_async_sequenced_call(S(2), P(3), (int32_t)W(4))); }
    else if (!strcmp(op, "p2pname_notify")) { lfx_p2pname_notify(S(2), P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "p2pname_sequenced_notify")) { lfx_p2pname_sequenced_notify(S(2), P(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "check_app")) { r = Tcl_NewIntObj(lfx_check_app(S(2))); }
    else if (!strcmp(op, "check_api")) { r = Tcl_NewIntObj(lfx_check_api(S(2), S(3))); }
    else if (!strcmp(op, "check_uid")) { unsigned char *b = BA(2, len); r = Tcl_NewIntObj(lfx_check_uid(b)); }
    else if (!strcmp(op, "check_uid_api")) { unsigned char *b = BA(2, len); r = Tcl_NewIntObj(lfx_check_uid_api(b, S(3))); }
    else if (!strcmp(op, "check_p2pname")) { r = Tcl_NewIntObj(lfx_check_p2pname(S(2))); }
    else if (!strcmp(op, "check_p2pname_api")) { r = Tcl_NewIntObj(lfx_check_p2pname_api(S(2), S(3))); }
    else if (!strcmp(op, "set_option")) { lfx_set_option(S(2), S(3)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "get_option")) { char b[1024]; lfx_get_option(S(2), b, 1024); r = Tcl_NewStringObj(b, -1); }
    else if (!strcmp(op, "status_count")) { r = Tcl_NewIntObj(lfx_status_count()); }
    else if (!strcmp(op, "get_status")) { char b[1024]; lfx_get_status(b, 1024); r = Tcl_NewStringObj(b, -1); }
    else if (!strcmp(op, "post_status")) { lfx_post_status(S(2)); r = Tcl_NewObj(); }
    else if (!strcmp(op, "set_network_event")) { lfx_set_network_event((int)W(2)); r = Tcl_NewObj(); }
    else { Tcl_SetObjResult(interp, Tcl_ObjPrintf("unknown lfx op: %s", op)); return TCL_ERROR; }
    Tcl_SetObjResult(interp, r);
    return TCL_OK;
}

__declspec(dllexport) int Lingofuse_tcl_Init(Tcl_Interp *interp) {
    if (Tcl_InitStubs(interp, "9.0", 0) == NULL) return TCL_ERROR;
    Tcl_CreateObjCommand(interp, "lfx", cmd_lfx, NULL, NULL);
    return TCL_OK;
}
__declspec(dllexport) int Lingofuse_Init(Tcl_Interp *interp) { int rc = Lingofuse_tcl_Init(interp); if (rc == TCL_OK) Tcl_PkgProvide(interp, "lingofuse", "1.0.0"); return rc; }