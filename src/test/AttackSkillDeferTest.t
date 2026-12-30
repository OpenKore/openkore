#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package AttackSkillDeferTest;

use strict;
use FindBin qw($RealBin);
use Test::More;
use AI::Attack;
use Actor::Monster;
use Actor::You;
use Globals;
use Plugins;
use Scalar::Util qw(refaddr);
use Skill;
use Time::HiRes qw(time);

our $weaponHits;

sub start {
	Skill::StaticInfo::parseSkillsDatabase_id2handle("$RealBin/SKILL_id_handle.txt");
	Skill::StaticInfo::parseSkillsDatabase_handle2name("$RealBin/skillnametable.txt");
	Skill::DynamicInfo::add(5, 'SM_BASH', 10, 10, 8, Skill::TARGET_ENEMY(), Skill::OWNER_CHAR());
	Skill::DynamicInfo::add(34, 'AL_BLESSING', 10, 10, 8, Skill::TARGET_SELF(), Skill::OWNER_CHAR());

	my $normal = runCase();
	is_deeply($normal->{casts}, ['attackSkillSlot_0'], 'an ordinary eligible skill is still used');
	my $allowed = runCase(defer => sub { 0 });
	is_deeply($allowed->{casts}, ['attackSkillSlot_0'], 'a listener can leave the skill available');
	ok(!Plugins::hasHook('AI::Attack::shouldDeferSkill'), 'the listener is removed after the test');
	my $multiple = runCase(defer => sub { 1 }, secondListener => 1);
	is_deeply($multiple->{secondEvents}, ['attackSkillSlot_0'], 'multiple listeners receive the same eligible slot');
	is_deeply($multiple->{casts}, [], 'a listener can defer while another observes');
	ok(!Plugins::hasHook('AI::Attack::shouldDeferSkill'), 'all listeners are removed');

	my $delayed = runCase(defer => sub { 1 }, fallback => 1);
	is_deeply($delayed->{events}, ['attackSkillSlot_0'], 'the eligible skill reaches the hook');
	is_deeply($delayed->{casts}, [], 'a deferred skill is not sent');
	is($delayed->{dropped}, 0, 'an expired no-method timeout does not drop the deferred target');
	ok(!defined $delayed->{args}{ai_attack_failed_give_up}{time}, 'the no-method timer is cleared');
	is($delayed->{kites}, 0, 'a deferred skill does not trigger the no-method kite fallback');

	my $released = runCase(defer => sub { $_[1] == 1 }, repeat => 1);
	is_deeply($released->{casts}, ['attackSkillSlot_0'], 'the same target is attacked after deferral ends');
	is($released->{dropped}, 0, 'releasing deferral keeps the target');

	my $alternative = runCase(defer => sub { $_[0] eq 'attackSkillSlot_0' },
		config => { attackSkillSlot_1 => 'AL_BLESSING', attackSkillSlot_1_lvl => 1,
			attackSkillSlot_1_dist => 8, attackSkillSlot_1_maxDist => 8 });
	is_deeply($alternative->{casts}, ['attackSkillSlot_1'], 'another eligible skill remains available');

	my $mismatch = runCase(defer => sub { 1 }, config => { attackSkillSlot_0_monsters => '9999' });
	is_deeply($mismatch->{events}, [], 'the hook does not receive a skill for another monster');
	is($mismatch->{dropped}, 1, 'a genuinely missing method keeps the normal timeout');

	my $limited = runCase(defer => sub { 1 }, config => { attackSkillSlot_0_maxAttempts => 1 },
		args => { attackSkillSlot_attempts => { 0 => 1 } });
	is_deeply($limited->{events}, [], 'the hook does not receive an exhausted skill slot');
	is($limited->{dropped}, 1, 'an exhausted slot does not preserve the target');
	my $uses = runCase(defer => sub { 1 }, config => { attackSkillSlot_0_maxUses => 1 }, uses => 1);
	is_deeply($uses->{events}, [], 'the hook does not receive a slot past its use limit');
	is($uses->{dropped}, 1, 'a slot past its use limit does not preserve the target');
	for my $condition (qw(selfCondition targetCondition)) {
		my $blocked = runCase(defer => sub { 1 }, $condition => 0);
		is_deeply($blocked->{events}, [], "$condition failure is not offered to the hook");
		is($blocked->{dropped}, 1, "$condition failure retains the normal timeout");
	}

	my $cooldown = runCase(defer => sub { 1 }, cooldown => 1);
	is_deeply($cooldown->{events}, ['attackSkillSlot_0'], 'an otherwise eligible cooldown slot can be deferred');
	is($cooldown->{dropped}, 0, 'deferring a cooldown slot keeps the target');
	my $cooldownNormal = runCase(cooldown => 1);
	is_deeply($cooldownNormal->{casts}, ['attackSkillSlot_0'], 'a cooldown slot keeps its normal fallback without deferral');
	my $weapon = runCase(defer => sub { 1 }, config => { attackUseWeapon => 1 }, weapon => 1);
	is($weapon->{weaponHits}, 1, 'a weapon fallback remains available after deferring a skill');
	my $missing = runCase(defer => sub { 1 }, fallback => 1, kite => 1,
		config => { attackSkillSlot_0_monsters => '9999' });
	is($missing->{kites}, 1, 'a genuine missing method keeps the configured kite fallback');

	my $retreat = runCase(defer => sub { 1 }, config => { runFromTarget => 1, runFromTarget_dist => 5 }, kite => 1);
	is($retreat->{kites}, 1, 'an explicitly configured retreat remains available');

	my $combo = runCase(defer => sub { 1 }, combo => 1, config => { attackSkillSlot_0 => undef });
	is_deeply($combo->{events}, ['attackComboSlot_0'], 'an eligible combo reaches the same hook');
	is($combo->{char}{last_skill_used}, 5, 'deferring a combo retains its opener');
	ok($combo->{char}{combo_state}, 'deferring a combo does not consume the combo window');
	is($combo->{args}{attackComboSlot_uses}{0} || 0, 0, 'deferring a combo does not spend a use');
	is($combo->{dropped}, 0, 'a deferred combo retains its target');
	my $expired = runCase(defer => sub { 1 }, combo => 1, expired => 1,
		config => { attackSkillSlot_0 => undef });
	is_deeply($expired->{events}, [], 'an expired combo is not offered to the hook');
	is($expired->{dropped}, 1, 'an expired combo does not preserve the target');
	my $wrongTarget = runCase(defer => sub { 1 }, combo => 1, wrongComboTarget => 1,
		config => { attackSkillSlot_0 => undef, attackComboSlot_0_isSelfSkill => 1 });
	is_deeply($wrongTarget->{events}, [], 'a self combo for another target is not offered to the hook');

	my $comboAlternative = runCase(defer => sub { $_[0] eq 'attackComboSlot_0' }, combo => 1);
	is_deeply($comboAlternative->{casts}, ['attackSkillSlot_0'], 'a regular attack can follow a deferred combo');
}

