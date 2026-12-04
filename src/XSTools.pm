#########################################################################
#  OpenKore - C++-to-Perl binding library
#
#  Copryight (c) 2006 OpenKore Development Team
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
package XSTools;

use strict;
use FindBin qw($RealBin);
use File::Spec;
use Cwd 'abs_path', 'realpath';
use DynaLoader;
use XSLoader;

# Make sure PerlApp doesn't include Exception::Class;
my $class = 'Exception::Class'; eval "use $class;"; die $@ if ($@);
$class = 'Utils::Exceptions'; eval "use $class;"; die $@ if ($@);
import Exception::Class (
	'XSTools::LoadException' => { fields => ['wrappedError', 'osError'] },
	'XSTools::CompileException',
	'XSTools::CompilationInterrupted',
	'XSTools::MakefileNotFound'
);

our @makefilePaths;

my @_WIN32_LOAD_ERROR_SPECS = (
	{
		category => 'perl_version_mismatch',
		codes    => {},
		pattern  => qr/DLL imports (perl5\d+\.dll), but this Perl requires (perl5\d+\.dll)/i,
		format   => sub {
			my ($path, $code, $detail) = @_;
			my ($imported, $expected) = $detail =~ /DLL imports (perl5\d+\.dll), but this Perl requires (perl5\d+\.dll)/i;
			return "Error: XSTools.dll ($path) was built for $imported, which does not match this Perl interpreter ($expected).\n";
		},
	},
	{
		category => 'arch_mismatch',
		codes    => {},
		pattern  => qr/incompatible DLL architecture \((.+?) DLL for (.+?) Perl\)/i,
		format   => sub {
			my ($path, $code, $detail) = @_;
			my ($dllArch, $perlArch) = $detail =~ /incompatible DLL architecture \((.+?) DLL for (.+?) Perl\)/i;
			return "Error: XSTools.dll ($path) is a $dllArch DLL and cannot be loaded by this $perlArch Perl interpreter.\n";
		},
	},
	{
		category => 'missing_dependency',
		codes    => { 126 => 1 },
		pattern  => qr/The specified module could not be found/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) was found, but a required dependency DLL could not be loaded (Windows error " . ($code || 126) . "). Make sure Perl, NetRedirect.dll, and any required C/C++ runtime DLLs match and are available.\n";
		},
	},
	{
		category => 'missing_dependency_file',
		codes    => { 2 => 1, 3 => 1 },
		pattern  => qr/The system cannot find the (?:file|path) specified/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) could not be loaded because a required file or path was not found (Windows error " . ($code || 2) . ").\n";
		},
	},
	{
		category => 'abi_mismatch',
		codes    => { 127 => 1 },
		pattern  => qr/The specified procedure could not be found/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) was found, but an expected procedure could not be resolved (Windows error " . ($code || 127) . "). XSTools.dll was likely built for a different Perl or runtime version.\n";
		},
	},
	{
		category => 'invalid_binary',
		codes    => { 193 => 1, 216 => 1, 11 => 1 },
		pattern  => qr/not a valid Win32 application|incorrect format|not compatible with the version of Windows/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) is not a valid Windows DLL for this Perl architecture (Windows error " . ($code || 193) . "). Check for a 32-bit/64-bit mismatch or a corrupted DLL.\n";
		},
	},
	{
		category => 'access_denied',
		codes    => { 5 => 1, 1920 => 1 },
		pattern  => qr/Access is denied|cannot be accessed by the system/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: Access to XSTools.dll ($path) was denied (Windows error " . ($code || 5) . "). Check file permissions or whether antivirus software is blocking it.\n";
		},
	},
	{
		category => 'sharing_violation',
		codes    => { 32 => 1 },
		pattern  => qr/being used by another process/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) could not be loaded because it is locked by another process (Windows error " . ($code || 32) . ").\n";
		},
	},
	{
		category => 'dll_init_failed',
		codes    => { 1114 => 1 },
		pattern  => qr/initialization routine failed/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) failed during DLL initialization (Windows error " . ($code || 1114) . ").\n";
		},
	},
	{
		category => 'sxs_config_error',
		codes    => { 14001 => 1 },
		pattern  => qr/side-by-side configuration/i,
		format   => sub {
			my ($path, $code) = @_;
			return "Error: XSTools.dll ($path) failed due to an invalid side-by-side runtime configuration (Windows error " . ($code || 14001) . ").\n";
		},
	},
);

