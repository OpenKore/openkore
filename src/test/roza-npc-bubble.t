use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::Receive;
use Network::MessageTokenizer;
use Actor::You;
use Actor::NPC;
use ActorList;
use Plugins;

{ package Local::PassiveNetwork; sub version { 0 } sub getState { 0 } }
$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {}, 'Local::PassiveNetwork';
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my $handler = $receiver->{packet_list}{'02F8'};
ok($handler, 'ROza handles the NPC speech packet');
if ($handler) {
    is($handler->[0], 'npc_chat', 'reuses NPC speech behavior');
    my $id = pack('V', 0x12345678);
    my $text = "\x1cABCDEF\x1c";
    my $frame = pack('v v a4', 0x02F8, 37 + length($text), $id) . ("\0" x 28) . $text . "\0";
    my @values = unpack("x2 $handler->[1]", $frame);
    my %data; @data{@{$handler->[2]}} = @values;
    is($data{len}, length($frame), 'preserves declared length');
    is($data{ID}, $id, 'extracts the NPC ID at offset 4');
    is($data{message}, $text, 'preserves the entire translation token at offset 36');
    my $tokenizer = Network::MessageTokenizer->new({'02F8' => {length => -1}, '00B0' => {length => 8}});
    $tokenizer->add(substr($frame, 0, 10));
    ok(!defined $tokenizer->readNext(), 'waits for a fragmented NPC frame');
    my $following = pack('v', 0x00B0) . ("\0" x 6);
    $tokenizer->add(substr($frame, 10) . $following);
    is($tokenizer->readNext(), $frame, 'reassembles the complete NPC frame');
    is($tokenizer->readNext(), $following, 'preserves the next coalesced packet');
    $Globals::accountID = pack('V', 1);
    $Globals::char = Actor::You->new();
    $Globals::char->{pos_to} = {x => 1, y => 1};
    for my $list (\$Globals::playersList, \$Globals::monstersList, \$Globals::npcsList, \$Globals::petsList, \$Globals::portalsList, \$Globals::slavesList, \$Globals::elementalsList) {
        $$list = ActorList->new('Actor');
    }
    my $npc = Actor::NPC->new();
    $npc->{ID} = $id; $npc->{name} = 'Test NPC'; $npc->{pos_to} = {x => 1, y => 2};
    $Globals::npcsList->add($npc);
    my @events;
    my $translate = Plugins::addHook('bytesToString', sub { ${$_[1]{string}} = 'Translated speech' if ${$_[1]{string}} eq $text });
    my $hook = Plugins::addHook('npc_chat', sub { push @events, { %{$_[1]} } });
    my $ok = eval { $receiver->parse($frame, $receiver); 1 };
    ok($ok, 'real receiver handles a localized NPC bubble') or diag($@);
    is($events[0]{ID}, $id, 'NPC chat hook receives the correct actor ID');
    is($events[0]{message}, 'Translated speech', 'NPC chat receives the translated text');
    Plugins::delHook($translate); Plugins::delHook($hook);
}
my $table = "$RealBin/../../tables/kRO/ZeroAmericas/recvpackets.txt";
if (open my $file, '<', $table) {
    my $contents = do { local $/; <$file> };
    like($contents, qr/^02F8\s+-1\s*$/m, 'NPC speech has variable framing');
} else { fail('ROza packet table exists'); }
done_testing();
