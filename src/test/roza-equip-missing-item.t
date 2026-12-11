use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Actor::You;
use Actor::Item;
use Network::Receive::ROza;

$Globals::char = Actor::You->new();
my $receiver = bless {}, 'Network::Receive::ROza';
my $id = pack('v', 42);
my $args = { ID => $id, type => 2, success => 0, switch => '0999' };

my $completed = eval { $receiver->equip_item($args); 1 };
ok($completed, 'unknown item equip acknowledgment does not crash');
ok(!exists $Globals::char->{equipment}{rightHand}, 'unknown item never creates a fake equipped actor');

my $item = Actor::Item->new();
$item->{ID} = $id;
$item->{name} = 'Fixture sword';
$item->{type_equip} = 2;
$Globals::char->inventory->add($item);
$completed = eval { $receiver->equip_item($args); 1 };
ok($completed, 'known item can still be equipped');
is($Globals::char->{equipment}{rightHand}, $item, 'known item remains the real equipped actor');

my $unknown = { ID => pack('v', 43), type => 2, success => 0, switch => '099A' };
$completed = eval { $receiver->unequip_item($unknown); 1 };
ok($completed, 'unknown item unequip acknowledgment does not crash');
is($Globals::char->{equipment}{rightHand}, $item, 'unknown unequip preserves the existing known item');
done_testing();
