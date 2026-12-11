use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::Send;

{
    package Local::Network;
    sub version { $_[0]{version} }
    sub serverAlive { $_[0]{alive} }
    sub serverSend { push @{$_[0]{sent}}, $_[1]; return 1 }
}
{
    package Local::LegacySender;
    our @ISA = ('Network::Send');
    sub sendToServer { push @{$_[0]{sent}}, $_[1] }
}

my $net = bless {version => 1, alive => 1, sent => []}, 'Local::Network';
$Globals::masterServer = {serverType => 'ROza'};
my $sender = Network::Send->create($net, 'ROza');
my $packet = pack('C*', 1, 2, 3, 0, 255);
my $before = $Globals::bytesSent;
$sender->sendToServer($packet);
is(scalar @{$net->{sent}}, 0, 'generated sends remain blocked');
if ($sender->can('forwardClientPacket')) {
    $sender->forwardClientPacket($packet);
    is_deeply($net->{sent}, [$packet], 'XKore 1 forwards the client frame unchanged');
    is($Globals::bytesSent, $before + length($packet), 'forwarded bytes are counted once');
    $net->{alive} = 0;
    $sender->forwardClientPacket($packet);
    is(scalar @{$net->{sent}}, 1, 'disconnected client data is not sent');
    $net->{alive} = 1;
    $net->{version} = 2;
    $sender->forwardClientPacket($packet);
    is(scalar @{$net->{sent}}, 1, 'untested XKore modes do not use ROza forwarding');
    $net->{version} = 3;
    $sender->forwardClientPacket($packet);
    is(scalar @{$net->{sent}}, 1, 'XKore 3 does not use ROza forwarding');
    $net->{version} = 1;
    $sender->forwardClientPacket('');
    $sender->forwardClientPacket(undef);
    is(scalar @{$net->{sent}}, 1, 'empty or absent frames are not sent');
    is($Globals::bytesSent, $before + length($packet), 'rejected frames do not change the byte count');
} else {
    fail('client forwarding method exists');
}
my $legacy = bless {sent => []}, 'Local::LegacySender';
if ($legacy->can('forwardClientPacket')) {
    $legacy->forwardClientPacket($packet);
    is_deeply($legacy->{sent}, [$packet], 'other senders retain their original send method');
} else {
    fail('default client forwarding method exists');
}
done_testing();
