#!/usr/bin/env perl
# Win32 Perl script launcher
# This file is meant to be compiled by PerlApp. It acts like a mini-Perl interpreter.
#
# Your script's initialization and main loop code should be placed in a function
# called __start() in the main package. That function will be called by this
# launcher. The reason for this is that otherwise, the perl interpreter will be
# in "eval" all the time while running your script. It will break __DIE__ signal
# handlers that check for the value of $^S.
#
# If your script is run by this launcher, the environment variable INTERPRETER is
# set. Your script should call __start() manually if this environment variable is not
# set.
#
# example script:
# our $quit = 0;
#
# sub __start {
#	print "Hello world initialized.\n";
#	while (!$quit) {
#		...
#	}
# }
#
# __start() unless defined $ENV{INTERPRETER};
package StarterScript;
use FindBin;

if ($^O ne 'MSWin32') {
	# We are not on Windows, so tell the user about it
	print "\nThis file is meant to be compiled by PerlApp or PAR.\n";
	print "To run poseidon, execute src/Poseidon/poseidon.pl instead.\n\n";
	exit 1;
}


# PerlApp 6's @INC doesn't contain '.', so add it
my $hasCurrentDir;
foreach (@INC) {
	if ($_ eq ".") {
		$hasCurrentDir = 1;
		last;
	}
}
push @INC, "." if (!$hasCurrentDir);

if (0) {
	# Force PerlApp / PAR::Packer to include core/site modules required by Poseidon
	require base;
	require bytes;
	require lib;
	require integer;
	require warnings;
	require Exporter;
	require Fcntl;
	require Carp;
	require Text::Wrap;
	require Text::Balanced;
	require Time::HiRes;
	require IO::Socket::INET;
	require Getopt::Long;
	require Digest::MD5;
	require SelfLoader;
	require Data::Dumper;
	require Scalar::Util;
	require Win32;
	require Encode;
	require encoding;
	require Storable;
	require Compress::Zlib;
	require List::Util;
	require File::Glob;
	require File::Path;
	require Math::BigInt;
	require Math::BigInt::Calc;
}


if ($PerlApp::TOOL eq "PerlApp") {
	$ENV{INTERPRETER} = PerlApp::exe();
} elsif ($ENV{PAR_PROGNAME}) {
	$ENV{INTERPRETER} = $ENV{PAR_PROGNAME};
} else {
	print "Do not run start.pl directly! If you're using Perl then run poseidon.pl instead!\n";
	<STDIN>;
	exit 1;
}

my $file = (-e "./src/Poseidon/poseidon.pl") ? "./src/Poseidon/poseidon.pl" : "./poseidon.pl";
$0 = $file;
FindBin::again();

{
	package main;
	do $file;
}
if ($@) {
	print $@;
	print "\nPress ENTER to exit.\n";
	<STDIN>;
	exit 1;
} elsif (defined $ENV{INTERPRETER}) {
	main::__start() if defined(&main::__start);
}
