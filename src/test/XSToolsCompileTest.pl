use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools";
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
no warnings 'once';

my $src = File::Spec->rel2abs(File::Spec->catdir($RealBin, '..'));
my $deps = File::Spec->catdir($src, 'deps');
my $child = <<'PERL';
use strict;
use warnings;
open STDOUT, '>', $ENV{XSTOOLS_STARTUP_TEST_OUTPUT} or die "Cannot open harness output: $!";
open STDERR, '>&STDOUT' or die "Cannot redirect harness errors: $!";
require XSLoader;
no warnings 'redefine';
no warnings 'once';
my $real_xs_load = \&XSLoader::load;
*XSLoader::load = sub {
	my $module = $_[0] || caller;
	return 1 if $module eq 'XSTools';
	goto &$real_xs_load;
};
require XSTools;
print join("\n", map { "INC=$_=" . (exists $INC{$_} ? 1 : 0) }
	qw(File/Copy.pm File/Temp.pm)), "\n";
print "IMPORTED_COMPILE_HELPERS=" . join(',', map { defined &{"XSTools::$_"} ? 1 : 0 }
	qw(dirname copy tempfile)), "\n";
print "CONFIG_IMPORTED=" . (exists $XSTools::{Config} ? 1 : 0) . "\n";
if ($^O eq 'MSWin32') {
	my $ok = eval { XSTools::compile(); 1 };
	print "WINDOWS_COMPILE_REJECTED=" . (!$ok && XSTools::caught('XSTools::CompileException') ? 1 : 0) . "\n";
}
PERL

my $output = '';
my $tmp = tempdir(CLEANUP => 1);
my $child_path = File::Spec->catfile($tmp, 'xstools-startup-child.pl');
my $output_path = File::Spec->catfile($tmp, 'xstools-startup-output.txt');
open my $child_file, '>', $child_path or die "Cannot create startup harness: $!";
print {$child_file} $child;
close $child_file or die "Cannot finish startup harness: $!";
{
	local $ENV{XSTOOLS_STARTUP_TEST_OUTPUT} = $output_path;
	my $status = system($^X, "-I$src", "-I$deps", $child_path);
	is($status, 0, 'fresh XSTools startup harness exits successfully');
}
if (open my $output_file, '<', $output_path) {
	$output = do { local $/; <$output_file> };
	close $output_file;
} else {
	die "Could not read startup harness output: $!\n";
}

like($output, qr/INC=File\/Copy\.pm=0/, 'File::Copy is not loaded during normal startup');
like($output, qr/INC=File\/Temp\.pm=0/, 'File::Temp is not loaded during normal startup');
like($output, qr/IMPORTED_COMPILE_HELPERS=0,0,0/, 'compile-only helpers are not imported into XSTools during startup');
like($output, qr/CONFIG_IMPORTED=0/, 'Config is not imported into XSTools during startup');
if ($^O eq 'MSWin32') {
	like($output, qr/WINDOWS_COMPILE_REJECTED=1/, 'Windows compile() throws CompileException');
} else {
	pass('Windows compile() rejection is covered by Windows CI');

	# Force the build command to fail and confirm the installed library survives.
	require XSLoader;
	no warnings 'redefine';
	my $real_xs_load = \&XSLoader::load;
	*XSLoader::load = sub {
		my $module = $_[0] || caller;
		return 1 if $module eq 'XSTools';
		goto &$real_xs_load;
	};
	require XSTools;
	require Config;
	require File::Temp;
	require File::Path;
	my $tmp = File::Temp::tempdir(CLEANUP => 1);
	my $make_dir = File::Spec->catdir($tmp, 'bin');
	my $lib_dir = File::Spec->catdir($tmp, 'auto', 'XSTools');
	File::Path::make_path($make_dir, $lib_dir);
	my $makefile = File::Spec->catfile($tmp, 'Makefile');
	open my $mf, '>', $makefile or die "Cannot create test Makefile: $!";
	close $mf;
	my $library = File::Spec->catfile($lib_dir, "XSTools.$Config::Config{dlext}");
	open my $lf, '>', $library or die "Cannot create test library: $!";
	print {$lf} 'preserve this library';
	close $lf;
	my $fake_make = File::Spec->catfile($make_dir, 'make');
	open my $mk, '>', $fake_make or die "Cannot create failing make: $!";
	print {$mk} "#!/bin/sh\nexit 23\n";
	close $mk;
	chmod 0755, $fake_make;
	{
		local @XSTools::makefilePaths = ($tmp);
		local $ENV{PATH} = "$make_dir:$ENV{PATH}";
		my $ok = eval { XSTools::compile(); 1 };
		ok(!$ok && XSTools::caught('XSTools::CompileException'), 'failed Unix compilation throws CompileException');
	}
	ok(exists $INC{'File/Copy.pm'}, 'File::Copy is loaded on demand by Unix compilation');
	ok(exists $INC{'File/Temp.pm'}, 'File::Temp is loaded on demand by Unix compilation');
	open my $check, '<', $library or die "Previous library missing after failed build: $!";
	my $contents = do { local $/; <$check> };
	close $check;
	is($contents, 'preserve this library', 'failed compilation preserves the installed native library');
}