##
# HashRef XSTools::describeLoadError(String wrappedError, [int osError, String platform])
#
# Map a raw XSLoader/DynaLoader error string (and optional Win32 error code)
# to a structured diagnosis containing category, message, canRebuild, and libraryPath.
sub describeLoadError {
	my ($wrappedError, $osError, $platform) = @_;
	$wrappedError = '' unless defined $wrappedError;
	$osError = 0 unless defined $osError;
	$platform = $^O unless defined $platform;

	if ($wrappedError =~ /^Can't load module XSTools,\s*dynamic loading not available/i) {
		return {
			category   => 'unsupported_dynaloader',
			canRebuild => 0,
			message    => "Error: Dynamic loading is not available in this Perl build, so XSTools cannot be loaded.\n",
		};
	}

	if ($wrappedError =~ /^Can't locate loadable object for module XSTools\b/i) {
		my $message = ($platform eq 'MSWin32')
			? "Error: XSTools.dll is not found. Please check your installation.\n"
			: "Error: XSTools native library is missing and could not be built.\n";
		return {
			category   => 'missing_library',
			canRebuild => 1,
			message    => $message,
		};
	}

	if ($wrappedError =~ /^Can't find '([^']+)' symbol in (.+?)\s*$/m) {
		my ($symbol, $path) = ($1, $2);
		return {
			category    => 'missing_symbol',
			canRebuild  => 1,
			libraryPath => $path,
			message     => "Error: XSTools library ($path) was loaded, but does not export '$symbol'. It may be corrupted or incompatible.\n",
		};
	}

	if ($wrappedError =~ /^Can't load '(.+?)' for module XSTools:\s*(.+)/s) {
		my ($path, $detail) = ($1, $2);
		if ($platform eq 'MSWin32') {
			foreach my $spec (@_WIN32_LOAD_ERROR_SPECS) {
				if (($osError && $spec->{codes}{$osError}) || $detail =~ $spec->{pattern}) {
					return {
						category    => $spec->{category},
						canRebuild  => 0,
						libraryPath => $path,
						message     => $spec->{format}->($path, $osError, $detail),
					};
				}
			}
			my $codeSuffix = $osError ? " (Windows error $osError)" : '';
			return {
				category    => 'load_failed',
				canRebuild  => 0,
				libraryPath => $path,
				message     => "Error: XSTools.dll ($path) was found, but failed to load$codeSuffix. Please check that it matches your Perl version and architecture.\n",
			};
		}

		if ($detail =~ /Library not loaded:|cannot open shared object file|Shared object .* not found|Error loading shared library .*No such file/i) {
			return {
				category    => 'missing_dependency',
				canRebuild  => 0,
				libraryPath => $path,
				message     => "Error: XSTools ($path) has a missing runtime dependency; automatic recompilation was skipped.\n",
			};
		}
		if ($detail =~ /Permission denied|operation not permitted|failed to map segment from shared object/i) {
			return {
				category    => 'access_denied',
				canRebuild  => 0,
				libraryPath => $path,
				message     => "Error: XSTools ($path) could not be loaded due to permissions or filesystem restrictions; automatic recompilation was skipped.\n",
			};
		}
		return {
			category    => 'abi_or_binary_mismatch',
			canRebuild  => 1,
			libraryPath => $path,
			message     => "Error: XSTools ($path) could not be loaded for the active Perl ABI.\n",
		};
	}

	return {
		category   => 'init_failed',
		canRebuild => 1,
		message    => "Error: XSTools failed to initialize. See the loader details above.\n",
	};
}

sub _printLoadError {
	my ($wrappedError, $message) = @_;
	if (defined $wrappedError && $wrappedError ne '') {
		$wrappedError .= "\n" unless $wrappedError =~ /\n\z/;
		print STDERR $wrappedError;
	}
	print STDERR $message;
}

sub _findCandidateWin32Library {
	my ($moduleFile) = @_;
	return undef if defined(&XSTools::bootstrap) || !defined(&DynaLoader::dl_load_file);

	my $dlext = $DynaLoader::dl_dlext || 'dll';

	# Mirror XSLoader::load('XSTools') direct-path resolution relative to the
	# loaded XSTools.pm before falling back to DynaLoader::bootstrap(@INC).
	my $modlibname = defined $moduleFile ? $moduleFile : __FILE__;
	$modlibname =~ s,[\\/][^\\/]+$,,;
	my $canUseDirect = ($modlibname =~ m{^(?:[A-Za-z]:)?[\\/]}) ? 1 : 0;
	if (!$canUseDirect) {
		foreach my $inc (@INC) {
			next if !defined $inc || ref $inc;
			if ($inc eq $modlibname) {
				$canUseDirect = 1;
				last;
			}
		}
	}
	if ($canUseDirect) {
		my $directFile = "$modlibname/auto/XSTools/XSTools.$dlext";
		my $directBs   = "$modlibname/auto/XSTools/XSTools.bs";
		return $directFile if -f $directFile && !-s $directBs;
	}

	my @autoDirs;
	foreach my $inc (@INC) {
		next if !defined $inc || ref $inc;
		my $dir = "$inc/auto/XSTools";
		next unless -d $dir;
		my $try = "$dir/XSTools.$dlext";
		if ($DynaLoader::do_expand) {
			my $expanded = DynaLoader::dl_expandspec($try);
			return $expanded if defined $expanded;
		} elsif (-f $try) {
			return $try;
		}
		push @autoDirs, $dir;
	}

	return scalar DynaLoader::dl_findfile(
		(map { "-L$_" } @autoDirs, grep { defined && !ref } @INC),
		'XSTools'
	);
}

sub _inspectWin32PE {
	my ($path) = @_;
	open my $fh, '<:raw', $path or return undef;

	my $buf;
	return undef unless read($fh, $buf, 64) == 64;
	my ($mz, $peOffset) = unpack('a2 x58 V', $buf);
	return undef unless $mz eq 'MZ' && $peOffset >= 64;

	return undef unless seek($fh, $peOffset, 0);
	return undef unless read($fh, $buf, 24) == 24;
	my ($pe, $machine, $numSections, $optSize) = unpack('a4 v v x12 v x2', $buf);
	return undef unless $pe eq "PE\0\0" && $optSize >= 112;

	return undef unless read($fh, $buf, $optSize) == $optSize;
	my $magic = unpack('v', $buf);
	my $ddOffset = ($magic == 0x020b) ? 112 : ($magic == 0x010b) ? 96 : return undef;
	return undef if $optSize < $ddOffset + 16;

	my $numDataDirs = unpack('x' . ($ddOffset - 4) . ' V', $buf);
	my ($importRva, $importSize) = $numDataDirs >= 2
		? unpack('x' . ($ddOffset + 8) . ' V V', $buf)
		: (0, 0);

	my @sections;
	for (my $i = 0; $i < $numSections; $i++) {
		return undef unless read($fh, my $secBuf, 40) == 40;
		my ($vsize, $vaddr, $rawSize, $rawPtr) = unpack('x8 V V V V', $secBuf);
		push @sections, [$vaddr, $rawSize, $rawPtr] if $rawSize > 0;
	}

	my @imports;
	if ($importRva && $importSize) {
		my $rvaToOffset = sub {
			my ($rva) = @_;
			foreach my $sec (@sections) {
				if ($rva >= $sec->[0] && $rva < $sec->[0] + $sec->[1]) {
					return $sec->[2] + ($rva - $sec->[0]);
				}
			}
			return undef;
		};

		if (defined(my $importOffset = $rvaToOffset->($importRva))) {
			for (my $i = 0; $i < 1024; $i++) {
				last unless seek($fh, $importOffset + ($i * 20), 0);
				last unless read($fh, my $desc, 20) == 20;
				my ($origThunk, $timeDate, $fwd, $nameRva, $firstThunk) = unpack('V5', $desc);
				last unless $origThunk || $timeDate || $fwd || $nameRva || $firstThunk;
				next unless $nameRva;
				my $nameOffset = $rvaToOffset->($nameRva);
				next unless defined $nameOffset;
				next unless seek($fh, $nameOffset, 0);
				read($fh, my $nameBuf, 256);
				my ($dllName) = split(/\0/, $nameBuf, 2);
				push @imports, $dllName if defined $dllName && $dllName ne '';
			}
		}
	}

	close $fh;
	return {
		machine => $machine,
		magic   => $magic,
		imports => \@imports,
	};
}

sub _checkWin32BinaryCompatibility {
	my ($path) = @_;
	my $pe = _inspectWin32PE($path);
	return undef unless defined $pe;

	my $ptrSize = length(pack('P', 0));
	my ($expectedMachine, $expectedArch) = ($ptrSize == 8)
		? (0x8664, '64-bit (x64)')
		: (0x014c, '32-bit (x86)');

	if ($pe->{machine} != $expectedMachine) {
		my $actualArch = ($pe->{machine} == 0x014c) ? '32-bit (x86)'
			: ($pe->{machine} == 0x8664) ? '64-bit (x64)'
			: sprintf('machine 0x%04x', $pe->{machine});
		return "Can't load '$path' for module XSTools: incompatible DLL architecture ($actualArch DLL for $expectedArch Perl)\n";
	}

	my $major = int($]);
	my $minor = int(($] - $major) * 1000 + 0.5);
	my $expectedPerlDll = sprintf('perl%d%d.dll', $major, $minor);
	foreach my $dll (@{$pe->{imports}}) {
		if ($dll =~ /^(perl5\d+\.dll)$/i && lc($1) ne lc($expectedPerlDll)) {
			return "Can't load '$path' for module XSTools: DLL imports $1, but this Perl requires $expectedPerlDll\n";
		}
	}

	return undef;
}

