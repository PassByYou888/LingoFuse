# =============================================================================
# test_unit.tcl -- in-process unit tests for the Tcl LingoFuse binding.
# Mirrors v/tests/test_unit.v (59 checks).  No network is started.
# =============================================================================
set here [file dirname [file normalize [info script]]]
tcl::tm::path add [file join $here .. lingofuse]
source [file join $here .. lingofuse lingofuse.tcl]

namespace eval ::t {
    variable passed 0
    variable failed 0
    variable notify_value 0
}
proc ::t::check {cond name} {
    variable passed
    variable failed
    if {[uplevel 1 [list expr $cond]]} {
        puts [format "%s %s" "\[PASS\]" $name]
        incr passed
    } else {
        puts [format "%s %s" "\[FAIL\]" $name]
        incr failed
    }
}
proc ::t::addHandler {inp out} {
    set a [$inp read_i32]
    set b [$inp read_i32]
    $out write_i32 [expr {$a + $b}]
}
proc ::t::pingHandler {inp} {
    set ::t::notify_value [$inp read_i32]
}
proc ::t::p2pHandler {inp out} {
    $out write_i32 7
}

puts "=== LingoFuse Tcl binding -- unit tests ==="

::t::check [lingofuse::load_runtime] "runtime loads ([lingofuse::last_error])"
::t::check {[string length [lingofuse::bridge_version]] > 0} "bridge version reported"
::t::check [lingofuse::is_loaded] "is_loaded is true"

# --- typed data handle round trip -------------------------------------------
set h [lingofuse::new_data_handle types]
::t::check [$h write_i8 -8] "write i8"
::t::check [$h write_u8 0xFE] "write u8"
::t::check [$h write_i16 -12345] "write i16"
::t::check [$h write_u16 0xABCD] "write u16"
::t::check [$h write_i32 -123456789] "write i32"
::t::check [$h write_u32 0xDEADBEEF] "write u32"
::t::check [$h write_i64 -123456789012345] "write i64"
::t::check [$h write_u64 0x0123456789ABCDEF] "write u64"
::t::check [$h write_f32 2.75] "write f32"
::t::check [$h write_f64 3.141592653589793] "write f64"
set text "hello-中文-lf"
::t::check [$h write_string $text] "write string"
set uid [lingofuse::new_uid 1]
::t::check [$h write_uid $uid] "write uid"

set expected [expr {1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + [string length [encoding convertto utf-8 $text]] + 1 + 32}]
::t::check {[$h size] == $expected} "payload size is exactly $expected bytes (got [$h size])"
::t::check {[$h pos] == $expected} "position advanced to the end"

$h set_pos 0
::t::check {[$h read_i8] == -8} "read i8"
::t::check {[$h read_u8] == 0xFE} "read u8"
::t::check {[$h read_i16] == -12345} "read i16"
::t::check {[$h read_u16] == 0xABCD} "read u16"
::t::check {[$h read_i32] == -123456789} "read i32"
::t::check {[$h read_u32] == 0xDEADBEEF} "read u32"
::t::check {[$h read_i64] == -123456789012345} "read i64"
::t::check {[$h read_u64] == 0x0123456789ABCDEF} "read u64"
::t::check {[$h read_f32] == 2.75} "read f32"
::t::check {[$h read_f64] == 3.141592653589793} "read f64"
::t::check {[$h read_string] eq $text} "read string (UTF-8 preserved)"
set back [$h read_uid]
set uid_ok [expr {[string length $back] == 32}]
for {set i 0} {$i < 32} {incr i} {
    if {[binary scan [string index $back $i] c b] != 1} { set uid_ok 0; break }
    if {($b & 0xFF) != $i + 1} { set uid_ok 0; break }
}
::t::check $uid_ok "read uid"
::t::check {[$h pos] == $expected} "cursor at the end after reads"
$h close

# --- wire format corner cases -----------------------------------------------
set h [lingofuse::new_data_handle empty]
::t::check [$h write_string ""] "write empty string"
::t::check {[$h size] == 1} "empty string is a single NUL byte"
$h set_pos 0
::t::check {[$h read_string] eq ""} "read empty string"
$h close

