package Network::Receive::ROza;

use strict;
use base qw(Network::Receive::Zero);
use Log qw(debug error message);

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
		'0ADD' => [ 'item_appeared',       'a4 V v C v2 C2 v C v',   [qw(ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0BA6' => [ 'npc_talk',            'v a4 Z*',                [qw(len ID msg)] ],
		'0BA7' => [ 'npc_talk_responses' ],
		'0BC7' => [ 'roza_macro_check_result', 'V',                  [qw(result)] ],
		'0C08' => [ 'npc_talk_close',      'a4',                     [qw(ID)] ],
		'0C29' => [ 'item_appeared',       'v a4 V v C v2 C2 v C v', [qw(len ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0C40' => [ 'roza_auto_hunt',      'x12 C2 x3',              [qw(flag value)] ],
		'0C42' => [ 'roza_auto_hunt',      'x12 C2 x3',              [qw(flag value)] ],
	);

	my @roza_unparsed = qw(02F9 0AC8 0BC9 0BF2 0C05 0C80);

	$self->{packet_list}{$_} = $packets{$_} for keys %packets;
	$self->{packet_list}{$_} = [ 'roza_unparsed' ] for @roza_unparsed;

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

sub roza_auto_hunt {
	my ($self, $args) = @_;
	debug "Auto-hunt state: flag $args->{flag}, value $args->{value}\n", 'parseMsg', 2;
}

sub roza_macro_check_result {
	my ($self, $args) = @_;
	if ($args->{result} == 2) {
		message "The server's macro check was passed.\n", 'connection';
	} elsif ($args->{result} == 1) {
		error "The server's macro check failed: wrong answer. The server will close the session.\n", 'connection';
	} else {
		error "The server's macro check timed out. The server will close the session.\n", 'connection';
	}
}

sub roza_unparsed {
}

1;