sub _throwLoadException {
	my ($wrappedError, $osError) = @_;
	my $diagnosis = describeLoadError($wrappedError, $osError);
	my $summary = $diagnosis->{message};
	$summary =~ s/^Error:\s*//;
	$summary =~ s/\s+\z//;
	XSTools::LoadException->throw(
		error        => "Cannot load the XSTools library: $summary",
		wrappedError => $wrappedError,
		osError      => $osError,
	);
}

##
# void XSTools::bootstrap()
#
# Bootstrap the XSTools library. Calling this function more than once will have no effect.
#
# Throws XSTools::LoadException when the XSTools library cannot be loaded.
sub boot {
	our $booted;
	if (!$booted) {
		if ($^O eq 'MSWin32') {
			if (my $candidate = _findCandidateWin32Library()) {
				if (my $mismatch = _checkWin32BinaryCompatibility($candidate)) {
					_throwLoadException($mismatch, 0);
				}
			}
		}

		$^E = 0 if $^O eq 'MSWin32';
		eval {
			XSLoader::load('XSTools');
			$booted = 1;
		};
		if ($@) {
			my $wrappedError = $@;
			my $osError = ($^O eq 'MSWin32') ? (0 + $^E) : undef;
			_throwLoadException($wrappedError, $osError);
		}
	}
}

