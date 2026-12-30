#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package AreaSpellReceiveTest;

use strict;
use Test::More;
use Misc;
use Globals qw(%spells @spellsID);
use Network::Receive;
use Plugins;

sub start {
	my $receiver = Network::Receive->create(undef, 0);
	my $captured = pack('H*', 'ca092a00' . '3500000080841e009800bb0086000000010105' .
		'3600000080841e009900bb0086000000010105');
	my @units = map { [unpack('a4 a4 v2 V C3', substr($captured, $_, 19))] } (4, 23);
	my @fields = qw(ID sourceID x y type range isVisible lvl);
	my %savedSpells = %spells;
	my @savedIds = @spellsID;

	no warnings 'redefine';
	local *Network::Receive::getActorName = sub { 'test caster' };
	for my $opcode (0x09ca, 0x099f) {
		my $hasLevel = $opcode == 0x09ca;
		my $lastField = $hasLevel ? 7 : 6;
		my @records = map {
			pack($hasLevel ? 'a4 a4 v2 V C3' : 'a4 a4 v2 V C2', @$_[0 .. $lastField])
		} @units;
		my @expected = map {
			my %event;
			@event{@fields[0 .. $lastField]} = @$_[0 .. $lastField];
			\%event;
		} @units;
		my $cases = sprintf('%04X', $opcode);
		subtest $cases => sub {
			observe($receiver, $hasLevel ? $captured : frame($opcode, @records), \@expected, 'two records');
			observe($receiver, frame($opcode, $records[0]), [$expected[0]], 'one record');
			observe($receiver, frame($opcode), [], 'empty batch');
			done_testing();
		};
	}
	%spells = %savedSpells;
	@spellsID = @savedIds;
}

sub frame {
	my ($opcode, @records) = @_;
	my $body = join '', @records;
	return pack('v v a*', $opcode, 4 + length($body), $body);
}

sub observe {
	my ($receiver, $wire, $expected, $case) = @_;
	%spells = ();
	@spellsID = ();
	my (@events, @countAtEvent);
	my $hook = Plugins::addHook('packet_areaSpell', sub {
		push @events, { %{ $_[1] } };
		push @countAtEvent, scalar keys %spells;
	});
	$receiver->parse($wire, $receiver);
	Plugins::delHook($hook);

	is_deeply(\@events, $expected, "$case notifies once per record in packet order");
	is(scalar keys %spells, scalar @$expected, "$case registers every unit");
	is(scalar(grep { $_ != @$expected } @countAtEvent), 0, "$case presents the full registry to listeners");
	for my $event (@$expected) {
		my $unit = $spells{$event->{ID}};
		is_deeply($unit->{pos}, { x => $event->{x}, y => $event->{y} }, "$case preserves coordinates");
		is($unit->{lvl}, $event->{lvl}, "$case preserves the optional skill level");
	}
}

AreaSpellReceiveTest->start();
Test::More::done_testing();
