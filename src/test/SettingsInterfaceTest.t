#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package SettingsInterfaceTest;

use strict;
use warnings;

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

use Settings;

sub _write_sys {
	my ($path, $content) = @_;
	open my $fh, '>:utf8', $path or die "Failed to write $path: $!";
	print {$fh} $content;
	close $fh;
}

sub _resolve_with {
	my (%params) = @_;
	my $tempdir = tempdir(CLEANUP => 1);
	my $sys_file = File::Spec->catfile($tempdir, 'sys.txt');
	_write_sys($sys_file, $params{sys_content} // "interface\n");

	local @ARGV = (
		'--logs', $tempdir,
		'--sys', $sys_file,
		@{ $params{argv} || [] },
	);
	local %ENV = %ENV;
	if (defined $params{env_interface}) {
		$ENV{OPENKORE_DEFAULT_INTERFACE} = $params{env_interface};
	} else {
		delete $ENV{OPENKORE_DEFAULT_INTERFACE};
	}
	if (defined $params{par_progname}) {
		$ENV{PAR_PROGNAME} = $params{par_progname};
	} else {
		delete $ENV{PAR_PROGNAME};
	}

	local %Settings::sys;
	local %Settings::options;
	local $Settings::interface;
	local $Settings::sys_file;
	local $0 = $params{program_name} // 'openkore.pl';

	local $PerlApp::TOOL = $params{perlapp_tool};
	no warnings 'redefine';
	local *PerlApp::exe = sub { return $params{perlapp_exe}; }
		if defined $params{perlapp_exe};

	Settings::parseArguments();
	Settings::loadSysConfig();
	return Settings::parseInterfaceName();
}

sub start {
	subtest 'interface initialization precedence (flag > env > conf > executable name)' => sub {
		is(
			_resolve_with(),
			'Console',
			'defaults to Console when no source sets an interface'
		);

		is(
			_resolve_with(program_name => 'wxstart.pl'),
			'Wx',
			'resolves interface from Perl script basename'
		);

		is(
			_resolve_with(par_progname => 'C:\\bots\\vxstart.exe'),
			'Vx',
			'resolves interface from PAR_PROGNAME exe'
		);

		is(
			_resolve_with(par_progname => 'winguistart'),
			'Win32',
			'resolves interface from PAR_PROGNAME without .exe suffix'
		);

		is(
			_resolve_with(par_progname => 'C:\\wxstart.exe\\openkore.exe'),
			'Console',
			'ignores parent directory names when resolving executable basename'
		);

		is(
			_resolve_with(
				perlapp_tool => 'PerlApp',
				perlapp_exe  => 'D:\\OpenKore\\tkstart.exe',
			),
			'Tk',
			'resolves interface from PerlApp::exe()'
		);

		is(
			_resolve_with(
				par_progname => 'wxstart.exe',
				sys_content  => "interface Tk\n",
			),
			'Tk',
			'conf (sys.txt) overrides executable name'
		);

		is(
			_resolve_with(
				par_progname => 'wxstart.exe',
				sys_content  => "interface   \n",
			),
			'Wx',
			'blank conf falls back to executable name'
		);

		is(
			_resolve_with(
				par_progname  => 'wxstart.exe',
				sys_content   => "interface Tk\n",
				env_interface => 'Win32',
			),
			'Win32',
			'env (OPENKORE_DEFAULT_INTERFACE) overrides conf and executable name'
		);

		is(
			_resolve_with(
				par_progname  => 'wxstart.exe',
				sys_content   => "interface Tk\n",
				env_interface => '  ',
			),
			'Tk',
			'blank env falls back to conf'
		);

		is(
			_resolve_with(
				par_progname  => 'wxstart.exe',
				sys_content   => "interface Tk\n",
				env_interface => 'Win32',
				argv          => ['--interface=Vx'],
			),
			'Vx',
			'flag (--interface) overrides env, conf, and executable name'
		);

		is(
			_resolve_with(
				par_progname  => 'wxstart.exe',
				sys_content   => "interface Tk\n",
				env_interface => 'Win32',
				argv          => ['--interface='],
			),
			'Win32',
			'empty --interface flag falls back to env'
		);

		eval {
			_resolve_with(
				par_progname => 'wxstart.exe',
				argv         => ['--headless'],
			);
		};
		ok($@ && $@->isa('ArgumentException'), '--headless rejects non-Console executable interface');

		if ($^O eq 'MSWin32') {
			is(
				_resolve_with(
					par_progname  => 'wxstart.exe',
					sys_content   => "interface Tk\n",
					env_interface => 'Console',
					argv          => ['--headless'],
				),
				'Console',
				'--headless succeeds on MSWin32 when env overrides to Console'
			);
		}

		done_testing();
	};
}

SettingsInterfaceTest->start();
Test::More::done_testing();
