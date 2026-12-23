%% -*- coding: utf-8 -*-
%% lf_nif.erl -- loader and Erlang-side helpers for the lf_nif NIF module.
%%
%% The C side (lf_nif.c) implements every lfx_* function; this module loads
%% lf_nif.dll on load and provides a few small helpers that Gleam code uses
%% for argument access, printing, number conversion and mutable test cells.
-module(lf_nif).

-export([
    %% NIF functions (stubs below are replaced by load_nif)
    lfx_load/1,
    lfx_loaded/0,
    lfx_last_error/0,
    lfx_version/0,
    lfx_unload/0,
    lfx_now_ms/0,
    lfx_sleep_ms/1,
    lfx_poll/1,
    lfx_event_reply/1,
    lfx_event_release/1,
    lfx_events_clear/0,
    lfx_data_create/1,
    lfx_data_create_permanent/1,
    lfx_data_free/1,
    lfx_data_write/2,
    lfx_data_read/2,
    lfx_data_pos/1,
    lfx_data_setpos/2,
    lfx_data_size/1,
    lfx_data_setsize/2,
    lfx_data_p2p_uid/1,
    lfx_data_p2p_name/1,
    lfx_write_i8/2,
    lfx_write_u8/2,
    lfx_write_i16/2,
    lfx_write_u16/2,
    lfx_write_i32/2,
    lfx_write_u32/2,
    lfx_write_i64/2,
    lfx_write_u64/2,
    lfx_write_f32/2,
    lfx_write_f64/2,
    lfx_write_string/2,
    lfx_write_bytes_z/2,
    lfx_write_uid/2,
    lfx_read_i8/1,
    lfx_read_u8/1,
    lfx_read_i16/1,
    lfx_read_u16/1,
    lfx_read_i32/1,
    lfx_read_u32/1,
    lfx_read_i64/1,
    lfx_read_u64/1,
    lfx_read_f32/1,
    lfx_read_f64/1,
    lfx_read_string/1,
    lfx_read_bytes_z/2,
    lfx_read_uid/1,
    lfx_app_create/2,
    lfx_app_free/1,
    lfx_app_name/1,
    lfx_generate_app_name/0,
    lfx_bind_app/1,
    lfx_register_call/4,
    lfx_register_notify/4,
    lfx_unregister/2,
    lfx_register_p2p_call/3,
    lfx_register_p2p_notify/3,
    lfx_unregister_p2p/1,
    lfx_reset_prepare/0,
    lfx_prepare_service/2,
    lfx_prepare_client/2,
    lfx_prepare_done/0,
    lfx_exit_main_thread/0,
    lfx_check_main_thread/0,
    lfx_shutdown/0,
    lfx_call/3,
    lfx_async_call/3,
    lfx_async_sequenced_call/3,
    lfx_notify/2,
    lfx_sequenced_notify/2,
    lfx_uid_call/3,
    lfx_uid_async_call/3,
    lfx_uid_async_sequenced_call/3,
    lfx_uid_notify/2,
    lfx_uid_sequenced_notify/2,
    lfx_p2pname_call/3,
    lfx_p2pname_async_call/3,
    lfx_p2pname_async_sequenced_call/3,
    lfx_p2pname_notify/2,
    lfx_p2pname_sequenced_notify/2,
    lfx_check_app/1,
    lfx_check_api/2,
    lfx_check_uid/1,
    lfx_check_uid_api/2,
    lfx_check_p2pname/1,
    lfx_check_p2pname_api/2,
    lfx_set_option/2,
    lfx_get_option/1,
    lfx_status_count/0,
    lfx_get_status/0,
    lfx_post_status/1,
    lfx_set_network_event/1
]).

-export([argv/0, println/1, int_to_str/1, parse_int/2, parse_float/2,
         int_to_float/1, str_len/1, fmt_float/1,
         to_lower/1, arg_value/2, env/2, seq_bytes/2, zero_bytes/1,
         cell_new/1, cell_get/1, cell_set/2]).

-on_load(init/0).

init() ->
    Dir = nif_dir(),
    Path = filename:join(Dir, "lf_nif"),
    erlang:load_nif(Path, 0).

nif_dir() ->
    case os:getenv("LF_NIF_DIR") of
        false -> guess_dir();
        "" -> guess_dir();
        Dir -> Dir
    end.

guess_dir() ->
    case code:which(?MODULE) of
        non_existing -> ".";
        Beam -> filename:join([filename:dirname(Beam), "..", "priv"])
    end.

