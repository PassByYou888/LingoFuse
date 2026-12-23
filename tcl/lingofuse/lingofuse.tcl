# =============================================================================
# lingofuse.tcl -- Tcl 9 binding for LingoFuse (pure Tcl layer over the
# lingofuse_tcl.c extension, which exports the single `lfx` command).
#
# Public surface (namespace ::lingofuse):
#   load_runtime ?path?  bridge_version  is_loaded  last_error  shutdown
#   set_quiet  set_overlap_connection  set_wait_connection_timeout
#   set_p2p_name  get_option  get_bool_option  check_app  check_uid
#   wait_for_api  sleep_ms  now_ms  new_data_handle  new_data_handle_permanent
#   new_framework  new_app  call  async_call  notify  uid_call ...
#   DataHandle  AppHandle  Framework  (TclOO classes)
#
# The extension DLL is located through env(LF_BRIDGE) or beside this file
# (lf_bridge_tcl.dll).  The LingoFuse runtime DLL is located through
# env(LF_RUNTIME) or the default relative Binary directory.
# =============================================================================
namespace eval ::lingofuse {
    variable bridgePath ""
    variable handlerSeq 100
    variable callHandlers
    variable notifyHandlers
    variable p2pHandlers
    array set callHandlers {}
    array set notifyHandlers {}
    array set p2pHandlers {}
    array set asyncHandlers {}
}

proc ::lingofuse::_load_bridge {} {
    variable bridgePath
    if {$bridgePath ne ""} { return }
    set cands {}
    if {[info exists ::env(LF_BRIDGE)]} { lappend cands $::env(LF_BRIDGE) }
    lappend cands [file join [file dirname [info script]] lf_bridge_tcl.dll]
    lappend cands [file join [pwd] lf_bridge_tcl.dll]
    foreach c $cands {
        if {[file exists $c]} {
            load $c Lingofuse
            set bridgePath $c
            return
        }
    }
    error "lingofuse: lf_bridge_tcl.dll not found (set LF_BRIDGE)"
}

proc ::lingofuse::load_runtime {{path ""}} {
    _load_bridge
    if {$path eq "" && [info exists ::env(LF_RUNTIME)]} { set path $::env(LF_RUNTIME) }
    if {$path eq ""} { set path [file join [file dirname [info script]] .. .. Binary] }
    return [lfx load $path]
}
proc ::lingofuse::bridge_version {} { _load_bridge; return [lfx version] }
proc ::lingofuse::is_loaded {} { return [lfx loaded] }
proc ::lingofuse::last_error {} { return [lfx last_error] }
proc ::lingofuse::shutdown {} { lfx events_clear; lfx shutdown }
proc ::lingofuse::now_ms {} { return [lfx now_ms] }
proc ::lingofuse::sleep_ms {ms} { lfx sleep_ms $ms }
proc ::lingofuse::set_quiet {flag} { lfx set_option Quiet [expr {$flag ? "true" : "false"}] }
proc ::lingofuse::set_overlap_connection {flag} { lfx set_option Overlap_Connection [expr {$flag ? "true" : "false"}] }
proc ::lingofuse::set_wait_connection_timeout {ms} { lfx set_option Wait_Connection_Timeout $ms }
proc ::lingofuse::set_p2p_name {name} { lfx set_option LF_P2P_name $name }
proc ::lingofuse::get_option {name} { return [lfx get_option $name] }
proc ::lingofuse::get_bool_option {name} {
    set v [string tolower [string trim [lfx get_option $name]]]
    return [expr {$v eq "true" || $v eq "1"}]
}
proc ::lingofuse::set_option {name value} { lfx set_option $name $value }
proc ::lingofuse::check_app {name} { return [lfx check_app $name] }
proc ::lingofuse::check_api {app api} { return [lfx check_api $app $api] }
proc ::lingofuse::check_uid {uid} { return [lfx check_uid $uid] }
proc ::lingofuse::check_p2pname {name} { return [lfx check_p2pname $name] }
proc ::lingofuse::wait_for_api {app api {timeout_ms 1000} {step_ms 50}} {
    set waited 0
    while {1} {
        if {[lfx check_api $app $api]} { return 1 }
        if {$waited >= $timeout_ms} { return 0 }
        lfx sleep_ms $step_ms
        incr waited $step_ms
    }
}
proc ::lingofuse::generate_app_name {} { return [lfx generate_app_name] }

