use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;
use Network::XKore;

{
    package Local::Tokenizer;
    sub new { bless {pending => []}, shift }
    sub add { push @{$_[0]{pending}}, $_[1] }
    sub readNext { shift @{$_[0]{pending}} }
    sub slicePacket { $_[1] }
    sub clear { $_[0]{pending} = [] }
}
{
    package Local::Sender;
    sub new { bless {encryption => {crypt_key_3 => 0}, forwarded => [], generated => []}, shift }
    sub process { my ($self, $tokenizer) = @_; my @messages; while (defined(my $m = $tokenizer->readNext())) { push @messages, $m } return @messages }
    sub forwardClientPacket { push @{$_[0]{forwarded}}, $_[1] }
    sub sendToServer { push @{$_[0]{generated}}, $_[1] }
}

my $packet = pack('C*', 1, 2, 3, 0, 255);
for my $stream (0, 1) {
    $Globals::config{XKore_clientStream} = $stream;
    $Globals::messageSender = Local::Sender->new;
    my $net = bless {tokenizer => Local::Tokenizer->new}, 'Network::XKore';
    $net->onClientData($packet);
    is_deeply($Globals::messageSender->{forwarded}, [$packet], "client packet uses forwarding in stream mode $stream");
    is_deeply($Globals::messageSender->{generated}, [], "client packet does not use generated-send path in stream mode $stream");
}
done_testing();
