package Network::Receive::ROza;

use strict;
use base qw(Network::Receive::Zero);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new(@_);

	my %packets = (
		'009D' => [ 'item_exists',         'a4 V C v3 C2',           [qw(ID nameID identified x y amount subx suby)] ],
		'009E' => [ 'item_appeared',       'a4 v2 C v2 C2 v',        [qw(ID nameID type identified x y subx suby amount)] ],
		'02F8' => [ 'npc_chat',            'v a4 x28 Z*',            [qw(len ID message)] ],
		'02FB' => [ 'roza_staff_notice',   'v x32 Z*',               [qw(len message)] ],
		'02FC' => [ 'roza_megaphone',      'v x20 Z24 Z*',           [qw(len sender message)] ],
		'07FD' => [ 'special_item_obtain', 'v C V c/Z a*',           [qw(len type nameID holder etc)] ],
		'0860' => [ 'roza_unparsed' ],
		'0862' => [ 'roza_unparsed' ],
		'0863' => [ 'roza_unparsed' ],
		'0864' => [ 'roza_unparsed' ],
		'0866' => [ 'roza_unparsed' ],
		'0867' => [ 'roza_unparsed' ],
		'0868' => [ 'roza_unparsed' ],
		'0869' => [ 'roza_unparsed' ],
		'0ADD' => [ 'item_appeared',       'a4 V v C v2 C2 v C v',   [qw(ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0BC9' => [ 'roza_unparsed' ],
		'0BF2' => [ 'roza_unparsed' ],
		'0C05' => [ 'roza_unparsed' ],
		'0C08' => [ 'npc_talk_close',      'a4',                     [qw(ID)] ],
		'0C29' => [ 'item_appeared',       'v a4 V v C v2 C2 v C v', [qw(len ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0C80' => [ 'roza_unparsed' ],
	);

	$self->{packet_list}{$_} = $packets{$_} for keys %packets;

	return $self;
}

sub roza_megaphone {
	my ($self, $args) = @_;
	$self->system_chat($args);
}

sub roza_staff_notice {
	my ($self, $args) = @_;
	$self->system_chat($args);
}

sub roza_unparsed {
}

1;