# --- UID helpers --------------------------------------------------------------
proc ::lingofuse::uid_from_hex {hex} { return [binary decode hex $hex] }
proc ::lingofuse::uid_to_hex {uid} { return [binary encode hex $uid] }
proc ::lingofuse::new_uid {{fill 0}} {
    if {$fill == 0} { return [string repeat "\x00" 32] }
    set out ""
    for {set i 1} {$i <= 32} {incr i} { append out [binary format c $i] }
    return $out
}

# =============================================================================
# DataHandle -- typed wire-format reader / writer
# =============================================================================
oo::class create ::lingofuse::DataHandle {
    variable h owned methodName
    constructor {method {rawHandle ""} {owns 1}} {
        set methodName $method
        if {$rawHandle ne ""} { set h $rawHandle } else { set h [lfx data_create $method] }
        set owned $owns
    }
    method raw {} { return $h }
    method method {} { return $methodName }
    method close {} { if {$owned && $h ne ""} { lfx data_free $h; set h "" } }
    method size {} { return [lfx data_size $h] }
    method pos {} { return [lfx data_pos $h] }
    method set_pos {p} { lfx data_setpos $h $p }
    method set_size {n} { lfx data_setsize $h $n }

    method write_i8 {v} { return [lfx write_i8 $h $v] }
    method write_u8 {v} { return [lfx write_u8 $h $v] }
    method write_i16 {v} { return [lfx write_i16 $h $v] }
    method write_u16 {v} { return [lfx write_u16 $h $v] }
    method write_i32 {v} { return [lfx write_i32 $h $v] }
    method write_u32 {v} { return [lfx write_u32 $h $v] }
    method write_i64 {v} { return [lfx write_i64 $h $v] }
    method write_u64 {v} { return [lfx write_u64 $h $v] }
    method write_f32 {v} { return [lfx write_f32 $h $v] }
    method write_f64 {v} { return [lfx write_f64 $h $v] }
    method write_string {s} { return [lfx write_string $h $s] }
    method write_bytes_z {b} { return [lfx write_bytes_z $h $b] }
    method write_uid {u} { return [lfx write_uid $h $u] }
    method write_buffer {b} { return [lfx data_write $h $b] }

    method read_i8 {} { return [lfx read_i8 $h] }
    method read_u8 {} { return [lfx read_u8 $h] }
    method read_i16 {} { return [lfx read_i16 $h] }
    method read_u16 {} { return [lfx read_u16 $h] }
    method read_i32 {} { return [lfx read_i32 $h] }
    method read_u32 {} { return [lfx read_u32 $h] }
    method read_i64 {} { return [lfx read_i64 $h] }
    method read_u64 {} { return [lfx read_u64 $h] }
    method read_f32 {} { return [lfx read_f32 $h] }
    method read_f64 {} { return [lfx read_f64 $h] }
    method read_string {} { return [lfx read_string $h] }
    method read_bytes_z {} { return [lfx read_bytes_z $h] }
    method read_uid {} { return [lfx read_uid $h] }
    method read_buffer {n} { return [lfx data_read $h $n] }

    method p2p_uid {} { return [lfx data_p2p_uid $h] }
    method p2p_name {} { return [lfx data_p2p_name $h] }
}
proc ::lingofuse::new_data_handle {method} {
    return [::lingofuse::DataHandle new $method]
}
proc ::lingofuse::new_data_handle_permanent {method} {
    set h [lfx data_create_permanent $method]
    return [::lingofuse::DataHandle new $method $h 1]
}

# =============================================================================
# AppHandle / Framework
# =============================================================================
oo::class create ::lingofuse::AppHandle {
    variable a
    constructor {name desc} { set a [lfx app_create $name $desc] }
    method raw {} { return $a }
    method name_from_lib {} { return [lfx app_name $a] }
    method close {} { if {$a ne ""} { lfx app_free $a; set a "" } }
}

