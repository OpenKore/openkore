#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package AutoSwitchTest;

use strict;
use warnings;
use Test::More;
use AI;
use ActorList;
use Actor::Monster;
use Actor::You;
use Globals;

sub start {
	note('Starting ' . __PACKAGE__);
	__PACKAGE__->new->run;
}

sub new {
	return bless {}, $_[0];
}

sub run {
	my ($self) = @_;

	$self->testConsecutiveAutoSwitchDistance;
	$self->testConsecutiveAutoSwitchUseWeapon;
	$self->testTransitionToBlockWithoutOverrides;
	$self->testTransitionToPartialBlock;
	$self->testUnsetAndEmptyOriginalValues;
	$self->testZeroOriginalValues;
}

sub _runWithContext {
	my ($self, $cfg, $fn) = @_;

	my $char = Actor::You->new;
	$char->{ID} = pack('V', 1);

	my $monstersList = ActorList->new('Actor::Monster');
	my %monsters;
	my @specs = (
		[ 100, 'Poring', 1002 ],
		[ 101, 'Lunatic', 1063 ],
		[ 102, 'Fabre', 1007 ],
		[ 103, 'Drops', 1113 ],
	);
	for my $spec (@specs) {
		my ($numId, $name, $nameID) = @$spec;
		my $id = pack('V', $numId);
		my $m = Actor::Monster->new;
		$m->{ID} = $id;
		$m->{name} = $name;
		$m->{nameID} = $nameID;
		$m->{pos} = { x => 5, y => 5 };
		$m->{pos_to} = { x => 5, y => 5 };
		$monstersList->add($m);
		$monsters{$id} = $m;
	}

	local %Actor::You::config = %$cfg;
	local %Actor::You::ai_v = ();
	local $Actor::You::char = $char;
	local %Actor::You::monsters = %monsters;
	local $Actor::monstersList = $monstersList;
	local $Actor::playersList = ActorList->new('Actor');
	local $Actor::npcsList = ActorList->new('Actor');
	local $Actor::petsList = ActorList->new('Actor');
	local $Actor::portalsList = ActorList->new('Actor');
	local $Actor::slavesList = ActorList->new('Actor');
	local $Actor::elementalsList = ActorList->new('Actor');
	local $Actor::accountID = '';
	local %Actor::timeout = (
		ai_attack_giveup => { timeout => 15 },
		ai_attack_unstuck => { timeout => 1.5 },
	);
	local @AI::ai_seq = ();
	local @AI::ai_seq_args = ();

	my $attack = sub {
		my ($targetID) = @_;
		@AI::ai_seq = ();
		@AI::ai_seq_args = ();
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, $_[0]; };
		$char->attack($targetID);
		is_deeply(\@warnings, [], 'no Perl warnings emitted during attack');
	};

	my %ids = (
		poring  => pack('V', 100),
		lunatic => pack('V', 101),
		fabre   => pack('V', 102),
		drops   => pack('V', 103),
	);

	$fn->($attack, \%ids);
}

sub testConsecutiveAutoSwitchDistance {
	my ($self) = @_;
	$self->_runWithContext({
		attackDistance => 1,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_1 => 'Lunatic',
		autoSwitch_1_distance => 9,
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		is($Actor::You::config{attackDistance}, 5, 'autoSwitch_0 sets attackDistance to 5');
		is($Actor::You::ai_v{attackDistance}, 1, 'ai_v saves original attackDistance 1');

		$attack->($ids->{lunatic});
		is($Actor::You::config{attackDistance}, 9, 'autoSwitch_1 sets attackDistance to 9');
		is($Actor::You::ai_v{attackDistance}, 1, 'ai_v preserves original attackDistance 1 across consecutive blocks');

		$attack->($ids->{drops});
		is($Actor::You::config{attackDistance}, 1, 'default attack restores original attackDistance 1');
		ok(!exists $Actor::You::ai_v{attackDistance}, 'ai_v attackDistance is deleted after restore');
	});
}

