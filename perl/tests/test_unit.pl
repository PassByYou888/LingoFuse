# -----------------------------------------------------------------------------
# test_unit.pl -- in-process unit tests for the Perl (FFI::Platypus) binding.
# -----------------------------------------------------------------------------
use strict;
use warnings;
use utf8;
use Encode ();
use FindBin qw($Bin);
use lib "$Bin/../lingofuse";
use LingoFuse;

my ($passed, $failed) = (0, 0);
sub check {
    my ($cond, $name) = @_;
    if ($cond) { binmode(STDOUT, ':encoding(UTF-8)'); print "[PASS] $name\n"; $passed++; }
    else { binmode(STDOUT, ':encoding(UTF-8)'); print "[FAIL] $name\n"; $failed++; }
}

binmode(STDOUT, ':encoding(UTF-8)');
print "=== LingoFuse Perl binding -- unit tests ===\n";
my $runtime = $ENV{LF_RUNTIME} // '';
check(LingoFuse::load_runtime($runtime), "runtime loads (" . LingoFuse::last_error() . ")");
check(length(LingoFuse::bridge_version()) > 0, "bridge version reported");
check(LingoFuse::is_loaded(), "is_loaded is true");

# --- typed data handle round trip --------------------------------------------
{
    my $h = LingoFuse::new_data_handle('types');
    check($h->write_i8(-8), "write i8");
    check($h->write_u8(0xFE), "write u8");
    check($h->write_i16(-12345), "write i16");
    check($h->write_u16(0xABCD), "write u16");
    check($h->write_i32(-123456789), "write i32");
    check($h->write_u32(0xDEADBEEF), "write u32");
    check($h->write_i64(-123456789012345), "write i64");
    check($h->write_u64(0x0123456789ABCDEF), "write u64");
    check($h->write_f32(2.75), "write f32");
    check($h->write_f64(3.141592653589793), "write f64");
    my $text = 'hello-中文-lf';
    check($h->write_string($text), "write string");
    my $uid = join('', map { chr($_) } 1 .. 32);
    check($h->write_uid($uid), "write uid");
    my $expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + length(Encode::encode('UTF-8', $text)) + 1 + 32;
    check($h->size == $expected, "payload size is exactly $expected bytes (got " . $h->size . ")");
    check($h->pos == $expected, "position advanced to the end");
    $h->set_pos(0);
    check($h->read_i8 == -8, "read i8");
    check($h->read_u8 == 0xFE, "read u8");
    check($h->read_i16 == -12345, "read i16");
    check($h->read_u16 == 0xABCD, "read u16");
    check($h->read_i32 == -123456789, "read i32");
    check($h->read_u32 == 0xDEADBEEF, "read u32");
    check($h->read_i64 == -123456789012345, "read i64");
    check($h->read_u64 == 0x0123456789ABCDEF, "read u64");
    check(abs($h->read_f32 - 2.75) < 1e-6, "read f32");
    check($h->read_f64 == 3.141592653589793, "read f64");
    check($h->read_string eq $text, "read string (UTF-8 preserved)");
    check($h->read_uid eq $uid, "read uid");
    check($h->pos == $expected, "cursor at the end after reads");
    $h->close;
}

