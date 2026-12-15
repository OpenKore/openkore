package Network::Receive::ROza;

use strict;
use base qw(Network::Receive::Zero);
use Globals qw(%ai_v);
use Log qw(debug error message);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new(@_);

	my %packets = (
		'009D' => [ 'item_exists',         'a4 V C v3 C2',           [qw(ID nameID identified x y amount subx suby)] ],
		'009E' => [ 'item_appeared',       'a4 v2 C v2 C2 v',        [qw(ID nameID type identified x y subx suby amount)] ],
		'01C8' => [ 'item_used',           'a2 V a4 v C',            [qw(ID itemID actorID remaining success)] ],
		'02F8' => [ 'npc_chat',            'v a4 x28 Z*',            [qw(len ID message)] ],
		'02FB' => [ 'roza_staff_notice',   'v x32 Z*',               [qw(len message)] ],
		'02FC' => [ 'roza_megaphone',      'v x20 Z24 Z*',           [qw(len sender message)] ],
		'07FD' => [ 'special_item_obtain', 'v C V c/Z a*',           [qw(len type nameID holder etc)] ],
		'0AC8' => [ 'roza_clear_swap_equip_list' ],
		'0ADD' => [ 'item_appeared',       'a4 V v C v2 C2 v C v',   [qw(ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0BA6' => [ 'npc_talk',            'v a4 Z*',                [qw(len ID msg)] ],
		'0BA7' => [ 'npc_talk_responses', 'v a4 Z*',                 [qw(len ID msg)] ],
		'0BA9' => [ 'roza_npc_monolog',    'v a4 Z*',                [qw(len ID msg)] ],
		'0BC7' => [ 'roza_macro_check_result', 'V',                  [qw(result)] ],
		'0BC9' => [ 'roza_config_notify',  'C4 V',                   [qw(type flag value option remaining)] ],
		'0BF2' => [ 'roza_runeset_current', 'C v V v2',              [qw(result slot runeID requestID requestType)] ],
		'0C05' => [ 'roza_character_slots', 'v C6 a*',               [qw(len normal restricted premium billing producible valid extension)] ],
		'0C08' => [ 'npc_talk_close',      'a4',                     [qw(ID)] ],
		'0C29' => [ 'item_appeared',       'v a4 V v C v2 C2 v C v', [qw(len ID nameID type identified x y subx suby amount show_effect effect_type)] ],
		'0C40' => [ 'roza_auto_hunt',      'x12 C2 x3',              [qw(flag value)] ],
		'0C42' => [ 'roza_auto_hunt',      'x12 C2 x3',              [qw(flag value)] ],
		'0C80' => [ 'roza_login_account_data', 'a4 a*',              [qw(accountID data)] ],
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

sub roza_auto_hunt {
	my ($self, $args) = @_;
	debug "Auto-hunt state: flag $args->{flag}, value $args->{value}\n", 'parseMsg', 2;
}

sub roza_clear_swap_equip_list {
	my ($self, $args) = @_;
	debug "Clear swap equip list\n", 'parseMsg', 2;
}

sub roza_npc_monolog {
	my ($self, $args) = @_;
	debug "NPC monolog: $args->{msg}\n", 'parseMsg', 2;
}

sub roza_config_notify {
	my ($self, $args) = @_;
	debug "Config notify: type $args->{type}, flag $args->{flag}, value $args->{value}, option $args->{option}, remaining $args->{remaining}\n", 'parseMsg', 2;
}

sub roza_runeset_current {
	my ($self, $args) = @_;
	debug "Runeset current: result $args->{result}, slot $args->{slot}, runeID $args->{runeID}\n", 'parseMsg', 2;
}

sub roza_character_slots {
	my ($self, $args) = @_;
	debug "Character slots: normal $args->{normal}, restricted $args->{restricted}, premium $args->{premium}, billing $args->{billing}, producible $args->{producible}, valid $args->{valid}\n", 'parseMsg', 2;
}

sub roza_login_account_data {
	my ($self, $args) = @_;
	debug "Login account data received (" . length($args->{data}) . " bytes)\n", 'parseMsg', 2;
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

sub npc_talk_close {
	my ($self, $args) = @_;
	return if exists $ai_v{'npc_talk'} && defined $ai_v{'npc_talk'}
		&& exists $ai_v{'npc_talk'}{'talk'}
		&& ($ai_v{'npc_talk'}{'talk'} eq 'store' || $ai_v{'npc_talk'}{'talk'} eq 'sell');
	$self->SUPER::npc_talk_close($args);
}

1;
