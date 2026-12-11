use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::Receive;
use Network::Send;
use Network::Send::ROza;
{ package Local::Network; sub version { 0 } sub getState { 0 } sub serverAlive { 1 } sub serverSend { $_[0]{sent}++; 1 } }
my $net = bless {sent => 0}, 'Local::Network';
for my $profile (qw(Zero ROla)) {
    $Globals::masterServer = {serverType => $profile};
    my $receive = Network::Receive->create($net, $profile);
    my $send = Network::Send->create($net, $profile);
    isnt($receive->{packet_list}{'02FC'}[0] || '', 'roza_megaphone', "$profile does not use the ROza Megaphone handler");
    isnt($receive->{packet_list}{'0863'}[0] || '', 'roza_control', "$profile does not use the ROza control handler");
    isnt($send->can('sendToServer'), Network::Send::ROza->can('sendToServer'), "$profile does not use the ROza send restriction");
}
done_testing();