sub runCase {
	my (%options) = @_;
	my $target = Actor::Monster->new;
	$target->{ID} = pack('V', 42);
	$target->{name} = 'Test Monster';
	$target->{nameID} = 1048;
	$target->{pos} = $target->{pos_to} = { x => 6, y => 9 };
	$target->{$_} = 0 for qw(dmgToYou missedYou castOnToYou dmgFromYou missedFromYou dmgTo time_move);
	$target->{skillUses}{SM_BASH} = $options{uses} if $options{uses};
	my $char = Actor::You->new;
	$char->{pos} = $char->{pos_to} = { x => 5, y => 9 };
	$char->{last_skill_time} = 0;
	my %combo;
	if ($options{combo}) {
		$char->{last_skill_used} = 5;
		$char->{combo_state} = { source_skill => 5, target_id => $options{wrongComboTarget} ? pack('V', 43) : $target->{ID},
			delay => 1, expires_at => time + ($options{expired} ? -1 : 15) };
		%combo = (attackComboSlot_0 => 'SM_BASH', attackComboSlot_0_afterSkill => 'SM_BASH',
			attackComboSlot_0_autoCombo => 1, attackComboSlot_0_lvl => 1,
			attackComboSlot_0_dist => 8, attackComboSlot_0_maxDist => 8);
	}
	my $args = { ID => $target->{ID}, unstuck => { timeout => 999, last_hit_time => time },
		ai_attack_failed_give_up => { time => time - 7, timeout => 6 }, %{ $options{args} || {} } };
	my (@events, @secondEvents, @casts);
	my ($dropped, $kites) = (0, 0);
	local $weaponHits = 0;
	local $AI::Attack::char = $char;
	local $AI::Attack::messageSender = bless {}, 'AttackSkillDeferTest::Sender';
	local %AI::Attack::config = (attackUseWeapon => 0, attackSkillSlot_0 => 'SM_BASH',
		attackSkillSlot_0_lvl => 1, attackSkillSlot_0_dist => 8, attackSkillSlot_0_maxDist => 8,
		attackDistance => 1, attackMaxDistance => 1, clientSight => 14, %combo,
		runFromTarget_noAttackMethodFallback => $options{fallback} || 0,
		runFromTarget_noAttackMethodFallback_minStep => 5, %{ $options{config} || {} });
	local %AI::Attack::timeout;
	no warnings 'redefine';
	local *AI::args = sub { $args };
	local *AI::action = sub { 'attack' };
	local *Actor::get = sub { $target };
	local *AI::Attack::calcPosFromPathfinding = sub { $_[1]{pos_to} };
	local *AI::Attack::checkSelfCondition = sub { exists $options{selfCondition} ? $options{selfCondition} : 1 };
	local *AI::Attack::checkMonsterCondition = sub { exists $options{targetCondition} ? $options{targetCondition} : 1 };
	local *Misc::skillOnCooldown = sub { $options{cooldown} || 0 };
	local *Actor::Item::scanConfigAndCheck = sub { 0 };
	local *AI::Attack::canAttack = sub { 1 };
	local *AI::Attack::timeOut = sub {
		return 1 if $options{weapon} && !defined $_[0];
		return ref $_[0] eq 'HASH' && $_[0]{time} && $_[0]{timeout} && time - $_[0]{time} >= $_[0]{timeout};
	};
	local *AI::Attack::find_kite_position = sub { ++$kites; return $options{kite} || 0 };
	local *AI::Attack::giveUp = sub { ++$dropped };
	local *AI::Attack::ai_setSuspend = sub {};
	local *AI::Attack::ai_skillUse2 = sub { push @casts, $_[5] || 'combo' };
	my ($hook, $secondHook);
	if ($options{defer}) {
		$hook = Plugins::addHook('AI::Attack::shouldDeferSkill', sub {
			my $event = $_[1];
			push @events, $event->{prefix};
			is(refaddr($event->{target}), refaddr($target), 'the hook receives the attack target');
			is(refaddr($event->{actor}), refaddr($char), 'the hook receives the acting character');
			$event->{defer} = $options{defer}->($event->{prefix}, scalar @events);
		});
	}
	if ($options{secondListener}) {
		$secondHook = Plugins::addHook('AI::Attack::shouldDeferSkill', sub { push @secondEvents, $_[1]{prefix} });
	}
	AI::Attack::main();
	AI::Attack::main() if $options{repeat};
	Plugins::delHook($hook) if $hook;
	Plugins::delHook($secondHook) if $secondHook;
	return { args => $args, char => $char, events => \@events, secondEvents => \@secondEvents, casts => \@casts, dropped => $dropped,
		kites => $kites, weaponHits => $weaponHits };
}

package AttackSkillDeferTest::Sender;
sub sendAction { ++$AttackSkillDeferTest::weaponHits }

AttackSkillDeferTest->start();
Test::More::done_testing();
