use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::Send;

{ package Local::Network; sub version { 1 } sub serverAlive { 1 } sub serverSend { $_[0]{sent}++; 1 } }
$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {sent => 0}, 'Local::Network';
my $sender = Network::Send->create($Globals::net, 'ROza');
isa_ok($sender, 'Network::Send::ROza');
ok(!$sender->sendToServer("\x01\x02"), 'unsupported generated action is rejected');
is($Globals::net->{sent}, 0, 'generated data is not sent through the normal sender');
done_testing();