##
# void XSTools::bootModule(String moduleName)
#
# Convenience function for loading other modules in the XSTools library.
#
# Throws XSTools::LoadException when this module cannot be loaded.
sub bootModule {
	my ($module) = @_;
	my $symbolName = $module;
	$symbolName =~ s/::/__/g;
	$symbolName = "boot_$symbolName";

	boot();
	my $symbol = DynaLoader::dl_find_symbol_anywhere($symbolName);
	if (!$symbol) {
		XSTools::LoadException->throw(error => "Unable to find symbol $symbolName");
	}
	my $sub = DynaLoader::dl_install_xsub("${module}::bootstrap", $symbol);
	if (!$sub) {
		XSTools::LoadException->throw(error => "Cannot bootstrap $module");
	}
	$sub->();
}

##
# void XSTools::compile()
#
# Compile the XSTools library. This function only works on Unix.
#
# Throws XSTools::CompileException if compilation failed.
# Throws XSTools::MakefileNotFound if the compilation makefile cannot be found.
# Throws XSTools::CompilationInterrupted if the user pressed Ctrl+C when compiling.
sub compile {
	if ($^O eq 'MSWin32') {
		XSTools::CompileException->throw(
			error => "XSTools::compile() is only supported on Unix."
		);
	}

	require Config;
	require File::Basename;
	require File::Copy;
	require File::Temp;

	my $dir;
	foreach my $try (@makefilePaths) {
		if (-f "$try/Makefile") {
			$dir = $try;
			last;
		}
	}
	if (!defined $dir) {
		XSTools::MakefileNotFound->throw(error => "Cannot find Makefile.");
	}

	# Keep a sibling backup so a failed shared-library link on any Unix platform
	# cannot leave a partial or removed installation behind.
	my $library;
	foreach my $base (@makefilePaths) {
		my $candidate = File::Spec->catfile($base, 'auto', 'XSTools', "XSTools.$Config::Config{dlext}");
		if (-f $candidate) {
			$library = $candidate;
			last;
		}
	}
	my $backup;
	my $library_target;
	my $library_link;
	if (defined $library) {
		$library_target = $library;
		if (-l $library) {
			$library_link = readlink($library);
			$library_target = File::Spec->file_name_is_absolute($library_link)
				? $library_link
				: File::Spec->catfile(File::Basename::dirname($library), $library_link);
		}
		my ($handle, $path) = File::Temp::tempfile('XSTools-backup-XXXXXX', DIR => File::Basename::dirname($library_target), UNLINK => 0);
		close $handle;
		if (!File::Copy::copy($library_target, $path)) {
			unlink $path;
			XSTools::CompileException->throw(error => "Cannot preserve existing XSTools library before rebuilding: $!");
		}
		$backup = $path;
	}

	my $restore_library = sub {
		if (defined $backup && !rename($backup, $library_target)) {
			XSTools::CompileException->throw(error => "Build failed and the previous XSTools library could not be restored: $!");
		}
		if (defined $library_link) {
			unlink $library if -e $library || -l $library;
			if (!symlink($library_link, $library)) {
				XSTools::CompileException->throw(error => "Build failed and the previous XSTools library link could not be restored: $!");
			}
		}
	};

	# Build with the exact interpreter that loaded this module. This keeps XS
	# generation, headers and the runtime ABI tied to one Perl installation.
	# A load failure can mean the existing bundle is stale even when SCons sees
	# newer timestamps, so force its objects and library to be rebuilt.
	local $ENV{XSTOOLS_PERL} = $^X;
	local $ENV{XSTOOLS_REBUILD} = 1;
	my $ret = system('make', '-C', $dir);
	if ($ret != 0) {
		$restore_library->();
		if (($ret & 127) == 2) {
			# Ctrl+C pressed
			XSTools::CompilationInterrupted->throw(error => "User interrupted compilation.");
		} else {
			my $status = $ret == -1 ? "could not start make: $!" : "make exited with status " . ($ret >> 8);
			XSTools::CompileException->throw(error => "Compilation failed ($status).");
		}
	}
	if (defined $backup && !unlink($backup)) {
		warn "Could not remove temporary XSTools backup '$backup': $!\n";
	}
}

