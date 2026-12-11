use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::Receive;
use Actor::You;
use ActorList;
use AI;

{
    package Local::PassiveNetwork;
    sub version { 0 }
    sub getState { 0 }
}

$Globals::masterServer = {serverType => 'ROza', itemListType => 1};
$Globals::net = bless {}, 'Local::PassiveNetwork';
$Globals::char = Actor::You->new();
$Globals::itemsList = ActorList->new('Actor::Item');
$Globals::items_lut{2301} = 'Cotton Shirt';
AI::state(AI::OFF());
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my $id = pack('V', 0x12345678);
my $frame = pack('v v a4 V v C v2 C2 v C v', 0x0C29, 26,
    $id, 2301, 4, 1, 339, 209, 9, 12, 1, 0, 0);
my $parsed = eval { $receiver->parse($frame, $receiver); 1 };
ok($parsed, 'ground-item frame reaches the real receiver without crashing') or diag($@);
my $item = $Globals::itemsList->getByID($id);
ok($item, 'ground item is added to the actor list');
SKIP: {
    skip 'item was not created', 4 unless $item;
    is($item->{nameID}, 2301, 'item type is preserved');
    is($item->{name}, 'Cotton Shirt', 'item name is resolved through OpenKore tables');
    is($item->{amount}, 1, 'item amount is preserved');
    is_deeply($item->{pos}, {x => 339, y => 209}, 'ground coordinates are preserved');
}

my $bad_id = pack('V', 0x87654321);
my $bad = pack('v v a4 V v C v2 C2 v C v', 0x0C29, 26,
    $bad_id, 2301, 4, 1, 339, 209, 9, 12, 0, 0, 0);
eval { $receiver->parse($bad, $receiver); 1 } or diag($@);
ok(!$Globals::itemsList->getByID($bad_id), 'invalid zero-amount item is not added');
done_testing();
