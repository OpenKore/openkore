use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Encode qw(encode);
use Globals;
use Misc;
use Plugins;
use Network::Receive;
use Network::MessageTokenizer;
{ package Local::PassiveNetwork; sub version { 0 } sub getState { 0 } }
$Globals::masterServer = {serverType => 'ROza', serverEncoding => 'UTF-8'};
$Globals::net = bless {}, 'Local::PassiveNetwork';
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my $handler = $receiver->{packet_list}{'02FB'};
ok($handler, 'ROza recognizes staff announcement frames');
if ($handler) {
    my $text = 'Atenção: evento em Geffen!';
    my $bytes = encode('UTF-8', $text);
    my $frame = pack('v v a32', 0x02FB, 37 + length($bytes), '') . $bytes . "\0";
    my @values = unpack("x2 $handler->[1]", $frame);
    my %data; @data{@{$handler->[2]}} = @values;
    is($data{len}, length($frame), 'keeps variable frame length');
    is($data{message}, $bytes, 'extracts the text starting at byte 36');
    my $tok = Network::MessageTokenizer->new({'02FB' => {length => -1}, '00B0' => {length => 8}});
    $tok->add(substr($frame, 0, 11));
    ok(!defined $tok->readNext(), 'waits for a fragmented announcement');
    my $next = pack('v', 0x00B0) . ("\0" x 6);
    $tok->add(substr($frame, 11) . $next);
    is($tok->readNext(), $frame, 'reassembles the announcement');
    is($tok->readNext(), $next, 'preserves the next packet');
    my @events; my $hook = Plugins::addHook('packet_sysMsg', sub { push @events, { %{$_[1]} } });
    my $ok = eval { $receiver->parse($frame, $receiver); 1 };
    ok($ok, 'real receiver processes a synthetic staff notice') or diag($@);
    is($events[0]{Msg}, $text, 'system chat receives full UTF-8 text');
    $receiver->parse(substr($frame, 0, -1), $receiver);
    is(scalar @events, 1, 'rejects a truncated notice');
    Plugins::delHook($hook);
}
my $table = "$RealBin/../../tables/kRO/ZeroAmericas/recvpackets.txt";
if (open my $fh, '<', $table) { my $data = do { local $/; <$fh> }; like($data, qr/^02FB\s+-1\s*$/m, 'staff notice has variable framing') }
else { fail('ROza packet table exists') }
done_testing();