oo::class create ::lingofuse::Framework {
    method new_app {name desc} {
        return [::lingofuse::AppHandle new $name $desc]
    }
    method _next_id {} {
        variable ::lingofuse::handlerSeq
        incr ::lingofuse::handlerSeq
        return $::lingofuse::handlerSeq
    }
    method register_call {app method desc script} {
        set id [my _next_id]
        set raw [$app raw]
        set rc [lfx register_call $raw $id $method $desc]
        if {$rc} {
            set ::lingofuse::callHandlers($id) [list $script 0]
            set ::lingofuse::callHandlers([string tolower $method]) $id
        }
        return $rc
    }
    method register_notify {app method desc script} {
        set id [my _next_id]
        set raw [$app raw]
        set rc [lfx register_notify $raw $id $method $desc]
        if {$rc} {
            set ::lingofuse::notifyHandlers($id) $script
            set ::lingofuse::notifyHandlers([string tolower $method]) [list id $id]
        }
        return $rc
    }
    method unregister {app method} {
        set rc [lfx unregister [$app raw] $method]
        set k [string tolower $method]
        if {[info exists ::lingofuse::callHandlers($k)]} {
            unset -nocomplain ::lingofuse::callHandlers($::lingofuse::callHandlers($k))
            unset -nocomplain ::lingofuse::callHandlers($k)
        }
        if {[info exists ::lingofuse::notifyHandlers($k)]} {
            set id [lindex $::lingofuse::notifyHandlers($k) 1]
            unset -nocomplain ::lingofuse::notifyHandlers($id)
            unset -nocomplain ::lingofuse::notifyHandlers($k)
        }
        return $rc
    }
    method register_p2p_call {method desc script} {
        set id [my _next_id]
        set rc [lfx register_p2p_call $id $method $desc]
        if {$rc} {
            set ::lingofuse::p2pHandlers($id) $script
            set ::lingofuse::p2pHandlers([string tolower $method]) $id
        }
        return $rc
    }
    method register_p2p_notify {method desc script} {
        set id [my _next_id]
        set rc [lfx register_p2p_notify $id $method $desc]
        if {$rc} {
            set ::lingofuse::p2pHandlers($id) $script
            set ::lingofuse::p2pHandlers([string tolower $method]) $id
        }
        return $rc
    }
    method unregister_p2p {method} {
        set rc [lfx unregister_p2p $method]
        set k [string tolower $method]
        if {[info exists ::lingofuse::p2pHandlers($k)]} {
            unset -nocomplain ::lingofuse::p2pHandlers($::lingofuse::p2pHandlers($k))
            unset -nocomplain ::lingofuse::p2pHandlers($k)
        }
        return $rc
    }
    method local_call {app param} {
        set method [$param method]
        set key [string tolower $method]
        if {![info exists ::lingofuse::callHandlers($key)]} { error "local_call: no handler for $method" }
        set id $::lingofuse::callHandlers($key)
        set script [lindex $::lingofuse::callHandlers($id) 0]
        set out [::lingofuse::new_data_handle $method]
        {*}$script $param $out
        $out set_pos 0
        return $out
    }
    method local_notify {app param} {
        set method [$param method]
        set key [string tolower $method]
        if {![info exists ::lingofuse::notifyHandlers($key)]} { error "local_notify: no handler for $method" }
        set id [lindex $::lingofuse::notifyHandlers($key) 1]
        {*}$::lingofuse::notifyHandlers($id) $param
    }
    method pump_once {{timeout_ms 0}} {
        set ev [lfx poll_event $timeout_ms]
        if {[llength $ev] == 0} { return 0 }
        lassign $ev kind handler event_id status inPtr outPtr payload addr
        if {$kind == 3} {
            set in [::lingofuse::DataHandle new "" $inPtr 0]
            if {[info exists ::lingofuse::asyncHandlers($handler)]} {
                set script $::lingofuse::asyncHandlers($handler)
                unset -nocomplain ::lingofuse::asyncHandlers($handler)
                {*}$script $status $in
            }
            lfx event_release $event_id
        } elseif {$kind == 1} {
            set in [::lingofuse::DataHandle new "" $inPtr 0]
            set out [::lingofuse::DataHandle new "" $outPtr 0]
            if {[info exists ::lingofuse::callHandlers($handler)]} {
                set script [lindex $::lingofuse::callHandlers($handler) 0]
                {*}$script $in $out
            } elseif {[info exists ::lingofuse::p2pHandlers($handler)]} {
                {*}$::lingofuse::p2pHandlers($handler) $in $out
            }
            lfx event_reply $event_id
        } elseif {$kind == 2 || $kind == 3} {
            set in [::lingofuse::DataHandle new "" $inPtr 0]
            if {[info exists ::lingofuse::notifyHandlers($handler)]} {
                {*}$::lingofuse::notifyHandlers($handler) $in
            } elseif {[info exists ::lingofuse::p2pHandlers($handler)]} {
                {*}$::lingofuse::p2pHandlers($handler) $in
            }
            lfx event_release $event_id
        } else {
            if {[info exists ::lingofuse::eventHandler]} {
                {*}$::lingofuse::eventHandler $kind $addr
            }
            lfx event_release $event_id
        }
        return 1
    }
    method send_app_async {appName param tag script} {
        set ::lingofuse::asyncHandlers($tag) $script
        return [lfx async_call $appName [$param raw] $tag]
    }
    method send_uid_async {uid param tag script} {
        set ::lingofuse::asyncHandlers($tag) $script
        return [lfx uid_async_call $uid [$param raw] $tag]
    }
    method send_p2p_async {name param tag script} {
        set ::lingofuse::asyncHandlers($tag) $script
        return [lfx p2pname_async_call $name [$param raw] $tag]
    }
    method pump {duration_ms {timeout_ms 10}} {
        set end [expr {[lfx now_ms] + $duration_ms}]
        set n 0
        while {[lfx now_ms] < $end} {
            if {[my pump_once $timeout_ms]} { incr n }
        }
        return $n
    }
}
proc ::lingofuse::new_framework {} { return [::lingofuse::Framework new] }
proc ::lingofuse::new_app {name desc} { return [::lingofuse::AppHandle new $name $desc] }

