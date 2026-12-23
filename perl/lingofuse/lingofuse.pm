# -----------------------------------------------------------------------------
# lingofuse.pm -- Perl (FFI::Platypus) binding for LingoFuse.
#
# Calls the flat C bridge (lf_bridge.c -> lf_bridge.dll, compiled by build.ps1)
# through FFI::Platypus.  Strings crossing the bridge are UTF-8 encoded bytes.
# -----------------------------------------------------------------------------
package LingoFuse;

use strict;
use warnings;
use Encode ();
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(scalar_to_pointer buffer_to_scalar);

our $VERSION = '1.0.0';
our $EV_CALL = 1;
our $EV_NOTIFY = 2;
our $EV_ASYNC = 3;
our $EV_CONNECT = 4;
our $EV_DISCONNECT = 5;

my $bridge_path = $ENV{LF_BRIDGE} || 'lf_bridge.dll';
our $FFI = FFI::Platypus->new(api => 2, lib => $bridge_path);

$FFI->attach(lfx_load                => ['string'] => 'int');
$FFI->attach(lfx_loaded              => [] => 'int');
$FFI->attach(lfx_last_error          => [] => 'string');
$FFI->attach(lfx_version             => [] => 'string');
$FFI->attach(lfx_free                => ['opaque'] => 'void');
$FFI->attach(lfx_unload              => [] => 'void');
$FFI->attach(lfx_now_ms              => [] => 'sint64');
$FFI->attach(lfx_sleep_ms            => ['sint32'] => 'void');
$FFI->attach(lfx_poll                => ['opaque', 'sint32'] => 'int');
$FFI->attach(lfx_event_reply         => ['sint32'] => 'int');
$FFI->attach(lfx_event_release       => ['sint32'] => 'int');
$FFI->attach(lfx_events_clear        => [] => 'int');

$FFI->attach(lfx_data_create          => ['string'] => 'opaque');
$FFI->attach(lfx_data_create_permanent=> ['string'] => 'opaque');
$FFI->attach(lfx_data_free            => ['opaque'] => 'void');
$FFI->attach(lfx_data_buffer          => ['opaque'] => 'opaque');
$FFI->attach(lfx_data_write           => ['opaque', 'opaque', 'sint64'] => 'sint64');
$FFI->attach(lfx_data_read            => ['opaque', 'opaque', 'sint64'] => 'sint64');
$FFI->attach(lfx_data_pos             => ['opaque'] => 'sint64');
$FFI->attach(lfx_data_setpos          => ['opaque', 'sint64'] => 'void');
$FFI->attach(lfx_data_size            => ['opaque'] => 'sint64');
$FFI->attach(lfx_data_setsize         => ['opaque', 'sint64'] => 'void');
$FFI->attach(lfx_data_p2p_uid         => ['opaque', 'opaque'] => 'int');
$FFI->attach(lfx_data_p2p_name        => ['opaque', 'opaque', 'sint32'] => 'int');