# --- wire format corner cases ------------------------------------------------
{
    my $h = LingoFuse::new_data_handle('empty');
    check($h->write_string(''), "write empty string");
    check($h->size == 1, "empty string is a single NUL byte");
    $h->set_pos(0);
    check($h->read_string eq '', "read empty string");
    $h->close;
}
{
    my $h = LingoFuse::new_data_handle('nul');
    check($h->write_bytes_z("\x4A\x53\x4F\x4E"), "write 4 non-NUL bytes");
    $h->set_size(4); $h->set_pos(0);
    my $s = $h->read_string;
    check($s eq 'JSON', "fault tolerant read without NUL returns remaining bytes ($s)");
    check($h->pos == 5, "cursor moved to size + 1 (got " . $h->pos . ")");
    $h->close;
}
{
    my $h = LingoFuse::new_data_handle('seq');
    $h->write_string('first'); $h->write_string('second'); $h->set_pos(0);
    check($h->read_string eq 'first', "first of two strings");
    check($h->read_string eq 'second', "second of two strings");
    $h->close;
}
{
    my $h = LingoFuse::new_data_handle_permanent('perm');
    $h->write_i32(42); $h->set_pos(0);
    check($h->read_i32 == 42, "permanent handle round trip");
    $h->close;
}
{
    my $h = LingoFuse::new_data_handle('side');
    check($h->p2p_uid eq ("\0" x 32), "p2p_uid on a non-input handle is zero-filled");
    check($h->p2p_name eq '', "p2p_name on a non-input handle is empty");
    $h->close;
}

# --- app handle, registration, local dispatch ---------------------------------
my $fw = LingoFuse::new_framework();
my $app = $fw->new_app('perl_unit_app', 'Perl unit test app');
check($app->{raw}, "app handle created");
check($app->name_from_lib eq 'perl_unit_app', "app name read back");
check($fw->register_call($app, 'add', 'a+b', sub {
    my ($inp, $out) = @_;
    $out->write_i32($inp->read_i32 + $inp->read_i32);
}), "register call add");
check(!$fw->register_call($app, 'add', 'duplicate', sub {}), "duplicate registration rejected");

my $notify_value = 0;
check($fw->register_notify($app, 'ping', 'one-way', sub { $notify_value = $_[0]->read_i32 }), "register notify ping");

my $p = LingoFuse::new_data_handle('add'); $p->write_i32(5); $p->write_i32(7); $p->set_pos(0);
my $r = $fw->local_call($app, $p);
check($r->size == 4 && $r->read_i32 == 12, "local_call add(5, 7) == 12");
$r->close; $p->close;

my $n = LingoFuse::new_data_handle('ping'); $n->write_i32(99); $n->set_pos(0);
$fw->local_notify($app, $n);
check($notify_value == 99, "local_notify delivered value 99");
$n->close;

my $p2 = LingoFuse::new_data_handle('ADD'); $p2->write_i32(1); $p2->write_i32(2); $p2->set_pos(0);
my $r2 = $fw->local_call($app, $p2);
check($r2->read_i32 == 3, "local_call is case-insensitive on API name");
$r2->close; $p2->close;

check($fw->unregister($app, 'ping'), "unregister ping succeeds");
check($fw->register_p2p_call('perl_p2p_probe', 'p2p probe', sub { $_[1]->write_i32(7) }), "register_p2p_call accepted");
check($fw->unregister_p2p('perl_p2p_probe'), "unregister_p2p succeeds");

# --- options ---------------------------------------------------------------
LingoFuse::set_quiet(1);
check(LingoFuse::get_bool_option('Quiet'), "Quiet option round trip (true)");
LingoFuse::set_overlap_connection(1);
check(LingoFuse::get_bool_option('Overlap_Connection'), "Overlap_Connection option round trip");
LingoFuse::set_wait_connection_timeout(12345);
check(LingoFuse::get_option('Wait_Connection_Timeout') eq '12345', "Wait_Connection_Timeout option round trip");
LingoFuse::set_p2p_name('perl-unit-p2p');
check(LingoFuse::get_option('LF_P2P_name') eq 'perl-unit-p2p', "LF_P2P_name option round trip");

# --- queries on an unprepared process --------------------------------------
check(!LingoFuse::check_app('definitely_not_there'), "check_app false for unknown app");
check(!LingoFuse::wait_for_api('definitely_not_there', 'add', 300), "wait_for_api times out on unknown app");
check(!LingoFuse::check_uid("\0" x 32), "check_uid false for null uid");

$app->close;
LingoFuse::shutdown();

print "[RESULT] passed=$passed failed=$failed\n";
exit($failed > 0 ? 1 : 0);
