#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../..", "$RealBin/../../deps", "$RealBin/../../auto/XSTools", "$RealBin/../../..";

package Utils::TextReaderTest;

use strict;
use warnings;

use Test::More;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Utils::TextReader;

sub start {
	my $data_dir = File::Spec->catdir(dirname(abs_path(__FILE__)), '..', 'data');
	subtest '!include support' => sub {
		my $reader = Utils::TextReader->new( File::Spec->catfile($data_dir, 'parent.txt') );

		is( $reader->readLine, "parent A\n" );
		is( $reader->readLine, "child\n" );
		is( $reader->readLine, "parent B\n" );
		is( $reader->readLine, "a\n" );
		is( $reader->readLine, "child\n" );
		is( $reader->readLine, "parent C\n" );
		is( $reader->readLine, undef );

		is( $reader->eof, 1 );
		done_testing();
	};

	subtest 'hide_includes=0' => sub {
		my $reader = Utils::TextReader->new( File::Spec->catfile($data_dir, 'parent.txt'), { hide_includes => 0 } );

		is( $reader->readLine, "parent A\n" );
		is( $reader->readLine, "!include child.txt\n" );
		is( $reader->readLine, "child\n" );
		is( $reader->readLine, "parent B\n" );
		is( $reader->readLine, "!include child/a.txt\n" );
		is( $reader->readLine, "a\n" );
		is( $reader->readLine, "!include ../child.txt\n" );
		is( $reader->readLine, "child\n" );
		is( $reader->readLine, "parent C\n" );
		is( $reader->readLine, undef );

		is( $reader->eof, 1 );
		done_testing();
	};

	subtest 'process_includes=0' => sub {
		my $reader = Utils::TextReader->new( File::Spec->catfile($data_dir, 'parent.txt'), { process_includes => 0 } );

		is( $reader->readLine, "parent A\n" );
		is( $reader->readLine, "!include child.txt\n" );
		is( $reader->readLine, "parent B\n" );
		is( $reader->readLine, "!include child/a.txt\n" );
		is( $reader->readLine, "parent C\n" );
		is( $reader->readLine, undef );

		is( $reader->eof, 1 );
		done_testing();
	};

	subtest '!include_create_if_missing support' => sub {
		my $reader = Utils::TextReader->new( File::Spec->catfile($data_dir, 'create_if_missing.txt') );

		# Make sure the referenced child doesn't exist.
		my $missing_child = File::Spec->catfile($data_dir, 'create_if_missing_child.txt');
		unlink $missing_child;
		ok( !-e $missing_child );

		# Processing the file should create the referenced child.
		$reader->readLine while !$reader->eof;
		ok( -e $missing_child );
		done_testing();
	};
}

Utils::TextReaderTest->start();
Test::More::done_testing();
