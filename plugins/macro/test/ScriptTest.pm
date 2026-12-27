package ScriptTest;

use strict;
use Test::More;
use Macro::Data;
use Macro::Script;

# Runs a macro and returns the commands it gives.
sub commands {
	my ($name) = @_;
	my @commands;
	my $script = Macro::Script->new($name, 1);
	for (1..100) {
		last if $script->finished;
		my $command = $script->next;
		return "error" if defined $script->error;
		push @commands, $command if defined $command && $command ne '';
		$script->ok if defined $command;
	}
	return join('; ', @commands);
}

sub start {
	%macro = (
		noCase => ['switch (3) {', 'case (== 1) log one', 'case (== 2) log two', '}', 'do end'],
		skipped => ['if (1 == 2) {', 'switch (1) {', 'case (== 1) {', 'do inner', '}', '}', 'do outer', '}', 'do end'],
		unclosed => ['switch (3) {', 'case (== 1) log one'],
		sub => ['do echo $.param1 $.param2'],
		times => ['call sub 2', 'do end'],
		params => ['call sub --"a b" c', 'do end'],
		timesParams => ['call sub 2 --"a b" c', 'do end'],
	);
	local $SIG{ALRM} = sub { die "the macro hangs\n" };
	my $check = sub {
		my ($name, $expected, $diagnostics) = @_;
		alarm 5;
		my $got = eval { commands($name) };
		alarm 0;
		is(defined $got ? $got : $@, $expected, $diagnostics);
	};

	$check->('noCase', 'end', 'switch without a fitting case and without else');
	$check->('skipped', 'end', 'switch inside of a false if');
	$check->('unclosed', 'error', 'block that is not closed');
	$check->('params', 'echo a b c; end', 'call with parameters');
	$check->('timesParams', 'echo a b c; echo a b c; end', 'call with times and parameters');
	delete @varStack{qw(.param1 .param2)};
	$check->('times', 'echo  ; echo  ; end', 'call with times');
}

1;
