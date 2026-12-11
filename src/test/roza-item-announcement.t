use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Plugins;
use Network::Receive;
use Network::MessageTokenizer;

{
    package Local::PassiveNetwork;
    sub version { 0 }
    sub getState { 0 }
}

$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {}, 'Local::PassiveNetwork';
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my @events;
my $hook = Plugins::addHook('packet_special_item_obtain', sub { push @events, { %{$_[1]} } });

for my $case (
    [27242, 'A**', 'Coco'],
    [420458, 'N' x 5, 'Coco'],
    [400852, 'N' x 11, 'Grove'],
    [400832, 'N' x 8, 'Metaller'],
) {
    my ($item_id, $holder, $source) = @$case;
    $Globals::items_lut{$item_id} = "Test item $item_id";
    my $body = pack('C V C', 1, $item_id, length($holder)).$holder.pack('C', length($source)).$source;
    my $frame = pack('v v', 0x07FD, 4 + length($body)).$body;
    my $ok = eval { $receiver->parse($frame, $receiver); 1 };
    ok($ok, "announcement for item $item_id parses") or diag($@);
    my $event = $events[-1] || {};
    is($event->{ItemID}, $item_id, 'keeps complete item ID');
    is($event->{Holder}, $holder, 'reads player name at correct offset');
    is($event->{SourceName}, $source, 'reads monster name at correct offset');
}
$Globals::items_lut{400845} = 'Test source box';
my $body = pack('C V C', 0, 420458, 3).'B**'.pack('C V', 4, 400845);
my $frame = pack('v v', 0x07FD, 4 + length($body)).$body;
my $tokenizer = Network::MessageTokenizer->new({'07FD' => {length => -1}, '00B0' => {length => 8}});
$tokenizer->add(substr($frame, 0, 5));
ok(!defined $tokenizer->readNext(), 'waits for an incomplete item announcement');
my $next = pack('v', 0x00B0) . ("\0" x 6);
$tokenizer->add(substr($frame, 5) . $next);
is($tokenizer->readNext(), $frame, 'reassembles a split item announcement');
is($tokenizer->readNext(), $next, 'preserves the following coalesced packet');
my $ok = eval { $receiver->parse($frame, $receiver); 1 };
ok($ok, 'box announcement parses') or diag($@);
is($events[-1]{Holder}, 'B**', 'box announcement preserves player name');
is($events[-1]{SourceItemID}, 400845, 'box announcement preserves source item ID');
is($events[-1]{SourceName}, 'Test source box', 'box source is resolved by the item table');
Plugins::delHook($hook);
done_testing();
