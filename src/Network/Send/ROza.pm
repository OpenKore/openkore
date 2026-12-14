package Network::Send::ROza;

use strict;
use base qw(Network::Send::Zero);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new(@_);
	$self->{send_sell_buy_complete} = 1;
	return $self;
}

1;