$FFI->attach(lfx_write_i8   => ['opaque', 'sint32'] => 'int');
$FFI->attach(lfx_write_u8   => ['opaque', 'uint32'] => 'int');
$FFI->attach(lfx_write_i16  => ['opaque', 'sint32'] => 'int');
$FFI->attach(lfx_write_u16  => ['opaque', 'uint32'] => 'int');
$FFI->attach(lfx_write_i32  => ['opaque', 'sint32'] => 'int');
$FFI->attach(lfx_write_u32  => ['opaque', 'uint32'] => 'int');
$FFI->attach(lfx_write_i64  => ['opaque', 'sint64'] => 'int');
$FFI->attach(lfx_write_u64  => ['opaque', 'uint64'] => 'int');
$FFI->attach(lfx_write_f32  => ['opaque', 'float'] => 'int');
$FFI->attach(lfx_write_f64  => ['opaque', 'double'] => 'int');
$FFI->attach(lfx_write_string    => ['opaque', 'opaque'] => 'int');
$FFI->attach(lfx_write_bytes_z   => ['opaque', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_write_uid       => ['opaque', 'opaque'] => 'int');

$FFI->attach(lfx_read_i8   => ['opaque', 'sint32*'] => 'int');
$FFI->attach(lfx_read_u8   => ['opaque', 'uint32*'] => 'int');
$FFI->attach(lfx_read_i16  => ['opaque', 'sint32*'] => 'int');
$FFI->attach(lfx_read_u16  => ['opaque', 'uint32*'] => 'int');
$FFI->attach(lfx_read_i32  => ['opaque', 'sint32*'] => 'int');
$FFI->attach(lfx_read_u32  => ['opaque', 'uint32*'] => 'int');
$FFI->attach(lfx_read_i64  => ['opaque', 'sint64*'] => 'int');
$FFI->attach(lfx_read_u64  => ['opaque', 'uint64*'] => 'int');
$FFI->attach(lfx_read_f32  => ['opaque', 'float*'] => 'int');
$FFI->attach(lfx_read_f64  => ['opaque', 'double*'] => 'int');
$FFI->attach(lfx_read_bytes_z => ['opaque', 'opaque', 'sint32'] => 'sint64');
$FFI->attach(lfx_read_uid  => ['opaque', 'opaque'] => 'int');
$FFI->attach(lfx_read_string_alloc => ['opaque'] => 'opaque');
$FFI->attach(lfx_read_string => ['opaque', 'opaque', 'sint32'] => 'sint32');

$FFI->attach(lfx_app_create        => ['string', 'string'] => 'opaque');
$FFI->attach(lfx_app_free          => ['opaque'] => 'void');
$FFI->attach(lfx_app_name          => ['opaque', 'opaque', 'sint32'] => 'sint32');
$FFI->attach(lfx_generate_app_name => ['opaque', 'sint32'] => 'sint32');
$FFI->attach(lfx_bind_app          => ['opaque'] => 'int');
$FFI->attach(lfx_register_call     => ['opaque', 'sint32', 'string', 'string'] => 'int');
$FFI->attach(lfx_register_notify   => ['opaque', 'sint32', 'string', 'string'] => 'int');
$FFI->attach(lfx_unregister        => ['opaque', 'string'] => 'int');
$FFI->attach(lfx_register_p2p_call => ['sint32', 'string', 'string'] => 'int');
$FFI->attach(lfx_register_p2p_notify => ['sint32', 'string', 'string'] => 'int');
$FFI->attach(lfx_unregister_p2p    => ['string'] => 'int');

$FFI->attach(lfx_reset_prepare     => [] => 'void');
$FFI->attach(lfx_prepare_service   => ['string', 'string'] => 'int');
$FFI->attach(lfx_prepare_client    => ['string', 'opaque'] => 'int');
$FFI->attach(lfx_prepare_done      => [] => 'int');
$FFI->attach(lfx_exit_main_thread  => [] => 'void');
$FFI->attach(lfx_check_main_thread => [] => 'int');
$FFI->attach(lfx_shutdown          => [] => 'void');

$FFI->attach(lfx_call                 => ['string', 'opaque', 'uint64'] => 'opaque');
$FFI->attach(lfx_async_call           => ['string', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_async_sequenced_call => ['string', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_notify               => ['string', 'opaque'] => 'void');
$FFI->attach(lfx_sequenced_notify     => ['string', 'opaque'] => 'void');
$FFI->attach(lfx_uid_call             => ['opaque', 'opaque', 'uint64'] => 'opaque');
$FFI->attach(lfx_uid_async_call       => ['opaque', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_uid_async_sequenced_call => ['opaque', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_uid_notify           => ['opaque', 'opaque'] => 'void');
$FFI->attach(lfx_uid_sequenced_notify => ['opaque', 'opaque'] => 'void');
$FFI->attach(lfx_p2pname_call         => ['string', 'opaque', 'uint64'] => 'opaque');
$FFI->attach(lfx_p2pname_async_call   => ['string', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_p2pname_async_sequenced_call => ['string', 'opaque', 'sint32'] => 'int');
$FFI->attach(lfx_p2pname_notify       => ['string', 'opaque'] => 'void');
$FFI->attach(lfx_p2pname_sequenced_notify => ['string', 'opaque'] => 'void');

$FFI->attach(lfx_check_app        => ['string'] => 'int');
$FFI->attach(lfx_check_api        => ['string', 'string'] => 'int');
$FFI->attach(lfx_check_uid        => ['opaque'] => 'int');
$FFI->attach(lfx_check_uid_api    => ['opaque', 'string'] => 'int');
$FFI->attach(lfx_check_p2pname    => ['string'] => 'int');
$FFI->attach(lfx_check_p2pname_api=> ['string', 'string'] => 'int');

$FFI->attach(lfx_set_option       => ['string', 'string'] => 'void');
$FFI->attach(lfx_get_option       => ['string', 'opaque', 'sint32'] => 'sint32');
$FFI->attach(lfx_status_count     => [] => 'int');
$FFI->attach(lfx_get_status       => ['opaque', 'sint32'] => 'sint32');
$FFI->attach(lfx_post_status      => ['string'] => 'void');
$FFI->attach(lfx_set_network_event=> ['sint32'] => 'void');

sub _utz { my ($s) = @_; return Encode::encode('UTF-8', $s) . "\0"; }
sub _from_z { my ($bytes) = @_; my $i = index($bytes, "\0"); $bytes = substr($bytes, 0, $i) if $i >= 0; return Encode::decode('UTF-8', $bytes); }

sub bridge_version { return lfx_version(); }
sub last_error { return lfx_last_error(); }
sub load_runtime { my ($p) = @_; return lfx_load($p // '') == 1; }
sub is_loaded { return lfx_loaded() == 1; }
sub unload_runtime { lfx_events_clear(); lfx_unload(); }
sub now_ms { return lfx_now_ms(); }
sub sleep_ms { my ($ms) = @_; lfx_sleep_ms($ms); }

# ---- options ---------------------------------------------------------------
sub set_option { my ($n, $v) = @_; lfx_set_option(_utz($n), _utz($v)); }
sub get_option {
    my ($n) = @_;
    my $buf = "\0" x 1024;
    lfx_get_option(_utz($n), scalar_to_pointer($buf), 1024);
    return _from_z($buf);
}
sub set_bool_option { my ($n, $v) = @_; set_option($n, $v ? '1' : '0'); }
sub get_bool_option {
    my ($n) = @_;
    my $v = get_option($n);
    return length($v) > 0 && $v ne '0' && lc($v) ne 'false';
}
sub set_password { set_option('password', $_[0]); }
sub set_quiet { set_bool_option('Quiet', $_[0]); }
sub set_overlap_connection { set_bool_option('Overlap_Connection', $_[0]); }
sub set_wait_connection_ready_ok { set_bool_option('Wait_Connection_ReadyOk', $_[0]); }
sub set_wait_connection_timeout { set_option('Wait_Connection_Timeout', "$_[0]"); }
sub set_p2p_name { set_option('LF_P2P_name', $_[0]); }
sub apply_standard_client_profile {
    my ($wait_ready, $timeout_ms) = @_;
    set_quiet(1); set_overlap_connection(1);
    set_wait_connection_ready_ok($wait_ready); set_wait_connection_timeout($timeout_ms);
}

# ---- DataHandle --------------------------------------------------------------
sub new_data_handle { my ($api) = @_; return bless { raw => lfx_data_create(_utz($api)), api => $api, owned => 1 }, 'LingoFuse::DataHandle'; }
sub new_data_handle_permanent { my ($api) = @_; return bless { raw => lfx_data_create_permanent(_utz($api)), api => $api, owned => 1 }, 'LingoFuse::DataHandle'; }
sub wrap_borrowed { my ($raw, $api) = @_; return bless { raw => $raw, api => $api, owned => 0 }, 'LingoFuse::DataHandle'; }

# ---- AppHandle ---------------------------------------------------------------
sub new_app_handle { my ($raw, $name) = @_; return bless { raw => $raw, name => $name }, 'LingoFuse::AppHandle'; }

# ---- Framework ---------------------------------------------------------------
sub new_framework { return bless {
    call_handlers => {}, notify_handlers => {}, async_handlers => {},
    call_by_name => {}, notify_by_name => {}, next_handler_id => 1,
}, 'LingoFuse::Framework'; }

# ---- framework-level operations ------------------------------------------------
sub reset_prepare { lfx_reset_prepare(); }
sub prepare_service { my ($l, $p) = @_; return lfx_prepare_service(_utz($l), _utz($p)); }
sub prepare_client { my ($p, $app) = @_; return lfx_prepare_client(_utz($p), $app->{raw}); }
sub prepare_client_no_app { my ($p) = @_; return lfx_prepare_client(_utz($p), undef); }
sub prepare_done { return lfx_prepare_done() == 1; }
sub main_thread_active { return lfx_check_main_thread() == 1; }
sub exit_main_thread { lfx_exit_main_thread(); }
sub shutdown { lfx_shutdown(); }
sub generate_app_name {
    my $buf = "\0" x 512; lfx_generate_app_name(scalar_to_pointer($buf), 512); return _from_z($buf);
}
sub check_app { return lfx_check_app(_utz($_[0])) == 1; }
sub check_api { return lfx_check_api(_utz($_[0]), _utz($_[1])) == 1; }
sub check_uid { my ($uid) = @_; return lfx_check_uid(scalar_to_pointer($uid)) == 1; }
sub check_uid_api { my ($uid, $api) = @_; return lfx_check_uid_api(scalar_to_pointer($uid), _utz($api)) == 1; }
sub check_p2pname { return lfx_check_p2pname(_utz($_[0])) == 1; }
sub check_p2pname_api { return lfx_check_p2pname_api(_utz($_[0]), _utz($_[1])) == 1; }
sub wait_for_api {
    my ($app, $api, $timeout_ms) = @_;
    my $end = now_ms() + $timeout_ms;
    while (1) {
        return 1 if check_api($app, $api);
        return 0 if now_ms() >= $end;
        sleep_ms(100);
    }
}
sub call { my ($app, $param, $t) = @_; return bless { raw => lfx_call(_utz($app), $param->{raw}, $t), api => $param->{api}, owned => 1 }, 'LingoFuse::DataHandle'; }
sub notify { my ($app, $param) = @_; lfx_notify(_utz($app), $param->{raw}); }
sub sequenced_notify { my ($app, $param) = @_; lfx_sequenced_notify(_utz($app), $param->{raw}); }
sub uid_call { my ($uid, $param, $t) = @_; return bless { raw => lfx_uid_call(scalar_to_pointer($uid), $param->{raw}, $t), api => $param->{api}, owned => 1 }, 'LingoFuse::DataHandle'; }
sub uid_notify { my ($uid, $param) = @_; lfx_uid_notify(scalar_to_pointer($uid), $param->{raw}); }
sub p2pname_call { my ($name, $param, $t) = @_; return bless { raw => lfx_p2pname_call(_utz($name), $param->{raw}, $t), api => $param->{api}, owned => 1 }, 'LingoFuse::DataHandle'; }
sub p2pname_notify { my ($name, $param) = @_; lfx_p2pname_notify(_utz($name), $param->{raw}); }
sub status_count { return lfx_status_count(); }
sub post_status { lfx_post_status(_utz($_[0])); }
sub get_status { my $buf = "\0" x 1024; lfx_get_status(scalar_to_pointer($buf), 1024); return _from_z($buf); }

# =============================================================================
package LingoFuse::DataHandle;
use strict; use warnings;
use FFI::Platypus::Buffer qw(scalar_to_pointer buffer_to_scalar);

sub is_nil { return !defined $_[0]->{raw} || $_[0]->{raw} == 0; }
sub size { return LingoFuse::lfx_data_size($_[0]->{raw}); }
sub pos { return LingoFuse::lfx_data_pos($_[0]->{raw}); }
sub set_pos { LingoFuse::lfx_data_setpos($_[0]->{raw}, $_[1]); }
sub set_size { LingoFuse::lfx_data_setsize($_[0]->{raw}, $_[1]); }
sub rewind { $_[0]->set_pos(0); }
sub buffer { return LingoFuse::lfx_data_buffer($_[0]->{raw}); }
sub close { my ($s) = @_; if ($s->{owned} && $s->{raw}) { LingoFuse::lfx_data_free($s->{raw}); $s->{raw} = undef; } }

sub write_i8 { return LingoFuse::lfx_write_i8($_[0]->{raw}, $_[1]) == 1; }
sub write_u8 { return LingoFuse::lfx_write_u8($_[0]->{raw}, $_[1]) == 1; }
sub write_i16 { return LingoFuse::lfx_write_i16($_[0]->{raw}, $_[1]) == 1; }
sub write_u16 { return LingoFuse::lfx_write_u16($_[0]->{raw}, $_[1]) == 1; }
sub write_i32 { return LingoFuse::lfx_write_i32($_[0]->{raw}, $_[1]) == 1; }
sub write_u32 { return LingoFuse::lfx_write_u32($_[0]->{raw}, $_[1]) == 1; }
sub write_i64 { return LingoFuse::lfx_write_i64($_[0]->{raw}, $_[1]) == 1; }
sub write_u64 { return LingoFuse::lfx_write_u64($_[0]->{raw}, $_[1]) == 1; }
sub write_f32 { return LingoFuse::lfx_write_f32($_[0]->{raw}, $_[1]) == 1; }
sub write_f64 { return LingoFuse::lfx_write_f64($_[0]->{raw}, $_[1]) == 1; }
sub write_string {
    my ($s, $v) = @_;
    my $z = LingoFuse::_utz($v);
    return LingoFuse::lfx_write_string($s->{raw}, scalar_to_pointer($z)) == 1;
}
sub write_bytes_z {
    my ($s, $data) = @_;
    my $copy = $data;
    return LingoFuse::lfx_write_bytes_z($s->{raw}, scalar_to_pointer($copy), length($copy)) == 1;
}
sub write_buffer { my ($s, $data) = @_; my $copy = $data; return LingoFuse::lfx_data_write($s->{raw}, scalar_to_pointer($copy), length($copy)); }
sub read_buffer { my ($s, $n) = @_; return '' if $n <= 0; my $buf = "\0" x $n; my $got = LingoFuse::lfx_data_read($s->{raw}, scalar_to_pointer($buf), $n); return '' if $got <= 0; return substr($buf, 0, $got); }
sub write_uid {
    my ($s, $uid) = @_;
    return 0 if length($uid) < 32;
    my $copy = $uid;
    return LingoFuse::lfx_write_uid($s->{raw}, scalar_to_pointer($copy)) == 1;
}

sub _rd {
    my ($s, $fn, $typ) = @_;
    my $v = 0;
    my $r = $typ eq 'f' ? 0.0 : 0;
    LingoFuse->can($fn)->($s->{raw}, \$r);
    return $r;
}
sub read_i8 { return unpack('c', pack('C', _rd($_[0], 'lfx_read_i8', 'i') & 0xFF)); }
sub read_u8 { return _rd($_[0], 'lfx_read_u8', 'i') & 0xFF; }
sub read_i16 { my $v = _rd($_[0], 'lfx_read_i16', 'i') & 0xFFFF; $v -= 65536 if $v >= 32768; return $v; }
sub read_u16 { return _rd($_[0], 'lfx_read_u16', 'i') & 0xFFFF; }
sub read_i32 { return _rd($_[0], 'lfx_read_i32', 'i'); }
sub read_u32 { return _rd($_[0], 'lfx_read_u32', 'i'); }
sub read_i64 { return _rd($_[0], 'lfx_read_i64', 'i'); }
sub read_u64 { return _rd($_[0], 'lfx_read_u64', 'i'); }
sub read_f32 { return _rd($_[0], 'lfx_read_f32', 'f'); }
sub read_f64 { return _rd($_[0], 'lfx_read_f64', 'f'); }
sub read_string {
    my ($s) = @_;
    my $cap = 4096;
    my $buf = "\0" x $cap;
    my $n = LingoFuse::lfx_read_string($s->{raw}, scalar_to_pointer($buf), $cap);
    return '' if $n <= 0;
    return Encode::decode('UTF-8', substr($buf, 0, $n));
}
sub read_bytes_z {
    my ($s) = @_;
    my $rem = $s->size - $s->pos;
    return '' if $rem <= 0;
    my $buf = "\0" x $rem;
    my $n = LingoFuse::lfx_read_bytes_z($s->{raw}, scalar_to_pointer($buf), $rem);
    return '' if $n <= 0;
    return substr($buf, 0, $n);
}
sub read_uid {
    my ($s) = @_;
    my $buf = "\0" x 32;
    LingoFuse::lfx_read_uid($s->{raw}, scalar_to_pointer($buf));
    return $buf;
}
sub p2p_uid {
    my ($s) = @_;
    my $buf = "\0" x 32;
    LingoFuse::lfx_data_p2p_uid($s->{raw}, scalar_to_pointer($buf));
    return $buf;
}
sub p2p_name {
    my ($s) = @_;
    my $buf = "\0" x 512;
    LingoFuse::lfx_data_p2p_name($s->{raw}, scalar_to_pointer($buf), 512);
    my $i = index($buf, "\0");
    return Encode::decode('UTF-8', $i >= 0 ? substr($buf, 0, $i) : $buf);
}
# =============================================================================
package LingoFuse::Framework;
use strict; use warnings;
use FFI::Platypus::Memory qw(malloc free memset);
use FFI::Platypus::Buffer qw(scalar_to_pointer buffer_to_scalar);

sub _alloc_id { my ($s) = @_; my $id = $s->{next_handler_id}; $s->{next_handler_id}++; return $id; }

sub new_app {
    my ($s, $name, $desc) = @_;
    my $raw = LingoFuse::lfx_app_create(LingoFuse::_utz($name), LingoFuse::_utz($desc));
    return LingoFuse::new_app_handle($raw, $name);
}
sub register_call {
    my ($s, $app, $method, $desc, $handler) = @_;
    my $id = $s->_alloc_id();
    return 0 unless LingoFuse::lfx_register_call($app->{raw}, $id, LingoFuse::_utz($method), LingoFuse::_utz($desc)) == 1;
    $s->{call_handlers}{$id} = $handler;
    $s->{call_by_name}{lc $method} = $id;
    return 1;
}
sub register_notify {
    my ($s, $app, $method, $desc, $handler) = @_;
    my $id = $s->_alloc_id();
    return 0 unless LingoFuse::lfx_register_notify($app->{raw}, $id, LingoFuse::_utz($method), LingoFuse::_utz($desc)) == 1;
    $s->{notify_handlers}{$id} = $handler;
    $s->{notify_by_name}{lc $method} = $id;
    return 1;
}
sub register_p2p_call {
    my ($s, $method, $desc, $handler) = @_;
    my $id = $s->_alloc_id();
    return 0 unless LingoFuse::lfx_register_p2p_call($id, LingoFuse::_utz($method), LingoFuse::_utz($desc)) == 1;
    $s->{call_handlers}{$id} = $handler;
    return 1;
}
sub register_p2p_notify {
    my ($s, $method, $desc, $handler) = @_;
    my $id = $s->_alloc_id();
    return 0 unless LingoFuse::lfx_register_p2p_notify($id, LingoFuse::_utz($method), LingoFuse::_utz($desc)) == 1;
    $s->{notify_handlers}{$id} = $handler;
    return 1;
}
sub unregister { my ($s, $app, $method) = @_; return LingoFuse::lfx_unregister($app->{raw}, LingoFuse::_utz($method)) == 1; }
sub unregister_p2p { my ($s, $method) = @_; return LingoFuse::lfx_unregister_p2p(LingoFuse::_utz($method)) == 1; }
sub set_network_handlers {
    my ($s, $conn, $disc) = @_;
    $s->{on_connect} = $conn; $s->{on_disconnect} = $disc;
    LingoFuse::lfx_set_network_event(1);
}
sub local_call {
    my ($s, $app, $param) = @_;
    my $out = LingoFuse::new_data_handle($param->{api});
    my $id = $s->{call_by_name}{lc $param->{api}};
    if ($id && $s->{call_handlers}{$id}) {
        $s->{call_handlers}{$id}->($param, LingoFuse::wrap_borrowed($out->{raw}, $param->{api}));
        $out->set_pos(0);
    }
    return $out;
}
sub local_notify {
    my ($s, $app, $param) = @_;
    my $id = $s->{notify_by_name}{lc $param->{api}};
    if ($id && $s->{notify_handlers}{$id}) { $s->{notify_handlers}{$id}->($param); }
}
sub pump_once {
    my ($s, $timeout_ms) = @_;
    my $mem = malloc(512);
    memset($mem, 0, 512);
    my $got = LingoFuse::lfx_poll($mem, $timeout_ms // 0);
    if ($got != 1) { free($mem); return 0; }
    my $hdr = buffer_to_scalar($mem, 40);
    my ($kind, $handler, $event_id, $status) = unpack('l4', substr($hdr, 0, 16));
    my $input  = unpack('Q', substr($hdr, 16, 8));
    my $output = unpack('Q', substr($hdr, 24, 8));
    if ($kind == 1) {
        my $h = $s->{call_handlers}{$handler};
        $h->(LingoFuse::wrap_borrowed($input, ''), LingoFuse::wrap_borrowed($output, '')) if $h;
        LingoFuse::lfx_event_reply($event_id);
    } elsif ($kind == 2) {
        my $h = $s->{notify_handlers}{$handler};
        $h->(LingoFuse::wrap_borrowed($input, '')) if $h;
        LingoFuse::lfx_event_release($event_id);
    } elsif ($kind == 3) {
        my $h = $s->{async_handlers}{$handler};
        $h->($handler, $status != 0 ? LingoFuse::wrap_borrowed($input, '') : LingoFuse::wrap_borrowed(0, '')) if $h;
        LingoFuse::lfx_event_release($event_id);
    } elsif ($kind == 4 || $kind == 5) {
        my $addr = buffer_to_scalar($mem + 40, 256);
        my $i = index($addr, "\0");
        $addr = substr($addr, 0, $i) if $i >= 0;
        my $h = $kind == 4 ? $s->{on_connect} : $s->{on_disconnect};
        $h->($addr) if $h;
        LingoFuse::lfx_event_release($event_id);
    } else {
        LingoFuse::lfx_event_release($event_id);
    }
    free($mem);
    return 1;
}
sub pump_for {
    my ($s, $seconds) = @_;
    my $end = LingoFuse::now_ms() + int($seconds * 1000);
    while (LingoFuse::now_ms() < $end) { $s->pump_once(50); }
}
sub send_uid_async { my ($s, $uid, $param, $tag, $handler) = @_; $s->{async_handlers}{$tag} = $handler; my $copy = $uid; return LingoFuse::lfx_uid_async_call(scalar_to_pointer($copy), $param->{raw}, $tag); }
sub send_p2pname_async { my ($s, $name, $param, $tag, $handler) = @_; $s->{async_handlers}{$tag} = $handler; return LingoFuse::lfx_p2pname_async_call(LingoFuse::_utz($name), $param->{raw}, $tag); }
sub send_async {
    my ($s, $app, $param, $tag, $handler) = @_;
    $s->{async_handlers}{$tag} = $handler;
    return LingoFuse::lfx_async_call(LingoFuse::_utz($app), $param->{raw}, $tag);
}
package LingoFuse::AppHandle;
use strict; use warnings;
use FFI::Platypus::Buffer qw(scalar_to_pointer);
sub name_from_lib {
    my ($s) = @_;
    my $buf = "\0" x 512;
    LingoFuse::lfx_app_name($s->{raw}, scalar_to_pointer($buf), 512);
    return LingoFuse::_from_z($buf);
}
sub bind_to_clients { return LingoFuse::lfx_bind_app($_[0]->{raw}); }
sub close { my ($s) = @_; if ($s->{raw}) { LingoFuse::lfx_app_free($s->{raw}); $s->{raw} = undef; } }

1;