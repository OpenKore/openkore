package Network::Receive::ROza;

use strict;
use base qw(Network::Receive::Zero);
use Globals qw($field $char %ai_v);
use Log qw(warning);
use Scalar::Util qw(blessed);
use bytes ();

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

sub parse_roza_megaphone {
	my ($self, $args) = @_;
	my $raw = $args->{RAW_MSG};
	unless (defined($raw) && bytes::length($raw) >= 49 && defined($args->{len})
		&& $args->{len} == bytes::length($raw) && substr($raw, -1) eq "\0") {
		$args->{return} = 1;
		warning "Ignoring invalid ROza Megaphone packet.\n", 'connection';
	}
}

sub roza_megaphone {
	my ($self, $args) = @_;
	$self->system_chat($args);
}

sub parse_roza_staff_notice {
	my ($self, $args) = @_;
	my $raw = $args->{RAW_MSG};
	unless (defined($raw) && bytes::length($raw) >= 37 && defined($args->{len})
		&& $args->{len} == bytes::length($raw)) {
		$args->{return} = 1;
		warning "Ignoring invalid ROza staff notice.\n", 'connection';
	}
}

sub roza_staff_notice {
	my ($self, $args) = @_;
	$self->system_chat($args);
}

sub roza_unparsed {
}

sub parse_item_appeared {
	my ($self, $args) = @_;
	return unless $args->{switch} eq '0C29';
	my $valid = defined($args->{RAW_MSG}) && bytes::length($args->{RAW_MSG}) == 26
		&& defined($args->{RAW_MSG_SIZE}) && $args->{RAW_MSG_SIZE} == 26
		&& defined($args->{len}) && $args->{len} == 26
		&& defined($args->{ID}) && bytes::length($args->{ID}) == 4 && $args->{ID} ne "\0" x 4
		&& $args->{nameID} && $args->{amount} && defined($args->{x}) && defined($args->{y});
	$valid = 0 if $valid && blessed($field) && $field->can('isOffMap') && $field->isOffMap($args->{x}, $args->{y});
	unless ($valid) {
		$args->{return} = 1;
		warning "Ignoring unsupported or invalid ROza ground item packet.\n", 'connection';
	}
}

sub _known_inventory_item {
	my ($args) = @_;
	return unless $char && ref($args) eq 'HASH' && defined $args->{ID};
	my $item = $char->inventory->getByID($args->{ID});
	return blessed($item) && $item->isa('Actor::Item') ? $item : undef;
}

sub equip_item {
	my ($self, $args) = @_;
	unless (_known_inventory_item($args)) {
		warning "Cannot update equipment: item is absent from the OpenKore inventory.\n", 'inventory';
		$ai_v{temp}{waitForEquip}-- if $ai_v{temp}{waitForEquip};
		return;
	}
	return $self->SUPER::equip_item($args);
}

sub unequip_item {
	my ($self, $args) = @_;
	unless (_known_inventory_item($args)) {
		warning "Cannot update equipment: item is absent from the OpenKore inventory.\n", 'inventory';
		return;
	}
	return $self->SUPER::unequip_item($args);
}

1;