sub testConsecutiveAutoSwitchUseWeapon {
	my ($self) = @_;
	$self->_runWithContext({
		attackUseWeapon => 1,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_useWeapon => 0,
		autoSwitch_1 => 'Lunatic',
		autoSwitch_1_useWeapon => 1,
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		is($Actor::You::config{attackUseWeapon}, 0, 'autoSwitch_0 sets attackUseWeapon to 0');
		is($Actor::You::ai_v{attackUseWeapon}, 1, 'ai_v saves original attackUseWeapon 1');

		$attack->($ids->{lunatic});
		is($Actor::You::config{attackUseWeapon}, 1, 'autoSwitch_1 sets attackUseWeapon to 1');
		is($Actor::You::ai_v{attackUseWeapon}, 1, 'ai_v preserves original attackUseWeapon 1');

		$attack->($ids->{drops});
		is($Actor::You::config{attackUseWeapon}, 1, 'default attack leaves original attackUseWeapon 1');
		ok(!exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v attackUseWeapon is deleted after restore');
	});
}

sub testTransitionToBlockWithoutOverrides {
	my ($self) = @_;
	$self->_runWithContext({
		attackDistance => 1,
		attackUseWeapon => 1,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_0_useWeapon => 0,
		autoSwitch_1 => 'Lunatic',
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		is($Actor::You::config{attackDistance}, 5, 'autoSwitch_0 overrides attackDistance');
		is($Actor::You::config{attackUseWeapon}, 0, 'autoSwitch_0 overrides attackUseWeapon');

		$attack->($ids->{lunatic});
		is($Actor::You::config{attackDistance}, 1, 'autoSwitch_1 without _distance restores attackDistance to 1');
		is($Actor::You::config{attackUseWeapon}, 1, 'autoSwitch_1 without _useWeapon restores attackUseWeapon to 1');
		ok(!exists $Actor::You::ai_v{attackDistance}, 'ai_v attackDistance cleared on transition to block without _distance');
		ok(!exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v attackUseWeapon cleared on transition to block without _useWeapon');
	});
}

sub testTransitionToPartialBlock {
	my ($self) = @_;
	$self->_runWithContext({
		attackDistance => 1,
		attackUseWeapon => 1,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_0_useWeapon => 0,
		autoSwitch_1 => 'Lunatic',
		autoSwitch_1_distance => 7,
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		$attack->($ids->{lunatic});
		is($Actor::You::config{attackDistance}, 7, 'autoSwitch_1 applies its own _distance');
		is($Actor::You::ai_v{attackDistance}, 1, 'ai_v still remembers original attackDistance 1');
		is($Actor::You::config{attackUseWeapon}, 1, 'autoSwitch_1 omitting _useWeapon restores attackUseWeapon to 1');
		ok(!exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v attackUseWeapon deleted when omitted in autoSwitch_1');

		$attack->($ids->{drops});
		is($Actor::You::config{attackDistance}, 1, 'default block restores attackDistance 1');
		ok(!exists $Actor::You::ai_v{attackDistance}, 'ai_v attackDistance deleted after default restore');
	});
}

sub testUnsetAndEmptyOriginalValues {
	my ($self) = @_;

	# 1) undef original values
	$self->_runWithContext({
		attackDistance => undef,
		attackUseWeapon => undef,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_0_useWeapon => 1,
		autoSwitch_1 => 'Lunatic',
		autoSwitch_1_distance => 9,
		autoSwitch_1_useWeapon => 0,
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		ok(exists $Actor::You::ai_v{attackDistance}, 'ai_v tracks undef attackDistance via exists');
		ok(!defined $Actor::You::ai_v{attackDistance}, 'ai_v stores exact undef attackDistance');
		ok(exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v tracks undef attackUseWeapon via exists');
		ok(!defined $Actor::You::ai_v{attackUseWeapon}, 'ai_v stores exact undef attackUseWeapon');

		$attack->($ids->{lunatic});
		is($Actor::You::config{attackDistance}, 9, 'autoSwitch_1 overrides attackDistance to 9');
		ok(!defined $Actor::You::ai_v{attackDistance}, 'ai_v keeps undef attackDistance across consecutive blocks');
		is($Actor::You::config{attackUseWeapon}, 0, 'autoSwitch_1 overrides attackUseWeapon to 0');
		ok(!defined $Actor::You::ai_v{attackUseWeapon}, 'ai_v keeps undef attackUseWeapon across consecutive blocks');

		$attack->($ids->{drops});
		ok(exists $Actor::You::config{attackDistance} && !defined $Actor::You::config{attackDistance},
			'default block restores exact undef attackDistance instead of coercing to 0');
		ok(exists $Actor::You::config{attackUseWeapon} && !defined $Actor::You::config{attackUseWeapon},
			'default block restores exact undef attackUseWeapon instead of coercing to 0');
		ok(!exists $Actor::You::ai_v{attackDistance}, 'ai_v attackDistance deleted after restoring undef');
		ok(!exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v attackUseWeapon deleted after restoring undef');
	});

	# 2) empty string original values
	$self->_runWithContext({
		attackDistance => '',
		attackUseWeapon => '',
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_0_useWeapon => 1,
		autoSwitch_1 => 'Lunatic',
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		is($Actor::You::ai_v{attackDistance}, '', 'ai_v stores exact empty string attackDistance');
		is($Actor::You::ai_v{attackUseWeapon}, '', 'ai_v stores exact empty string attackUseWeapon');

		$attack->($ids->{lunatic});
		is($Actor::You::config{attackDistance}, '', 'transition to block without _distance restores empty string');
		is($Actor::You::config{attackUseWeapon}, '', 'transition to block without _useWeapon restores empty string');
	});
}

sub testZeroOriginalValues {
	my ($self) = @_;
	$self->_runWithContext({
		attackDistance => 0,
		attackUseWeapon => 0,
		autoSwitch_0 => 'Poring',
		autoSwitch_0_distance => 5,
		autoSwitch_0_useWeapon => 1,
		autoSwitch_1 => 'Lunatic',
		autoSwitch_1_distance => 9,
		autoSwitch_1_useWeapon => 0,
	}, sub {
		my ($attack, $ids) = @_;

		$attack->($ids->{poring});
		is($Actor::You::ai_v{attackDistance}, 0, 'ai_v preserves 0 attackDistance');
		is($Actor::You::ai_v{attackUseWeapon}, 0, 'ai_v preserves 0 attackUseWeapon');

		$attack->($ids->{lunatic});
		is($Actor::You::ai_v{attackDistance}, 0, 'ai_v keeps 0 attackDistance across blocks');
		is($Actor::You::ai_v{attackUseWeapon}, 0, 'ai_v keeps 0 attackUseWeapon across blocks');

		$attack->($ids->{drops});
		is($Actor::You::config{attackDistance}, 0, 'default block restores 0 attackDistance');
		is($Actor::You::config{attackUseWeapon}, 0, 'default block restores 0 attackUseWeapon');
		ok(!exists $Actor::You::ai_v{attackDistance}, 'ai_v attackDistance deleted');
		ok(!exists $Actor::You::ai_v{attackUseWeapon}, 'ai_v attackUseWeapon deleted');
	});
}

AutoSwitchTest->start();
Test::More::done_testing();