# Verify error mapping across Windows and Unix loader failure modes.
{
	require XSLoader;
	no warnings 'redefine';
	my $real_xs_load = \&XSLoader::load;
	*XSLoader::load = sub {
		my $module = $_[0] || caller;
		return 1 if $module eq 'XSTools';
		goto &$real_xs_load;
	};
	require XSTools;

	my @win_cases = (
		{
			name     => 'Windows Perl version mismatch (PE pre-check)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: DLL imports perl538.dll, but this Perl requires perl512.dll\n",
			os_err   => 0,
			category => 'perl_version_mismatch',
			pattern  => qr/was built for perl538\.dll, which does not match this Perl interpreter \(perl512\.dll\)/,
		},
		{
			name     => 'Windows architecture mismatch (PE pre-check)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: incompatible DLL architecture (64-bit (x64) DLL for 32-bit (x86) Perl)\n",
			os_err   => 0,
			category => 'arch_mismatch',
			pattern  => qr/is a 64-bit \(x64\) DLL and cannot be loaded by this 32-bit \(x86\) Perl interpreter/,
		},
		{
			name     => 'Windows missing loadable object',
			err      => "Can't locate loadable object for module XSTools in \@INC (\@INC contains: C:/openkore/src) at src/XSTools.pm line 1.\n",
			os_err   => 6,
			category => 'missing_library',
			pattern  => qr/XSTools\.dll is not found/,
		},
		{
			name     => 'Windows missing dependency DLL (localized via osError 126)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:Nao foi possivel encontrar o modulo especificado at DynaLoader.pm line 206.\n",
			os_err   => 126,
			category => 'missing_dependency',
			pattern  => qr/C:\/openkore\/XSTools\.dll.*dependency DLL.*Windows error 126/s,
		},
		{
			name     => 'Windows missing dependency DLL (English text fallback)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:The specified module could not be found at DynaLoader.pm line 206.\n",
			os_err   => 0,
			category => 'missing_dependency',
			pattern  => qr/dependency DLL.*Windows error 126/s,
		},
		{
			name     => 'Windows missing file/path during load (osError 2)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:File not found at DynaLoader.pm line 206.\n",
			os_err   => 2,
			category => 'missing_dependency_file',
			pattern  => qr/required file or path was not found \(Windows error 2\)/,
		},
		{
			name     => 'Windows ABI / procedure mismatch (osError 127)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:Procedimento nao encontrado at DynaLoader.pm line 206.\n",
			os_err   => 127,
			category => 'abi_mismatch',
			pattern  => qr/expected procedure could not be resolved \(Windows error 127\)/,
		},
		{
			name     => 'Windows architecture mismatch / corrupt DLL (osError 193)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:%1 nao e um aplicativo Win32 valido at DynaLoader.pm line 206.\n",
			os_err   => 193,
			category => 'invalid_binary',
			pattern  => qr/not a valid Windows DLL for this Perl architecture \(Windows error 193\)/,
		},
		{
			name     => 'Windows access denied (osError 5)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:Acesso negado at DynaLoader.pm line 206.\n",
			os_err   => 5,
			category => 'access_denied',
			pattern  => qr/Access to XSTools\.dll \(C:\/openkore\/XSTools\.dll\) was denied \(Windows error 5\)/,
		},
		{
			name     => 'Windows sharing violation (osError 32)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:Sharing violation at DynaLoader.pm line 206.\n",
			os_err   => 32,
			category => 'sharing_violation',
			pattern  => qr/locked by another process \(Windows error 32\)/,
		},
		{
			name     => 'Windows DllMain failure (osError 1114)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:DLL init failed at DynaLoader.pm line 206.\n",
			os_err   => 1114,
			category => 'dll_init_failed',
			pattern  => qr/failed during DLL initialization \(Windows error 1114\)/,
		},
		{
			name     => 'Windows side-by-side failure (osError 14001)',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:SxS failed at DynaLoader.pm line 206.\n",
			os_err   => 14001,
			category => 'sxs_config_error',
			pattern  => qr/side-by-side runtime configuration \(Windows error 14001\)/,
		},
		{
			name     => 'Windows unmapped dl_load_file error does not report missing file',
			err      => "Can't load 'C:/openkore/XSTools.dll' for module XSTools: load_file:Unexpected error at DynaLoader.pm line 206.\n",
			os_err   => 999,
			category => 'load_failed',
			pattern  => qr/C:\/openkore\/XSTools\.dll.*was found, but failed to load \(Windows error 999\)/,
		},
		{
			name     => 'Windows missing boot_XSTools symbol',
			err      => "Can't find 'boot_XSTools' symbol in C:/openkore/XSTools.dll\n",
			os_err   => 0,
			category => 'missing_symbol',
			pattern  => qr/does not export 'boot_XSTools'/,
		},
		{
			name     => 'Dynamic loading unavailable',
			err      => "Can't load module XSTools, dynamic loading not available in this perl.\n",
			os_err   => 0,
			category => 'unsupported_dynaloader',
			pattern  => qr/Dynamic loading is not available/,
		},
		{
			name     => 'Generic initialization fallback does not report missing file',
			err      => "XS bootstrap panicked\n",
			os_err   => 0,
			category => 'init_failed',
			pattern  => qr/failed to initialize/,
		},
	);

	foreach my $case (@win_cases) {
		my $d = XSTools::describeLoadError($case->{err}, $case->{os_err}, 'MSWin32');
		is($d->{category}, $case->{category}, "$case->{name}: category");
		like($d->{message}, $case->{pattern}, "$case->{name}: message");
		if ($case->{category} ne 'missing_library') {
			unlike($d->{message}, qr/XSTools\.dll is not found/, "$case->{name}: does not misreport missing file");
		}
	}

	my @unix_cases = (
		{
			name        => 'Unix missing library triggers rebuild',
			err         => "Can't locate loadable object for module XSTools in \@INC (\@INC contains: src) at src/XSTools.pm line 1.\n",
			category    => 'missing_library',
			can_rebuild => 1,
		},
		{
			name        => 'macOS missing runtime dependency skips rebuild',
			err         => "Can't load 'src/auto/XSTools/XSTools.bundle' for module XSTools: dlopen(src/auto/XSTools/XSTools.bundle, 0x0001): Library not loaded: /opt/homebrew/opt/readline/lib/libreadline.8.dylib\n",
			category    => 'missing_dependency',
			can_rebuild => 0,
		},
		{
			name        => 'Linux missing runtime dependency skips rebuild',
			err         => "Can't load 'src/auto/XSTools/XSTools.so' for module XSTools: libreadline.so.8: cannot open shared object file: No such file or directory at DynaLoader.pm line 206.\n",
			category    => 'missing_dependency',
			can_rebuild => 0,
		},
		{
			name        => 'Unix permission denied skips rebuild',
			err         => "Can't load 'src/auto/XSTools/XSTools.so' for module XSTools: src/auto/XSTools/XSTools.so: failed to map segment from shared object: Permission denied at DynaLoader.pm line 206.\n",
			category    => 'access_denied',
			can_rebuild => 0,
		},
		{
			name        => 'Unix incompatible binary triggers rebuild',
			err         => "Can't load 'src/auto/XSTools/XSTools.so' for module XSTools: src/auto/XSTools/XSTools.so: invalid ELF header at DynaLoader.pm line 206.\n",
			category    => 'abi_or_binary_mismatch',
			can_rebuild => 1,
		},
	);

	foreach my $case (@unix_cases) {
		my $d = XSTools::describeLoadError($case->{err}, 0, 'linux');
		is($d->{category}, $case->{category}, "$case->{name}: category");
		is($d->{canRebuild}, $case->{can_rebuild}, "$case->{name}: canRebuild");
	}
}