set h [lingofuse::new_data_handle nul]
set raw [binary format H* "4A534F4E"]
::t::check [$h write_bytes_z $raw] "write raw bytes without NUL"
$h set_size 4
$h set_pos 0
set s [$h read_string]
::t::check {$s eq "JSON"} "fault tolerant read without NUL returns remaining bytes ($s)"
::t::check {[$h pos] == 5} "cursor moved to size + 1 (got [$h pos])"
$h close

set h [lingofuse::new_data_handle seq]
$h write_string first
$h write_string second
$h set_pos 0
::t::check {[$h read_string] eq "first"} "first of two strings"
::t::check {[$h read_string] eq "second"} "second of two strings"
$h close

set h [lingofuse::new_data_handle_permanent perm]
$h write_i32 42
$h set_pos 0
::t::check {[$h read_i32] == 42} "permanent handle round trip"
$h close

# --- side data on a self-created handle is the documented zero value --------
set h [lingofuse::new_data_handle side]
set suid [$h p2p_uid]
set all_zero [expr {[string length $suid] == 32}]
foreach ch [split $suid ""] {
    if {$ch ne "\x00"} { set all_zero 0 }
}
::t::check $all_zero "p2p_uid on a non-input handle is zero-filled"
::t::check {[$h p2p_name] eq ""} "p2p_name on a non-input handle is empty"
$h close

# --- app handle, registration, local dispatch -------------------------------
set fw [lingofuse::new_framework]
set app [$fw new_app tcl_unit_app "Tcl unit test app"]
::t::check {[$app raw] != 0} "app handle created"
::t::check {[$app name_from_lib] eq "tcl_unit_app"} "app name read back"

::t::check [$fw register_call $app add "a+b" ::t::addHandler] "register call add"
::t::check {![$fw register_call $app add duplicate ::t::addHandler]} "duplicate registration rejected"
::t::check [$fw register_notify $app ping "one-way" ::t::pingHandler] "register notify ping"

set p [lingofuse::new_data_handle add]
$p write_i32 5
$p write_i32 7
$p set_pos 0
set r [$fw local_call $app $p]
::t::check {[$r size] == 4 && [$r read_i32] == 12} "local_call add(5, 7) == 12"
$r close
$p close

set n [lingofuse::new_data_handle ping]
$n write_i32 99
$n set_pos 0
$fw local_notify $app $n
::t::check {$::t::notify_value == 99} "local_notify delivered value 99"
$n close

set p2 [lingofuse::new_data_handle ADD]
$p2 write_i32 1
$p2 write_i32 2
$p2 set_pos 0
set r2 [$fw local_call $app $p2]
::t::check {[$r2 read_i32] == 3} "local_call is case-insensitive on API name"
$r2 close
$p2 close

::t::check [$fw unregister $app ping] "unregister ping succeeds"
::t::check [$fw register_p2p_call tcl_p2p_probe "p2p probe" ::t::p2pHandler] "register_p2p_call accepted"
::t::check [$fw unregister_p2p tcl_p2p_probe] "unregister_p2p succeeds"

# --- options -----------------------------------------------------------------
lingofuse::set_quiet 1
::t::check [lingofuse::get_bool_option Quiet] "Quiet option round trip (true)"
lingofuse::set_overlap_connection 1
::t::check [lingofuse::get_bool_option Overlap_Connection] "Overlap_Connection option round trip"
lingofuse::set_wait_connection_timeout 12345
::t::check {[lingofuse::get_option Wait_Connection_Timeout] eq "12345"} "Wait_Connection_Timeout option round trip"
lingofuse::set_p2p_name tcl-unit-p2p
::t::check {[lingofuse::get_option LF_P2P_name] eq "tcl-unit-p2p"} "LF_P2P_name option round trip"

# --- queries on an unprepared process ---------------------------------------
::t::check {![lingofuse::check_app definitely_not_there]} "check_app false for unknown app"
::t::check {![lingofuse::wait_for_api definitely_not_there add 300]} "wait_for_api times out on unknown app"
::t::check {![lingofuse::check_uid [lingofuse::new_uid 0]]} "check_uid false for null uid"

$app close
lingofuse::shutdown

puts "\[RESULT\] passed=$::t::passed failed=$::t::failed"
if {$::t::failed > 0} { exit 1 }
exit 0