package Network::Send::ROza;

use strict;
use base qw(Network::Send::Zero);
use Globals qw($bytesSent $clientPacketHandler);
use Log qw(error);
use Scalar::Util qw(refaddr);

sub sendToServer {
	my ($self, $packet) = @_;
	my $net = $self->{net};
	return unless defined($packet) && length($packet) && $net && $net->version == 1 && $net->serverAlive;
	$net->serverSend($packet);
	$bytesSent += length($packet);
}

1;