if ($^O eq 'MSWin32') {
	require File::Path;
	my $err_tmp = tempdir(CLEANUP => 1);
	my $fake_auto = File::Spec->catdir($err_tmp, 'auto', 'XSTools');
	File::Path::make_path($fake_auto);
	my $fake_dll = File::Spec->catfile($fake_auto, 'XSTools.dll');
	open my $dfh, '>', $fake_dll or die "Cannot create fake DLL: $!";
	print {$dfh} 'not a valid dll';
	close $dfh;

	my $real_err_script = File::Spec->catfile($err_tmp, 'real-bad-dll.pl');
	my $real_err_out = File::Spec->catfile($err_tmp, 'real-bad-dll.out');
	open my $sfh, '>', $real_err_script or die "Cannot create real-bad-dll harness: $!";
	print {$sfh} <<'PERL';
use strict;
use warnings;
use File::Spec;
open STDIN, '<', File::Spec->devnull or die "Cannot reopen stdin: $!";
open STDOUT, '>', $ENV{XSTOOLS_ERR_TEST_OUTPUT} or die "Cannot open output: $!";
open STDERR, '>&STDOUT' or die "Cannot redirect stderr: $!";
require XSTools;
PERL
	close $sfh;

	{
		local $ENV{XSTOOLS_ERR_TEST_OUTPUT} = $real_err_out;
		my $status = system($^X, "-I$err_tmp", "-I$src", "-I$deps", $real_err_script);
		isnt($status, 0, 'real invalid XSTools.dll exits with non-zero status');
	}
	open my $rfh, '<', $real_err_out or die "Cannot read real-bad-dll output: $!";
	my $real_output = do { local $/; <$rfh> };
	close $rfh;
	like($real_output, qr/not a valid Windows DLL for this Perl architecture \(Windows error 193\)/, 'real invalid DLL maps to Windows error 193');
	unlike($real_output, qr/XSTools\.dll is not found/, 'real invalid DLL does not misreport missing file');

	my $dep_err_script = File::Spec->catfile($err_tmp, 'mock-dep-dll.pl');
	my $dep_err_out = File::Spec->catfile($err_tmp, 'mock-dep-dll.out');
	open my $mfh, '>', $dep_err_script or die "Cannot create mock-dep-dll harness: $!";
	print {$mfh} <<'PERL';
use strict;
use warnings;
use File::Spec;
open STDIN, '<', File::Spec->devnull or die "Cannot reopen stdin: $!";
open STDOUT, '>', $ENV{XSTOOLS_ERR_TEST_OUTPUT} or die "Cannot open output: $!";
open STDERR, '>&STDOUT' or die "Cannot redirect stderr: $!";
require XSLoader;
no warnings 'redefine';
no warnings 'once';
my $real_xs_load = \&XSLoader::load;
*XSLoader::load = sub {
	my $module = $_[0] || caller;
	if ($module eq 'XSTools') {
		$^E = 126;
		die "Can't load 'C:/fake/XSTools.dll' for module XSTools: load_file:Nao foi possivel encontrar o modulo especificado at DynaLoader.pm line 206.\n";
	}
	goto &$real_xs_load;
};
require XSTools;
PERL
	close $mfh;

	{
		local $ENV{XSTOOLS_ERR_TEST_OUTPUT} = $dep_err_out;
		my $status = system($^X, "-I$src", "-I$deps", $dep_err_script);
		isnt($status, 0, 'mocked missing dependency DLL exits with non-zero status');
	}
	open my $dfh_out, '<', $dep_err_out or die "Cannot read mock-dep-dll output: $!";
	my $dep_output = do { local $/; <$dfh_out> };
	close $dfh_out;
	like($dep_output, qr/C:\/fake\/XSTools\.dll.*dependency DLL could not be loaded \(Windows error 126\)/s, 'missing dependency maps to Windows error 126');
	unlike($dep_output, qr/XSTools\.dll is not found/, 'missing dependency does not misreport missing file');
	like($dep_output, qr/Press ENTER to exit\./, 'Windows load failure prints exit prompt before pausing');

	# Test PE mismatch pre-check against the root XSTools.dll if it targets a different Perl ABI.
	my $root_dll = File::Spec->catfile($src, '..', 'XSTools.dll');
	if (-f $root_dll) {
		my $mismatch_msg = XSTools::_checkWin32BinaryCompatibility($root_dll);
		if (defined $mismatch_msg) {
			my $d = XSTools::describeLoadError($mismatch_msg, 0, 'MSWin32');
			like($d->{category}, qr/^(?:perl_version_mismatch|arch_mismatch)$/, 'root XSTools.dll mismatch is detected before LoadLibrary');
		} else {
			pass('root XSTools.dll matches active Perl ABI');
		}
	}
}

done_testing();