# =============================================================================
# Remote invocation (thin wrappers)
# =============================================================================
proc ::lingofuse::call {app param {timeout_ms 5000}} {
    set outPtr [lfx call $app [$param raw] $timeout_ms]
    if {$outPtr eq "" || $outPtr == 0} { return [::lingofuse::new_data_handle $app] }
    return [::lingofuse::DataHandle new "" $outPtr 1]
}
proc ::lingofuse::async_call {app param tag {sequenced 0}} {
    if {$sequenced} { return [lfx async_sequenced_call $app [$param raw] $tag] }
    return [lfx async_call $app [$param raw] $tag]
}
proc ::lingofuse::notify {app param {sequenced 0}} {
    if {$sequenced} { lfx sequenced_notify $app [$param raw] } else { lfx notify $app [$param raw] }
}
proc ::lingofuse::uid_call {uid param {timeout_ms 5000}} {
    set outPtr [lfx uid_call $uid [$param raw] $timeout_ms]
    return [::lingofuse::DataHandle new "" $outPtr 1]
}
proc ::lingofuse::uid_async_call {uid param tag {sequenced 0}} {
    if {$sequenced} { return [lfx uid_async_sequenced_call $uid [$param raw] $tag] }
    return [lfx uid_async_call $uid [$param raw] $tag]
}
proc ::lingofuse::uid_notify {uid param {sequenced 0}} {
    if {$sequenced} { lfx uid_sequenced_notify $uid [$param raw] } else { lfx uid_notify $uid [$param raw] }
}
proc ::lingofuse::p2pname_call {name param {timeout_ms 5000}} {
    set outPtr [lfx p2pname_call $name [$param raw] $timeout_ms]
    return [::lingofuse::DataHandle new "" $outPtr 1]
}
proc ::lingofuse::p2pname_async_call {name param tag {sequenced 0}} {
    if {$sequenced} { return [lfx p2pname_async_sequenced_call $name [$param raw] $tag] }
    return [lfx p2pname_async_call $name [$param raw] $tag]
}
proc ::lingofuse::p2pname_notify {name param {sequenced 0}} {
    if {$sequenced} { lfx p2pname_sequenced_notify $name [$param raw] } else { lfx p2pname_notify $name [$param raw] }
}