eval {
	# We put this in an 'eval' because realpath() will die if we're run in a
	# PerlApp executable, because __FILE__ does not exist.
	my ($drive, $dirs, undef) = File::Spec->splitpath(realpath(__FILE__));
	$dirs = "$drive$dirs";
	push @makefilePaths, abs_path(File::Spec->join($dirs, ".."));
};
push @makefilePaths, $RealBin;

# Initialize the library, auto-compile if necessary.
eval {
	boot();
};
if (my $e = caught('XSTools::LoadException')) {
	my $load_error = $e->wrappedError();
	my $diagnosis = describeLoadError($load_error, $e->osError());

	if ($^O eq 'MSWin32') {
		_printLoadError($load_error, $diagnosis->{message});
		print STDERR "\nPress ENTER to exit.\n";
		<STDIN>;
		exit 1;
	} else {
		# Errors such as missing runtime dependencies, permission failures,
		# or a Perl built without DynaLoader cannot be repaired by rebuilding
		# XSTools. Preserve any installed bundle and show the loader's details.
		if (!$diagnosis->{canRebuild}) {
			_printLoadError($load_error, $diagnosis->{message});
			exit 1;
		}
		if ($diagnosis->{category} eq 'missing_library') {
			print STDERR "XSTools native library is missing; attempting to build it.\n";
		} else {
			my $target = defined $diagnosis->{libraryPath} ? " ($diagnosis->{libraryPath})" : '';
			print STDERR "XSTools native library$target could not be loaded; rebuilding for the active Perl ABI.\n";
		}
		eval {
			compile();
			boot();
		};
		if (my $rethrow = caught('XSTools::LoadException')) {
			my $rethrow_diagnosis = describeLoadError($rethrow->wrappedError(), $rethrow->osError());
			_printLoadError($rethrow->wrappedError(), $rethrow_diagnosis->{message});
			exit 1;
		} elsif (my $ce = caught('XSTools::CompileException')) {
			print STDERR "Error: " . $ce->error() . "\n";
			exit 1;
		} elsif (caught('XSTools::CompilationInterrupted')) {
			exit 1;
		} elsif (caught('XSTools::MakefileNotFound')) {
			print STDERR "Makefile not found. Please check your installation.\n";
			exit 1;
		} elsif ($@) {
			die $@;
		}
	}
} elsif ($@) {
	die $@;
}

1;