lfx_load(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_loaded() -> erlang:nif_error(nif_not_loaded).
lfx_last_error() -> erlang:nif_error(nif_not_loaded).
lfx_version() -> erlang:nif_error(nif_not_loaded).
lfx_unload() -> erlang:nif_error(nif_not_loaded).
lfx_now_ms() -> erlang:nif_error(nif_not_loaded).
lfx_sleep_ms(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_poll(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_event_reply(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_event_release(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_events_clear() -> erlang:nif_error(nif_not_loaded).
lfx_data_create(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_create_permanent(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_free(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_write(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_data_read(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_data_pos(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_setpos(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_data_size(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_setsize(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_data_p2p_uid(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_data_p2p_name(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_write_i8(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_u8(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_i16(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_u16(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_i32(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_u32(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_i64(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_u64(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_f32(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_f64(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_string(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_bytes_z(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_write_uid(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_read_i8(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_u8(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_i16(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_u16(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_i32(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_u32(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_i64(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_u64(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_f32(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_f64(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_string(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_read_bytes_z(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_read_uid(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_app_create(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_app_free(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_app_name(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_generate_app_name() -> erlang:nif_error(nif_not_loaded).
lfx_bind_app(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_register_call(_A1, _A2, _A3, _A4) -> erlang:nif_error(nif_not_loaded).
lfx_register_notify(_A1, _A2, _A3, _A4) -> erlang:nif_error(nif_not_loaded).
lfx_unregister(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_register_p2p_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_register_p2p_notify(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_unregister_p2p(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_reset_prepare() -> erlang:nif_error(nif_not_loaded).
lfx_prepare_service(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_prepare_client(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_prepare_done() -> erlang:nif_error(nif_not_loaded).
lfx_exit_main_thread() -> erlang:nif_error(nif_not_loaded).
lfx_check_main_thread() -> erlang:nif_error(nif_not_loaded).
lfx_shutdown() -> erlang:nif_error(nif_not_loaded).
lfx_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_async_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_async_sequenced_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_sequenced_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_uid_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_uid_async_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_uid_async_sequenced_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_uid_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_uid_sequenced_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_p2pname_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_p2pname_async_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_p2pname_async_sequenced_call(_A1, _A2, _A3) -> erlang:nif_error(nif_not_loaded).
lfx_p2pname_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_p2pname_sequenced_notify(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_check_app(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_check_api(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_check_uid(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_check_uid_api(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_check_p2pname(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_check_p2pname_api(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_set_option(_A1, _A2) -> erlang:nif_error(nif_not_loaded).
lfx_get_option(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_status_count() -> erlang:nif_error(nif_not_loaded).
lfx_get_status() -> erlang:nif_error(nif_not_loaded).
lfx_post_status(_A1) -> erlang:nif_error(nif_not_loaded).
lfx_set_network_event(_A1) -> erlang:nif_error(nif_not_loaded).

%% ---------------------------------------------------------------------------
%% Helpers used by Gleam code
%% ---------------------------------------------------------------------------

%% Returns the command line arguments after `-extra` as UTF-8 binaries.
argv() ->
    [unicode:characters_to_binary(A) || A <- init:get_plain_arguments()].

%% Prints one UTF-8 line to standard output.
println(Bin) ->
    _ = io:setopts(standard_io, [{encoding, unicode}]),
    io:format("~ts~n", [to_bin(Bin)]).

to_bin(B) when is_binary(B) -> B;
to_bin(L) when is_list(L) -> unicode:characters_to_binary(L).

int_to_str(I) -> integer_to_binary(I).

%% Tolerant integer parser: returns Default when Bin is not an integer.
parse_int(Bin, Default) ->
    try binary_to_integer(Bin) catch _:_ -> Default end.

%% Tolerant float parser: returns Default when Bin is not a number.
parse_float(Bin, Default) ->
    try binary_to_float(Bin)
    catch
        _:_ ->
            try float(binary_to_integer(Bin)) catch _:_ -> Default end
    end.

int_to_float(I) -> float(I).

str_len(Bin) -> byte_size(Bin).

%% Compact decimal rendering of a float (used in verbose logs).
fmt_float(F) when is_float(F) -> float_to_binary(F, [{decimals, 4}, compact]);
fmt_float(I) when is_integer(I) -> integer_to_binary(I).

%% Single-process mutable cells backed by the process dictionary.  Used by
%% tests and handlers that need to record a value observed inside a callback.
cell_new(Val) ->
    Ref = make_ref(),
    put({?MODULE, Ref}, Val),
    Ref.

cell_get(Ref) ->
    get({?MODULE, Ref}).

cell_set(Ref, Val) ->
    put({?MODULE, Ref}, Val),
    ok.

%% ASCII/Unicode lowercase for API name lookups.
to_lower(Bin) ->
    string:lowercase(to_bin(Bin)).

%% Looks up `--Key:Value` in the process arguments and returns Value, or
%% Default when the key is absent.  Used by the cross-language demo programs.
arg_value(Key, Default) ->
    Prefix = "--" ++ binary_to_list(to_bin(Key)) ++ ":",
    Args = [binary_to_list(A) || A <- argv()],
    case lists:filter(fun(A) -> lists:prefix(Prefix, A) end, Args) of
        [] -> to_bin(Default);
        [A | _] -> list_to_binary(lists:nthtail(length(Prefix), A))
    end.

%% Reads an environment variable as a binary, or returns Default.
env(Name, Default) ->
    case os:getenv(binary_to_list(to_bin(Name))) of
        false -> to_bin(Default);
        "" -> to_bin(Default);
        Val -> unicode:characters_to_binary(Val)
    end.

%% Deterministic byte patterns for UID unit tests: Start, Start+1, ...
seq_bytes(Start, Len) ->
    list_to_binary(lists:seq(Start, Start + Len - 1)).

zero_bytes(Len) ->
    binary:copy(<<0>>, Len).
