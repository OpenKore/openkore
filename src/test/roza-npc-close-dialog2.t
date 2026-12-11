use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Plugins;
use Network::Receive;
use ActorList;
{ package Local::PassiveNetwork; sub version { 0 } sub getState { 0 } }
$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {}, 'Local::PassiveNetwork';
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my $handler = $receiver->{packet_list}{'0C08'};
ok($handler, 'ROza recognizes close dialog 2');
if ($handler) {
    is($handler->[0], 'npc_talk_close', 'uses the same close behavior as 00B6');
    my $id = pack('V', 12345);
    my %args; @args{@{$handler->[2]}} = unpack("x2 $handler->[1]", pack('v a4', 0x0C08, $id));
    is($args{ID}, $id, 'extracts the four-byte NPC ID');
    for my $list (\$Globals::playersList, \$Globals::monstersList, \$Globals::npcsList, \$Globals::petsList, \$Globals::portalsList, \$Globals::slavesList, \$Globals::elementalsList) { $$list = ActorList->new('Actor') }
    $Globals::ai_v{npc_talk} = { ID => $id, talk => 'next' };
    $Globals::talk{ID} = $id;
    my @events;
    my $hook = Plugins::addHook('npc_talk_done', sub { push @events, { %{$_[1]} } });
    my $ok = eval { $receiver->parse(pack('v a4', 0x0C08, $id), $receiver); 1 };
    ok($ok, 'actual receiver handles close dialog 2') or diag($@);
    is($Globals::ai_v{npc_talk}{talk}, 'close', 'marks active NPC conversation as ready to close');
    is($events[0]{ID}, $id, 'notifies plugins with NPC ID');
    Plugins::delHook($hook);
}
my $table = "$RealBin/../../tables/kRO/ZeroAmericas/recvpackets.txt";
if (open my $fh, '<', $table) { my $data = do { local $/; <$fh> }; like($data, qr/^0C08\s+6\s*$/m, 'close dialog 2 has six-byte framing') }
else { fail('ROza packet table exists') }
done_testing();
