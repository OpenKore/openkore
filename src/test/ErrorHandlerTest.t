#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package ErrorHandlerTest;

use strict;
use warnings;

use Cwd qw(abs_path getcwd);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

our $PREV_DIE;
BEGIN { $PREV_DIE = $SIG{__DIE__}; }

use ErrorHandler;
$SIG{__DIE__} = $PREV_DIE;
use Globals;
use Settings;

{
	package ErrorHandlerTest::MockInterface;

	sub new {
		my ($class) = @_;
		return bless { errors => [] }, $class;
	}

	sub errorDialog {
		my ($self, $msg) = @_;
		push @{ $self->{errors} }, $msg;
	}
}

{
	package ErrorHandlerTest::DirGuard;

	sub new {
		my ($class, $dir) = @_;
		return bless { dir => $dir }, $class;
	}

	sub DESTROY {
		my ($self) = @_;
		chdir $self->{dir} if defined $self->{dir};
	}
}

sub _slurp {
	my ($path) = @_;
	open my $fh, '<:utf8', $path or die "Failed to open $path: $!";
	local $/;
	my $content = <$fh>;
	close $fh;
	return $content;
}

sub _inner_crash {
	ErrorHandler::errorHandler("simulated crash\n");
}

sub _run_under_simulated_par {
	my ($tempdir, $code_body) = @_;
	my $script = File::Spec->catfile($tempdir, 'par_member.pl');
	open my $fh, '>:utf8', $script or die "Failed to write $script: $!";
	print {$fh} $code_body;
	close $fh;

	package PAR;
	return do $script;
}

sub start {
	my $orig_cwd = getcwd();

	# Isolate shared globals leaked by earlier test modules (e.g. TeleportFallbackTest).
	# Exporter aliases scalar refs (*ErrorHandler::net = \$Globals::net), so localize
	# ErrorHandler's imported symbols as well as Globals'.
	local $ErrorHandler::net;
	local $ErrorHandler::bus;
	local $Globals::net;
	local $Globals::bus;
	local @Globals::ai_seq;
	local $Globals::conState;
	local @Plugins::plugins;

	# 1. Non-PAR eval vs top-level (must not be wrapped in subtest/eval so $^S == 0).
	{
		my $tempdir = tempdir(CLEANUP => 1);
		my $guard = ErrorHandlerTest::DirGuard->new($orig_cwd);
		chdir $tempdir or die "Failed to chdir to $tempdir: $!";

		local %ENV = %ENV;
		delete $ENV{PAR_PROGNAME};
		local $ErrorHandler::handled;
		my $iface = ErrorHandlerTest::MockInterface->new();
		local $Globals::interface = $iface;

		eval {
			ErrorHandler::errorHandler("caught in eval\n");
		};
		ok(!-e File::Spec->catfile($tempdir, 'errors.txt'), 'non-PAR: ignores die inside eval');
		is(scalar @{ $iface->{errors} }, 0, 'non-PAR: does not show errorDialog inside eval');
		ok(!$ErrorHandler::handled, 'non-PAR: does not mark handled inside eval');

		ErrorHandler::errorHandler("top-level crash\n");
		ok(-e File::Spec->catfile($tempdir, 'errors.txt'), 'non-PAR: writes errors.txt at top level');
		is(scalar @{ $iface->{errors} }, 1, 'non-PAR: shows errorDialog once at top level');
		ok($ErrorHandler::handled, 'non-PAR: marks handled after top-level error');
	}

	# 2. Simulated PAR do 'main' stack.
	{
		my $tempdir = tempdir(CLEANUP => 1);
		my $guard = ErrorHandlerTest::DirGuard->new($orig_cwd);
		chdir $tempdir or die "Failed to chdir to $tempdir: $!";

		local %ENV = %ENV;
		$ENV{PAR_PROGNAME} = 'C:\\bots\\wxstart.exe';
		local $ErrorHandler::handled;
		my $iface = ErrorHandlerTest::MockInterface->new();
		local $Globals::interface = $iface;

		_run_under_simulated_par($tempdir, <<'END_PAR');
package ErrorHandlerTest;
eval {
	ErrorHandler::errorHandler("caught inside PAR eval\n");
};
1;
END_PAR
		ok(!-e File::Spec->catfile($tempdir, 'errors.txt'), 'PAR: ignores inner eval');
		is(scalar @{ $iface->{errors} }, 0, 'PAR: no errorDialog for inner eval');

		_run_under_simulated_par($tempdir, <<'END_PAR');
package ErrorHandlerTest;
_inner_crash();
1;
END_PAR
		my $errors_file = File::Spec->catfile($tempdir, 'errors.txt');
		ok(-e $errors_file, 'PAR: writes errors.txt for uncaught crash');
		my $log = _slurp($errors_file);
		like($log, qr/_inner_crash/, 'PAR: preserves OpenKore stack frame in errors.txt');
		is(scalar @{ $iface->{errors} }, 1, 'PAR: shows errorDialog once');

		# Simulate PAR::_run_member re-throwing $@ at $^S == 0.
		ErrorHandler::errorHandler("simulated crash\n");
		is(scalar @{ $iface->{errors} }, 1, 'PAR: does not re-trigger errorDialog on PAR re-die');
	}

	# 3. Launcher check on MSWin32.
	if ($^O eq 'MSWin32') {
		my $tempdir = tempdir(CLEANUP => 1);
		my $stub = File::Spec->catfile($tempdir, 'stub_kore.pl');
		my $out_file = File::Spec->catfile($tempdir, 'launcher_out.txt');
		open my $fh, '>:utf8', $stub or die "Failed to write $stub: $!";
		print {$fh} <<'END_STUB';
package main;
sub __start {
	my ($out_path) = @ARGV;
	open my $ofh, '>:utf8', $out_path or die "Failed to write $out_path: $!";
	print {$ofh} "INTERPRETER=$ENV{INTERPRETER}\n";
	print {$ofh} "S=$^S\n";
	close $ofh;
}
__start(@ARGV) unless defined $ENV{INTERPRETER};
1;
END_STUB
		close $fh;

		local %ENV = %ENV;
		$ENV{PAR_PROGNAME} = 'C:\\bots\\wxstart.exe';
		delete $ENV{INTERPRETER};
		delete $ENV{BUILDING_WX};

		my $start_pl = File::Spec->catfile(dirname(abs_path(__FILE__)), '..', '..', 'start.pl');
		my $rc = system($^X, $start_pl, '!', $stub, $out_file);
		is($rc, 0, 'start.pl exited cleanly');
		my $out = -f $out_file ? _slurp($out_file) : '';
		like($out, qr/^INTERPRETER=C:\\bots\\wxstart\.exe$/m, 'start.pl sets INTERPRETER to PAR_PROGNAME');
		like($out, qr/^S=0$/m, 'start.pl runs __start outside do $file ($^S == 0)');
	}
}

ErrorHandlerTest->start();
Test::More::done_testing();
