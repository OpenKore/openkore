#########################################################################
#  OpenKore - Config File Parsers
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#
#  $Revision$
#  $Id$
#
#########################################################################
##
# MODULE DESCRIPTION: Configuration file parsers
#
# This module contains functions for parsing an writing config/* and
# tables/* files.

package FileParsers;

use strict;
use File::Spec;
use Exporter;
use base qw(Exporter);
#use utf8;
use Carp;
use Text::Balanced qw(extract_delimited);
use Scalar::Util qw(refaddr weaken);

use Utils;
use Utils::TextReader;
use Plugins;
use Settings;
use Globals qw(%equipSlot_rlut);
use Log qw(warning error debug);
use Translation qw/T TF/;

our @EXPORT = qw(
	parseMonstersTableFile
	parseAchievementFile
	parseAttendanceRewards
	parseArrayFile
	parseAvoidControl
	parseChatResp
	parseConfigFile
	parseDataFile
	parseDataFile_lc
	parseDataFile2
	parseEmotionsFile
	parseItemsControl
	parseItemHandTypeTable
	parseList
	parseNPCs
	parseNPCShops
	parseNoTeleportMaps
	parseMonControl
	parsePortals
	parsePortalsLOS
	parsePortalsCommands
	parsePortalsSpawns
	parsePortalsAirship
	parsePriority
	parseResponses
	parseRecvpackets
	parseROLUT
	parseRODescLUT
	parseROSlotsLUT
	parseROQuestsLUT
	parseSectionedFile
	parseShopControl
	parseSkillsSPLUT
	parseTimeouts
	parseTeleportItems
	parseWaypoint
	parseItemStackLimit
	processUltimate
	writeDataFile
	writeDataFileIntact
	writeDataFileIntact2
	writePortalsLOS
	writeSectionedFileIntact
	updateMonsterLUT
	updatePortalLUT
	updatePortalLUT2
	updateNPCLUT
	updateNPCShopFile
);

##
# parseMonstersTableFile(file, monsters)
# file: Filename to parse
# monsters: Return hash
#
# Parses a monster DB file in the format:
# ID Name Level HP AttackRange SkillRange AttackDelay AttackMotion Size Race
# Element ElementLevel ChaseRange Ai isAIMode_*...
sub parseMonstersTableFile {
	my $file = shift;
	my $r_hash = shift;

	undef %{$r_hash};

	my $reader = new Utils::TextReader($file);
	my @expected_columns = qw(
		ID
		Name
		Level
		Hp
		AttackRange
		SkillRange
		AttackDelay
		AttackMotion
		Size
		Race
		Element
		ElementLevel
		ChaseRange
		Ai
		isAIMode_Aggressive
		isAIMode_Looter
		isAIMode_Assist
		isAIMode_CanMove
		isAIMode_CastSensorIdle
		isAIMode_CastSensorChase
		isAIMode_MVP
		isAIMode_KnockbackImmune
		isAIMode_Detector
		isAIMode_TakesFixed_1_Damage_Melee
		isAIMode_TakesFixed_1_Damage_Ranged
		isAIMode_TakesFixed_1_Damage_Magic
		isAIMode_TakesFixed_1_Damage_None
	);
	my %boolean_columns = map { $_ => 1 } @expected_columns[14 .. $#expected_columns];
	my %numeric_columns = map { $_ => 1 } qw(
		ID
		Level
		Hp
		AttackRange
		SkillRange
		AttackDelay
		AttackMotion
		ElementLevel
		ChaseRange
	);
	my %valid_size = map { $_ => 1 } qw(Small Medium Large);
	my %valid_race = map { $_ => 1 } qw(Formless Undead Brute Plant Insect Fish Demon Demi-Human Angel Dragon);
	my %valid_element = map { $_ => 1 } qw(Neutral Water Earth Fire Wind Poison Holy Shadow Ghost Undead);
	my %valid_ai = map { $_ => 1 } qw(
		01 02 03 04 05 06 07 08 09 10 11 12 13 17 19 20 21 24 25 26 27
		ABR_PASSIVE ABR_OFFENSIVE
	);
	my $line_number = 0;

	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line_number++;
		$line =~ s/^\s+|\s+$//g;

		next if $line eq '';
		next if $line =~ /^#/;

		my @fields = split /\t/, $line, -1;

		if (@fields == scalar(@expected_columns)
			&& join("\t", @fields) eq join("\t", @expected_columns)) {
			next;
		}

		if (@fields != scalar(@expected_columns)) {
			error TF(
				"%s: Invalid monsters_table entry at line %d: expected %d tab-separated columns, got %d. Dropping line.\n",
				$file, $line_number, scalar(@expected_columns), scalar(@fields)
			);
			next;
		}

		my %row;
		@row{@expected_columns} = @fields;

		my $id = $row{ID};
		if (!defined $id || $id !~ /^\d+$/) {
			error TF("%s: Invalid monsters_table entry at line %d: invalid ID '%s'. Dropping line.\n",
				$file, $line_number, defined $id ? $id : '');
			next;
		}

		my @errors;
		for my $column (@expected_columns) {
			if (!defined $row{$column} || $row{$column} eq '') {
				push @errors, "$column is empty";
				next;
			}

			if ($numeric_columns{$column} && $row{$column} !~ /^\d+$/) {
				push @errors, "$column='$row{$column}' is not numeric";
			} elsif ($boolean_columns{$column} && $row{$column} !~ /^(?:0|1)$/) {
				push @errors, "$column='$row{$column}' is not 0 or 1";
			}
		}

		push @errors, "Size='$row{Size}' is invalid" if !$valid_size{$row{Size}};
		push @errors, "Race='$row{Race}' is invalid" if !$valid_race{$row{Race}};
		push @errors, "Element='$row{Element}' is invalid" if !$valid_element{$row{Element}};
		push @errors, "Ai='$row{Ai}' is invalid" if !$valid_ai{uc $row{Ai}};

		if (@errors) {
			error TF(
				"%s: Invalid monsters_table entry at line %d for monster ID %s: %s. Dropping monster.\n",
				$file, $line_number, $id, join(', ', @errors)
			);
			delete $r_hash->{$id};
			next;
		}

		$r_hash->{$id}->{ID}                               = int($row{ID});
		$r_hash->{$id}->{Name}                             = $row{Name};
		$r_hash->{$id}->{Level}                            = int($row{Level});
		$r_hash->{$id}->{HP}                               = int($row{Hp});
		$r_hash->{$id}->{AttackRange}                      = int($row{AttackRange});
		$r_hash->{$id}->{SkillRange}                       = int($row{SkillRange});
		$r_hash->{$id}->{AttackDelay}                      = int($row{AttackDelay});
		$r_hash->{$id}->{AttackMotion}                     = int($row{AttackMotion});
		$r_hash->{$id}->{Size}                             = $row{Size};
		$r_hash->{$id}->{Race}                             = $row{Race};
		$r_hash->{$id}->{Element}                          = $row{Element};
		$r_hash->{$id}->{ElementLevel}                     = int($row{ElementLevel});
		$r_hash->{$id}->{ChaseRange}                       = int($row{ChaseRange});
		$r_hash->{$id}->{Ai}                               = uc $row{Ai};
		$r_hash->{$id}->{isAIMode_Aggressive}              = int($row{isAIMode_Aggressive});
		$r_hash->{$id}->{isAIMode_Looter}                  = int($row{isAIMode_Looter});
		$r_hash->{$id}->{isAIMode_Assist}                  = int($row{isAIMode_Assist});
		$r_hash->{$id}->{isAIMode_CanMove}                 = int($row{isAIMode_CanMove});
		$r_hash->{$id}->{isAIMode_CastSensorIdle}          = int($row{isAIMode_CastSensorIdle});
		$r_hash->{$id}->{isAIMode_CastSensorChase}         = int($row{isAIMode_CastSensorChase});
		$r_hash->{$id}->{isAIMode_MVP}                     = int($row{isAIMode_MVP});
		$r_hash->{$id}->{isAIMode_KnockbackImmune}         = int($row{isAIMode_KnockbackImmune});
		$r_hash->{$id}->{isAIMode_Detector}                = int($row{isAIMode_Detector});
		$r_hash->{$id}->{isAIMode_TakesFixed_1_Damage_Melee}  = int($row{isAIMode_TakesFixed_1_Damage_Melee});
		$r_hash->{$id}->{isAIMode_TakesFixed_1_Damage_Ranged} = int($row{isAIMode_TakesFixed_1_Damage_Ranged});
		$r_hash->{$id}->{isAIMode_TakesFixed_1_Damage_Magic}  = int($row{isAIMode_TakesFixed_1_Damage_Magic});
		$r_hash->{$id}->{isAIMode_TakesFixed_1_Damage_None}   = int($row{isAIMode_TakesFixed_1_Damage_None});
	}

	return 1;
}

##
# parseItemHandTypeTable(file, hand_types)
# file: Filename to parse
# hand_types: Return hash
#
# Parses an item hand type file in the format:
# itemID AegisName type
sub parseItemHandTypeTable {
	my ($file, $r_hash) = @_;

	undef %{$r_hash};

	my $reader = new Utils::TextReader($file);
	my $line_number = 0;
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line_number++;
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]//g;
		$line =~ s/^\s+|\s+$//g;
		next if $line eq '';
		next if $line =~ /^#/;

		$line =~ s/\s+#.*$//;
		my ($item_id, $aegis_name, $type) = split /\s+/, $line, 3;
		if (!defined $item_id || !defined $aegis_name || !defined $type) {
			error TF(
				"%s: Invalid item_hand_type entry at line %d: expected 3 whitespace-separated columns. Dropping line.\n",
				$file, $line_number
			);
			next;
		}

		if ($item_id !~ /^\d+$/) {
			error TF(
				"%s: Invalid item_hand_type entry at line %d: invalid item ID '%s'. Dropping line.\n",
				$file, $line_number, $item_id
			);
			next;
		}

		$r_hash->{$item_id} = {
			itemID    => int($item_id),
			aegisName => $aegis_name,
			type      => $type,
		};
	}

	return 1;
}

##
# parseAchievementFile(file, achievments)
# file: Filename to parse
# achievments: Return hash
#
# Parses a achievments file.
sub parseAchievementFile {
	my $file = shift;
	my $r_hash = shift;

	undef %{$r_hash};

	my $reader = new Utils::TextReader($file);
	my $current_id;

	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/^\s+|\s+$//g;
		if ( $line =~ /^\[(\d+)\]\s+\=\s+\{$/ ) {
			$current_id = $1;
			$r_hash->{$1}->{ID} = $1;
		} elsif ( $line =~ /^group\s+\=\s+\"(.*)\"\,$/ ) {
			$r_hash->{$current_id}->{group} = $1;
		} elsif ( $line =~ /^title\s+\=\s+\"(.*)\"\,$/ ) {
			$r_hash->{$current_id}->{title} = $1;
		} elsif ( $line =~ /^content\s+\=\s+\{\s+/ ) {
			if ( $line =~ /summary\s+\=\s+\"(.*)\"\,/ ) {
				$r_hash->{$current_id}->{summary} = $1;
			}
			if ( $line =~ /details\s+\=\s+\"(.*)\"/ ) {
				$r_hash->{$current_id}->{details} = $1;
			}
		} elsif ( $line =~ /^summary\s+\=\s+\"(.*)\"\,$/ ) {
			$r_hash->{$current_id}->{summary} = $1;
		} elsif ( $line =~ /^details\s+\=\s+\"(.*)\"/ ) {
			$r_hash->{$current_id}->{details} = $1;
		} elsif ( $line =~ /^reward\s+\=\s+\{/ ) {
			if ( $line =~ /buff\s+\=\s+(\d+)/ ) {
				$r_hash->{$current_id}->{rewards}->{buff} = $1;
			}
			if ( $line =~ /title\s+\=\s+(\d+)/ ) {
				$r_hash->{$current_id}->{rewards}->{title} = $1;
			}
			if ( $line =~ /item\s+\=\s+(\d+)/ ) {
				$r_hash->{$current_id}->{rewards}->{item} = $1;
			}
		}
	}

	return 1;
}

sub parseArrayFile {
	my $file = shift;
	my $r_array = shift;
	my $options = shift;
	undef @{$r_array};

	my @lines;
	my $reader = new Utils::TextReader($file, $options);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/[\r\n\x{FEFF}]//g;
		$line =~ s/\#$//g; # support msgstringtable.txt
		push @lines, $line;
	}
	@{$r_array} = scalar(@lines) + 1;
	my $i = 1;
	foreach (@lines) {
		$r_array->[$i] = $_;
		$i++;
	}
	return 1;
}

sub parseAvoidControl {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my ($key,@args,$args);
	my $reader = new Utils::TextReader($file);

	my $section = "";
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;

		next if ($line eq "");

		if ($line =~ /^\[(.*)\]$/) {
			$section = $1;
			next;

		} else {
			($key, $args) = lc($line) =~ /([\s\S]+?)[\s]+(\d+[\s\S]*)/;
			@args = split / /,$args;
			if ($key ne "") {
				$r_hash->{$section}{$key}{disconnect_on_sight} = $args[0];
				$r_hash->{$section}{$key}{teleport_on_sight} = $args[1];
				$r_hash->{$section}{$key}{disconnect_on_chat} = $args[2];
			}
		}
	}
	return 1;
}

sub parseChatResp {
	my $file = shift;
	my $r_array = shift;

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/[\r\n\x{FEFF}]//g;
		next if ($line eq "" || $line =~ /^#/);
		if ($line =~ /^first_resp_/) {
			Log::error(Translation::T("The chat_resp.txt format has changed. Please read News.txt and upgrade to the new format.\n"));
			return;
		}

		my ($key, $value) = split /\t+/, lc($line), 2;
		my @input = split /,+/, $key;
		my @responses = split /,+/, $value;

		foreach my $word (@input) {
			my %args = (
				word => $word,
				responses => \@responses
			);
			push @{$r_array}, \%args;
		}
	}
	return 1;
}
=pod
sub parseCommandsDescription {
	my $file = shift;
	my $r_hash = shift;
	my $no_undef = shift;

	undef %{$r_hash} unless $no_undef;
	my ($key, $commentBlock, $description);

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^[\s\t]*#/);
		$line =~ s/[\r\n]//g;	# Remove line endings
		$line =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
		$line =~ s/\s+$//g;	# Remove trailing whitespace
		next if ($line eq "");

		if (!defined $commentBlock && $line =~ /^\/\*/) {
			$commentBlock = 1;
			next;

		} elsif ($line =~ m/\*\/$/) {
			undef $commentBlock;
			next;

		} elsif (defined $commentBlock) {
			next;

		} elsif ($description) {
			$description = 0;
			push @{$r_hash->{$key}}, $line;

		} elsif ($line =~ /^\[(\w+)\]$/) {
			$key = $1;
			$description = 1;
			$r_hash->{$key} = [];

		} elsif ($line =~ /^(.*?)\t+(.*)$/) {
			push @{$r_hash->{$key}}, [$1, $2];

		} elsif ($line !~ /\t/) {	#if a console command is without any params
			push @{$r_hash->{$key}}, ["", $line];
		}

	}
	return 1;
}
=cut
sub parseConfigFile {
	my $file = shift;
	my $r_hash = shift;
	my $no_undef = shift;
	my $blocks = (shift) || {};

	undef %{$r_hash} unless $no_undef;
	my ($key, $value, $inBlock, $commentBlock);

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^[\s\t]*#/);
		$line =~ s/[\r\n]//g;	# Remove line endings
		$line =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
		$line =~ s/\s+$//g;	# Remove trailing whitespace

		if (index($line, '#') != -1) {
			warning T("Mid-line comments are not allowed in this file and therefore might cause problems.\n"), "parseConfigFile", 5;
			warning T("If the '#' found is not a comment, this can be ignored.\n"), "parseConfigFile", 5;
			warning TF("HERE: %s", $line), "parseConfigFile", 5;
		}

		next if ($line eq "");

		if (!defined $commentBlock && $line =~ /^\/\*/) {
			$commentBlock = 1;
			next;

		} elsif (defined $commentBlock && $line =~ m/\*\/$/) {
			undef $commentBlock;
			next;

		} elsif (defined $commentBlock) {
			next;

		} elsif (!defined $inBlock && $line =~ /{$/) {
			# Begin of block
			$line =~ s/ *{$//;
			($key, $value) = $line =~ /^(.*?)\s+(.*)/;
			$key = $line if ($key eq '');

			if (!exists $blocks->{$key}) {
				$blocks->{$key} = 0;
			} else {
				$blocks->{$key}++;
			}
			if ($key ne 'teleportAuto'){
				$inBlock = "${key}_$blocks->{$key}";
			} else {
				$inBlock = "${key}";
			}
			$r_hash->{$inBlock} = $value;

		} elsif (defined $inBlock && $line eq "}") {
			# End of block
			undef $inBlock;

		} else {
			# Option
			($key, $value) = $line =~ /^(.*?) (.*)/;
			if ($key eq "") {
				$key = $line;
				$key =~ s/ *$//;
			}
			#$value = $r_hash->{$1} if ($value =~ /^constant\.(.*)/);
			$key = "${inBlock}_${key}" if (defined $inBlock);

			if ($key eq "!include") {
				# Process special !include directives
				# The filename can be relative to the current file
				my $f = $value;
				if (!File::Spec->file_name_is_absolute($value) && $value !~ /^\//) {
					if ($file =~ /[\/\\]/) {
						$f = $file;
						$f =~ s/(.*)[\/\\].*/$1/;
						$f = File::Spec->catfile($f, $value);
					} else {
						$f = $value;
					}
				}
				if (-f $f) {
					my $ret = parseConfigFile($f, $r_hash, 1, $blocks);
					return $ret unless $ret;
				} else {
					error Translation::TF("%s: Include file not found: %s\n", $file, $f);
					return 0;
				}

			} else {
				$r_hash->{$key} = $value;
			}
		}
	}

	if ($inBlock) {
		error Translation::TF("%s: Unclosed { at EOF\n", $file);
		return 0;
	}
	return 1;
}

sub parseEmotionsFile {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my ($key, $word, $name);
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;

		($key, $word, $name) = $line =~ /^(\d+) (\S+) (.*)$/;

		if ($key ne "") {
			$$r_hash{$key}{command} = $word;
			$$r_hash{$key}{display} = $name;
		}
	}
	return 1;
}


sub parseDataFile {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my ($key,$value);
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;
		$line =~ s/\s*#.*// if ($file eq Settings::getControlFilename("routeweights.txt"));
		next unless length $line;
		($key, $value) = $line =~ /([\s\S]*) ([\s\S]*?)$/;
		if ($key ne "" && $value ne "") {
			$$r_hash{$key} = $value;
		}
	}
	return 1;
}

my %control_regexes;
our $has_control_regex = 0;

sub _clearControlRegexes {
	my ($r_hash) = @_;
	delete $control_regexes{refaddr($r_hash)};
	$has_control_regex = %control_regexes ? 1 : 0;
}

sub _addControlRegex {
	my ($r_hash, $raw_key, $value) = @_;
	my ($pattern) = $raw_key =~ m{^/(.*)/i?$};
	return unless defined $pattern;
	my $compiled = eval { qr/$pattern/i };
	if (!defined $compiled) {
		error TF("Invalid regex '%s' in control file: %s\n", $raw_key, $@);
		return;
	}
	my $addr = refaddr($r_hash);
	my $entry = $control_regexes{$addr};
	if (!$entry || !$entry->{hash} || refaddr($entry->{hash}) != $addr) {
		$entry = { hash => $r_hash, list => [], cache => {} };
		weaken($entry->{hash});
		$control_regexes{$addr} = $entry;
	}
	push @{$entry->{list}}, [$compiled, $value];
	%{$entry->{cache}} = ();
	$has_control_regex = 1;
}

sub matchControlRegex {
	my ($r_hash, $name) = @_;
	return undef unless defined $name;
	my $addr = refaddr($r_hash);
	my $entry = $control_regexes{$addr};
	return undef unless $entry && $entry->{hash} && refaddr($entry->{hash}) == $addr;
	my $lc_name = lc($name);
	return $entry->{cache}{$lc_name} if exists $entry->{cache}{$lc_name};
	my $matched;
	for my $rule (@{$entry->{list}}) {
		if ($name =~ $rule->[0]) {
			$matched = $rule->[1];
			last;
		}
	}
	%{$entry->{cache}} = () if keys %{$entry->{cache}} >= 4096;
	return $entry->{cache}{$lc_name} = $matched;
}

sub parseDataFile_lc {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	_clearControlRegexes($r_hash);
	my ($key,$value);
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;
		if ($line =~ m{^\s*(/(?:\\.|[^/\\])+/[i]?)\s+(.+)$}) {
			my ($regex_key, $regex_val) = ($1, $2);
			$regex_val =~ s/\s*#.*//;
			$regex_val =~ s/\s+$//;
			_addControlRegex($r_hash, $regex_key, $regex_val) if length $regex_val;
			next;
		}
		$line =~ s/\s*#.*// if ($file eq Settings::getControlFilename('pickupitems.txt') or $file eq Settings::getControlFilename("arrowcraft.txt"));
		next unless length $line;
		($key, $value) = $line =~ /([\s\S]*) ([\s\S]*?)$/;
		if ($key ne "" && $value ne "") {
			$$r_hash{lc($key)} = $value;
		}
	}
	return 1;
}

sub parseDataFile2 {
	my ($file, $r_hash) = @_;

	%{$r_hash} = ();
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		next if (length($line) == 0);

		my ($key, $value) = split / /, $line, 2;
		$key =~ s/^(0x[0-9a-f]+)$/hex $1/e;
		$r_hash->{$key} = $value;
	}
	close FILE;

	return 1;
}

sub parseList {
	my $file = shift;
	my $r_hash = shift;

	undef %{$r_hash};

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		chomp($line);
		$r_hash->{$line} = 1;
	}
	return 1;
}

sub parseNoTeleportMaps {
	my ($file, $r_hash) = @_;

	%{$r_hash} = ();
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]//g;
		$line =~ s/^\s+|\s+$//g;
		next if ($line eq '' || $line =~ /^#/);

		my ($map, $noteleport, $noreturn) = split /\s+/, $line, 3;
		next unless defined $map && $map ne '';

		# Allow a header row like: map noteleport noreturn
		next if (lc($map) eq 'map' && defined $noteleport && lc($noteleport) eq 'noteleport');

		$r_hash->{lc $map} = {
			noteleport => ($noteleport // 0) ? 1 : 0,
			noreturn   => ($noreturn   // 0) ? 1 : 0,
		};
	}

	return 1;
}

##
# parseShopControl(file, shop)
# file: Filename to parse
# shop: Return hash
#
# Parses a shop control file. The shop control file should have the shop title
# on its first line, followed by "$item\t$price\t$quantity" on subsequent
# lines. Blank lines, or lines starting with "#" are ignored. If $price
# contains commas, then they are checked for syntactical validity (e.g.
# "1,000,000" instead of "1,000,00") to protect the user from entering the
# wrong price. If $quantity is missing, all available will be sold.
#
# Example:
# My Shop!
# Poring Card	1,000
# Andre Card	1,000,000	3
# +8 Chain [3]	500,000
sub parseShopControl {
	my ($file, $shop) = @_;

	%{$shop} = ();
	my $reader = new Utils::TextReader($file);

	# Read shop items
	$shop->{items} = [];
	my $linenum = 0;
	my @errors = ();
	my $line;

	while (!$reader->eof()) {
		$line = $reader->readLine();
		$linenum++;
		chomp;
		$line =~ s/[\r\n\x{FEFF}]//g;
		next if $line =~ /^$/ || $line =~ /^#/;

		if (!$shop->{title_line}) {
			$shop->{title_line} = $line;
			next;
		}

		# Strip mid-line comments after parsing the shop title, so shops can use '#' in their titles
		$line =~ s/\s*#.*//;
		next unless length $line;

		my ($name, $price, $amount) = split(/\t+/, $line);
		$price =~ s/^\s+//g;
		$amount =~ s/^\s+//g;
		my $real_price = $price;
		$real_price =~ s/,//g;

		my ($priceMax, $priceCommas, $priceMaxCommas);
		if ($real_price =~ /\.\./) {
			($real_price, $priceMax) = split(/\.\./, $real_price, 2);
			($priceCommas, $priceMaxCommas) = split(/\.\./, $price, 2);
		}

		my $loc = Translation::TF("Line %s: Item '%s'", $linenum, $name);
		if ($real_price !~ /^[0-9]+$/ || (defined $priceMax && $priceMax !~ /^[0-9]+$/)) {
			push(@errors, Translation::TF("%s has non-integer price: %s", $loc, $price));
		} elsif (!defined $priceMax && ($price ne $real_price && formatNumber($real_price) ne $price) ||
				 defined $priceMax && ($priceCommas ne $real_price && formatNumber($real_price) ne $priceCommas ||
							   $priceMaxCommas ne $priceMax && formatNumber($priceMax) ne $priceMaxCommas))
		{
			push(@errors, Translation::TF("%s has incorrect comma placement in price: %s", $loc, $price));
		} elsif ($real_price < 0) {
			push(@errors, Translation::TF("%s has non-positive price: %s", $loc, $price));
		} elsif ($real_price > 1000000000 || (defined $priceMax && $priceMax > 1000000000)) {
			push(@errors, Translation::TF("%s has price over 1,000,000,000: %s", $loc, $price));
		} elsif (defined $priceMax && $priceMax < $real_price) {
			push(@errors, Translation::TF("%s has maximum price below minimum: %s", $loc, $price));
		} elsif ($amount > 30000) {
			push(@errors, Translation::TF("%s has amount over 30,000: %s", $loc, $amount));
		} else {
			push(@{$shop->{items}}, {name => $name, price => $real_price, priceMax => $priceMax, amount => $amount});
		}
	}

	if (@errors) {
		error Translation::TF("Errors were found in %s:\n", $file);
		foreach (@errors) { error("$_\n"); }
		error Translation::TF("Please correct the above errors and type 'reload %s'.\n", $file);
		return 0;
	}
	return 1;
}

sub parseItemsControl {
	my ($file, $r_hash) = @_;
	undef %{$r_hash};
	_clearControlRegexes($r_hash);
	my ($key, $args_text, %cache);

	my $reader = new Utils::TextReader($file);
	until ($reader->eof) {
		my $raw_line = $reader->readLine;
		$raw_line =~ s/\x{FEFF}//g;
		$raw_line =~ s/[\r\n]+$//;
		next if $raw_line =~ /^\s*#/;
		if ($raw_line =~ m{^\s*(/(?:\\.|[^/\\])+/[i]?)\s+(.*)$}) {
			my ($regex_key, $regex_args) = ($1, $2);
			$regex_args =~ s/#.*//;
			$regex_args =~ s/^\s+//;
			$regex_args =~ s/\s+$//;
			next unless length $regex_args;
			my @args = split /\s+/, $regex_args;
			my $val = $cache{$regex_args} ||= { map {$_ => shift @args} qw(keep storage sell cart_add cart_get) };
			_addControlRegex($r_hash, $regex_key, $val);
			next;
		}
		my $line = lc $raw_line;

		if($line =~ /^[\s0-9]+/) {
			($key, $args_text) = $line =~ /^(\d+)\s(.*)$/;
		} elsif(($key, $args_text) = extract_delimited($line) and $key) {
			$key =~ s/^.|.$//g;
			$args_text =~ s/^\s+//;
		} else {
			$line =~ s/#.*//;
			chomp $line;
			my @reverseString = reverse(split(//, $line));
			my $separator = length $line;

			foreach my $c (@reverseString) {
				last if $c =~ /[^\s0-9]/;
				--$separator;
			}

			$args_text = substr($line, $separator);
			$args_text =~ s/^\s+//;
			$key = substr($line, 0, $separator);
		}

		next if $key =~ /^$/;
		$args_text =~ s/#.*//;
		chomp $args_text;
		my @args = split /\s+/, $args_text;
		# Cache similar entries to save memory.
		$r_hash->{$key} = $cache{$args_text} ||= { map {$_ => shift @args} qw(keep storage sell cart_add cart_get) };
	}
	return 1;
}

sub parseNPCs {
	my $file = shift;
	my $r_hash = shift;
	my ($i, $string);
	undef %{$r_hash};
	my ($key, $value, @args);
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\cM|\cJ//g;
		$line =~ s/^\s+|\s+$//g;
		next if $line =~ /^#/ || $line eq '';
		#izlude 135 78 Charfri
		my ($map,$x,$y,$name) = split /\s+/, $line,4;
		next unless $name;
		$$r_hash{"$map $x $y"} = $name;
	}
	return 1;
}

sub parseNPCShops {
	my ($file, $r_hash) = @_;

	%{$r_hash} = ();
	$r_hash->{list} = [];
	my $field_loaded = eval { require Field; 1 };

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]//g;
		$line =~ s/^\s+|\s+$//g;
		next if ($line eq '' || $line =~ /^#/);
		next if $line =~ /^npcmap,npcx,npcy,/i;

		my ($map, $x, $y, @item_specs) = split /,/, $line;
		if (!(defined $map && defined $x && defined $y && @item_specs)) {
			warning TF("[parseNPCShops] Skipping malformed shop line in %s: %s\n", $file, $line);
			next;
		}
		if (!($x =~ /^-?\d+$/ && $y =~ /^-?\d+$/)) {
			warning TF("[parseNPCShops] Skipping shop line with invalid coordinates in %s: %s\n", $file, $line);
			next;
		}

		my $original_map = $map;
		$map = (Field::nameToBaseName(undef, $map))[0] if $field_loaded && defined $map;
		debug TF("[parseNPCShops] Normalized map '%s' -> '%s' for line: %s\n", $original_map, $map, $line), "parseMsg", 2
			if defined $original_map && defined $map && $original_map ne $map;

		my @items;
		my %items_by_id;
		for my $item_spec (@item_specs) {
			if (!(defined $item_spec && $item_spec =~ /^(\d+):(-?\d+)$/)) {
				warning TF("[parseNPCShops] Ignoring malformed item spec '%s' in %s line: %s\n",
					(defined $item_spec ? $item_spec : 'undef'), $file, $line);
				next;
			}

			my $item = {
				itemID => int($1),
				price  => int($2),
			};
			push @items, $item;
			$items_by_id{$item->{itemID}} = $item->{price};
		}

		if (!@items) {
			warning TF("[parseNPCShops] Skipping shop line with no valid items in %s: %s\n", $file, $line);
			next;
		}

		push @{$r_hash->{list}}, {
			map       => $map,
			x         => int($x),
			y         => int($y),
			items     => \@items,
			itemsByID => \%items_by_id,
		};
	}

	return 1;
}

sub parseMonControl {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	_clearControlRegexes($r_hash);
	my ($key,@args,$args);

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;
		if ($line =~ m{^\s*(/(?:\\.|[^/\\])+/[i]?)\s+(.+)$}) {
			my ($regex_key, $regex_args) = ($1, $2);
			$regex_args =~ s/\s*#.*//;
			$regex_args =~ s/\s+$//;
			next unless length $regex_args;
			my @rargs = split /\s+/, $regex_args;
			my %entry = (
				attack_auto => $rargs[0],
				teleport_auto => $rargs[1],
				teleport_search => $rargs[2],
				skillcancel_auto => $rargs[3],
				attack_lvl => $rargs[4],
				attack_jlvl => $rargs[5],
				attack_hp => $rargs[6],
				attack_sp => $rargs[7],
				weight => $rargs[8],
			);
			_addControlRegex($r_hash, $regex_key, \%entry);
			next;
		}
		$line =~ s/\s*#.*//;
		next unless length $line;

		if ($line =~ /\t/) {
			($key, $args) = split /\t+/, lc($line);
		} else {
			($key, $args) = lc($line) =~ /([\s\S]+?) ([\-\d\.]+[\s\S]*)/;
		}

		@args = split / /, $args;
		if ($key ne "") {
			$r_hash->{$key}{attack_auto} = $args[0];
			$r_hash->{$key}{teleport_auto} = $args[1];
			$r_hash->{$key}{teleport_search} = $args[2];
			$r_hash->{$key}{skillcancel_auto} = $args[3];
			$r_hash->{$key}{attack_lvl} = $args[4];
			$r_hash->{$key}{attack_jlvl} = $args[5];
			$r_hash->{$key}{attack_hp} = $args[6];
			$r_hash->{$key}{attack_sp} = $args[7];
			$r_hash->{$key}{weight} = $args[8];
		}
	}
	return 1;
}

sub parsePortals {
	my $file = shift;
	my $r_hash = shift;
	my $r_array = shift;
	undef %{$r_hash};
	undef @{$r_array};
	Log::debug("[parsePortals] Loading portals file: $file\n", "calc_map_route");
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		next if $line =~ /^#/;
		$line =~ s/\cM|\cJ//g;
		$line =~ s/\s+/ /g;
		$line =~ s/^\s+|\s+$//g;
		$line =~ s/(.*)[\s\t]+#.*$/$1/;

		if ($line =~ /^([\w|@|-]+)\s(\d{1,3})\s(\d{1,3})\s([\w|@|-]+)\s(\d{1,3})\s(\d{1,3})\s?(.*)/) {
		my ($source_map, $source_x, $source_y, $dest_map, $dest_x, $dest_y, $misc) = ($1, $2, $3, $4, $5, $6, $7);
			my $portal = "$source_map $source_x $source_y";
			my $dest = "$dest_map $dest_x $dest_y";
			my $dynamicPortalGroup;
			my $dynamicPortalGroupBlock;
			while ($misc =~ s/(?:^|\s)\[(\^?)([A-Za-z0-9_]+)\](?=\s|$)/ /) {
				if ($1 && $1 eq '^') {
					$dynamicPortalGroupBlock = $2;
				} else {
					$dynamicPortalGroup = $2;
				}
			}
			$misc =~ s/\s+/ /g;
			$misc =~ s/^\s+|\s+$//g;
			$$r_hash{$portal}{'source'}{'map'} = $source_map;
			$$r_hash{$portal}{'source'}{'x'} = $source_x;
			$$r_hash{$portal}{'source'}{'y'} = $source_y;
			$$r_hash{$portal}{'dest'}{$dest}{'map'} = $dest_map;
			$$r_hash{$portal}{'dest'}{$dest}{'x'} = $dest_x;
			$$r_hash{$portal}{'dest'}{$dest}{'y'} = $dest_y;
			$$r_hash{$portal}{'dest'}{$dest}{dynamicPortalGroup} = $dynamicPortalGroup if defined $dynamicPortalGroup;
			$$r_hash{$portal}{'dest'}{$dest}{dynamicPortalGroupBlock} = $dynamicPortalGroupBlock if defined $dynamicPortalGroupBlock;

			Log::debug("[parsePortals] Portal [$source_map $source_x $source_y] > [$dest_map $dest_x $dest_y] has dynamic portal group: $dynamicPortalGroup\n", "calc_map_route", 2) if defined $dynamicPortalGroup;
			Log::debug("[parsePortals] Portal [$source_map $source_x $source_y] > [$dest_map $dest_x $dest_y] has dynamic portal group block: $dynamicPortalGroupBlock\n", "calc_map_route", 2) if defined $dynamicPortalGroupBlock;
			$$r_hash{$portal}{dest}{$dest}{enabled} = 1; # is available permanently (can be used when calculating a route)
			#$$r_hash{$portal}{dest}{$dest}{active} = 1; # TODO: is available right now (otherwise, wait until it becomes available)
			if ($misc =~ /^(\d+)\s(\d)\s(.*)$/) { # [cost] [allow_ticket] [talk sequence]
				$$r_hash{$portal}{'dest'}{$dest}{'cost'} = $1;
				$$r_hash{$portal}{'dest'}{$dest}{'allow_ticket'} = $2;
				$$r_hash{$portal}{'dest'}{$dest}{'steps'} = $3;
			} elsif ($misc =~ /^(\d+)\s(.*)$/) { # [cost] [talk sequence]
				$$r_hash{$portal}{'dest'}{$dest}{'cost'} = $1;
				$$r_hash{$portal}{'dest'}{$dest}{'allow_ticket'} = 0;
				$$r_hash{$portal}{'dest'}{$dest}{'steps'} = $2;
			} else { # [talk sequence]
				$$r_hash{$portal}{'dest'}{$dest}{'cost'} = 0;
				$$r_hash{$portal}{'dest'}{$dest}{'allow_ticket'} = 0;
				$$r_hash{$portal}{'dest'}{$dest}{'steps'} = $misc;
			}
		}

	}
	return 1;
}

sub parsePortalsCommands {
	my $file = shift;
	my $r_hash = shift;
	my $r_array = shift;
	undef %{$r_hash};
	undef @{$r_array};
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		next if $line =~ /^#/;
		$line =~ s/\cM|\cJ//g;
		$line =~ s/\s+/ /g;
		$line =~ s/^\s+|\s+$//g;
		$line =~ s/(.*)[\s\t]+#.*$/$1/;

		if ($line =~ /^(\@go\s\d{1,3})\s([\w|@|-]+)\s(\d{1,3})\s(\d{1,3})/) {
			my ($command, $dest_map, $dest_x, $dest_y) = ($1, $2, $3, $4);
			my $portal = $command;
			my $dest = "$dest_map $dest_x $dest_y";
			$$r_hash{$dest}{'dest'}{$dest}{'command'} = $portal;
			$$r_hash{$dest}{'dest'}{$dest}{'map'} = $dest_map;
			$$r_hash{$dest}{'dest'}{$dest}{'x'} = $dest_x;
			$$r_hash{$dest}{'dest'}{$dest}{'y'} = $dest_y;
			$$r_hash{$dest}{dest}{$dest}{enabled} = 1; # is available permanently (can be used when calculating a route)
		}
	}
	return 1;
}

sub parsePortalsSpawns {
	my $file = shift;
	my $r_hash = shift;
	my $r_array = shift;
	undef %{$r_hash};
	undef @{$r_array};
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		next if $line =~ /^#/;
		$line =~ s/\cM|\cJ//g;
		$line =~ s/\s+/ /g;
		$line =~ s/^\s+|\s+$//g;
		$line =~ s/(.*)[\s\t]+#.*$/$1/;

		if ($line =~ /^savepoint\s+"([\w-]+)"\s*,\s*(\d+)\s*,\s*(\d+)\s*;$/) {
			my ($dest_map, $dest_x, $dest_y) = ($1, $2, $3);
			my $dest = "$dest_map $dest_x $dest_y";
			$$r_hash{$dest}{'dest'}{$dest}{'map'} = $dest_map;
			$$r_hash{$dest}{'dest'}{$dest}{'x'} = $dest_x;
			$$r_hash{$dest}{'dest'}{$dest}{'y'} = $dest_y;
			$$r_hash{$dest}{dest}{$dest}{enabled} = 1; # is available permanently (can be used when calculating a route)
		}
	}
	return 1;
}

sub parsePortalsAirship {
	my $file = shift;
	my $r_hash = shift;
	my $r_array = shift;
	undef %{$r_hash};
	undef @{$r_array};
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		next if $line =~ /^#/;
		$line =~ s/\cM|\cJ//g;
		$line =~ s/\s+/ /g;
		$line =~ s/^\s+|\s+$//g;
		$line =~ s/(.*)[\s\t]+#.*$/$1/;

		#airpship "airplane_01","We are heading to Izlude.","izlude",200,73;
		if ($line =~ /^airpship\s+"([\w-]+)"\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*"([^"]+)"\s*,\s*"([\w-]+)"\s*,\s*(\d+)\s*,\s*(\d+)\s*(,\s*(.+)\s*)?;$/) {
			my ($source_map, $source_x, $source_y, $message, $dest_map, $dest_x, $dest_y, $steps) = ($1, $2, $3, $4, $5, $6, $7, $9);
			my $portal = "$source_map $source_x $source_y";
			my $dest = "$dest_map $dest_x $dest_y";
			$$r_hash{$portal}{'source'}{'map'} = $source_map;
			$$r_hash{$portal}{'source'}{'x'} = $source_x;
			$$r_hash{$portal}{'source'}{'y'} = $source_y;
			$$r_hash{$portal}{'dest'}{$dest}{'map'} = $dest_map;
			$$r_hash{$portal}{'dest'}{$dest}{'x'} = $dest_x;
			$$r_hash{$portal}{'dest'}{$dest}{'y'} = $dest_y;
			$$r_hash{$portal}{'dest'}{$dest}{'message'} = $message;
			$$r_hash{$portal}{'dest'}{$dest}{enabled} = 1; # is available permanently (can be used when calculating a route)
			if (defined $steps && $steps) {
				$$r_hash{$portal}{'dest'}{$dest}{'steps'} = $steps;
			}
			#$$r_hash{$portal}{'dest'}{$dest}{active} = 0;
		}
	}
	return 1;
}

sub parsePortalsLOS {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my $key;
	open FILE, "<", $file;
	foreach (<FILE>) {
		s/\x{FEFF}//g;
		next if (/^#/);
		s/[\r\n]//g;
		s/\s+/ /g;
		s/\s+$//g;
		my @args = split /\s/, $_;
		if (@args) {
			my $map = shift @args;
			my $x = shift @args;
			my $y = shift @args;
			for (my $i = 0; $i < @args; $i += 4) {
				$$r_hash{"$map $x $y"}{"$args[$i] $args[$i+1] $args[$i+2]"} = $args[$i+3];
			}
		}
	}
	close FILE;
	return 1;
}

sub parsePriority {
	my $file = shift;
	my $r_hash = shift;
	return unless my $reader = new Utils::TextReader($file);
	undef %{$r_hash};

	my @lines;
	while (!$reader->eof()) {
			push @lines, $reader->readLine();
	}
	my $pri = $#lines;
	foreach (@lines) {
		s/\x{FEFF}//g;
		next if (/^#/);
		s/[\r\n]//g;
		s/\s*#.*//;
		next unless length;
		$$r_hash{lc($_)} = $pri + 1;
		$pri--;
	}
	return 1;
}

sub parseResponses {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my ($i, $key,$value);
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		($key, $value) = $line =~ /([\s\S]*?) ([\s\S]*)$/;
		if ($key ne "" && $value ne "") {
			$i = 0;
			while ($$r_hash{"$key\_$i"} ne "") {
				$i++;
			}
			$$r_hash{"$key\_$i"} = $value;
		}
	}
	return 1;
}

sub parseROLUT {
	my ($file, $r_hash, $flag, $ext) = @_;

	my %ret = (
		file => $file,
		hash => $r_hash
	    );
	Plugins::callHook('FileParsers::ROLUT', \%ret);
	return if ($ret{return});

	undef %{$r_hash};
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/[\r\n\x{FEFF}]//g;
		next if (length($line) == 0 || $line =~ /^\/\// || ($ext && $line !~ /$ext#/));

		my ($id, $name) = split /$ext#/, $line, 3;
		if ($id ne "" && $name ne "") {
			$name =~ s/_/ /g unless ($flag == 1);
			$name =~ s/^\s+|\s+$//g;
			$r_hash->{$id} = $name;
		}
	}
	return 1;
}

sub parseRODescLUT {
	my ($file, $r_hash) = @_;

	my %ret = (
		file => $file,
		hash => $r_hash
	    );
	Plugins::callHook('FileParsers::RODescLUT', \%ret);
	return if ($ret{return});

	undef %{$r_hash};
	my $ID;
	my $IDdesc;
	my $reader = Utils::TextReader->new($file, { hide_comments => 0 });
	until ($reader->eof) {
		$_ = $reader->readLine;
		s/\r//g;
		if (/^#/) {
			$$r_hash{$ID} = $IDdesc;
			undef $ID;
			undef $IDdesc;
		} elsif (!$ID) {
			($ID) = /([\s\S]+)#/;
		} else {
			$IDdesc .= $_;
			$IDdesc =~ s/\^......//g;
			$IDdesc =~ s/_/--------------/g;
		}
	}
	return 1;
}

sub parseROSlotsLUT {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my $ID;
	open FILE, $file;
	foreach (<FILE>) {
		if (!$ID) {
			($ID) = /(\d+)#/;
		} else {
			($$r_hash{$ID}) = /(\d+)#/;
			undef $ID;
		}
	}
	close FILE;
	return 1;
}

sub parseROQuestsLUT {
	my ($file, $r_hash) = @_;

	my %ret = (
		file => $file,
		hash => $r_hash,
	);
	Plugins::callHook ('FileParsers::ROQuestsLUT', \%ret);
	return if $ret{return};

	undef %{$r_hash};
	my ($data, $flag);
	my $reader = Utils::TextReader->new($file, { hide_comments => 0 });
	until ($reader->eof) {
		$_ = $reader->readLine;
		s/\r//g;
		if (/^(\d+)#([^#]*)#([A-Z_]*)#([A-Z_]*)#/) {
			$data = {
				id => $1,
				title => $2,
				image => $3,
				unknown1 => $4,
			};
		} elsif (defined $data and /^([^#]*)#/) {
			unless (defined $data->{summary}) {
				$data->{summary} = $1;
				$data->{summary} =~ s/\^......//g;
			} else {
				$data->{objective} = $1;
				$flag = 1;
			}
		}

		if ($flag) {
			$$r_hash{$data->{id}} = $data;
			undef $data; undef $flag;
		}
	}

	return 1;
}

sub parseRecvpackets {
	my ($file, $r_hash) = @_;

	%{$r_hash} = ();
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		next if (length($line) == 0);

		my ($packetID, $length, $minLength, $repeat, $function) = split /\s+/, $line, 5;
		$packetID =~ s/^(0x[0-9a-f]+)$/hex $1/e;
		$r_hash->{$packetID}{length} = $length;
		$r_hash->{$packetID}{minLength} = $minLength;
		$r_hash->{$packetID}{repeat} = $repeat; # unused
		$r_hash->{$packetID}{function} = $function; # can be used as description instead of packetdescriptions.txt, if defined.
		#use Log 'warning';
		#warning $r_hash->{$key}." ".$key."\n";
	}
	close FILE;

	return 1;
}

sub parseSectionedFile {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my $reader = new Utils::TextReader($file);

	my $section = "";
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s+$//g;
		next if ($line eq "");

		if ($line =~ /^\[(.*)\]$/i) {
			$section = $1;
			next;
		} else {
			my ($key, $value);
			if ($line =~ / /) {
				($key, $value) = $line =~ /^(.*?) (.*)/;
			} else {
				$key = $line;
			}
			$r_hash->{$section}{$key} = $value;
		}
	}
	return 1;
}

sub parseSkillsSPLUT {
	my $file = shift;
	my $r_hash = shift;
	undef %{$r_hash};
	my $ID;
	my $i;
	$i = 1;
	open(FILE, "< $file");
	foreach (<FILE>) {
		if (/^\@/) {
			undef $ID;
			$i = 1;
		} elsif (!$ID) {
			($ID) = /([\s\S]+)#/;
		} else {
			($$r_hash{$ID}{$i++}) = /(\d+)#/;
		}
	}
	close FILE;
	return 1;
}

sub parseTeleportItems {
	my ($file, $r_hash) = @_;
	undef %{$r_hash};
	$r_hash->{list} = [];
	Log::debug("[parseTeleportItems] Loading teleport items file: $file\n", "calc_map_route");

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]//g;
		$line =~ s/^\s+|\s+$//g;
		next if ($line eq '' || $line =~ /^#/);
		$line =~ s/\s*#.*$//;
		$line =~ s/,/ /g;
		my $dynamicPortalGroup;
		my $dynamicPortalGroupBlock;
		while ($line =~ s/(?:^|\s)\[(\^?)([A-Za-z0-9_]+)\](?=\s|$)/ /) {
			if ($1 && $1 eq '^') {
				$dynamicPortalGroupBlock = $2;
			} else {
				$dynamicPortalGroup = $2;
			}
		}
		$line =~ s/\s+/ /g;
		$line =~ s/^\s+|\s+$//g;
		my @args = grep { length } split /\s+/, $line;

		if (@args < 6) {
			warning TF("Invalid teleport item entry at %s: %s\n", $file, $line);
			next;
		}

		my ($itemID, $mode, $dest_map, $dest_x, $dest_y, $min_level, @optional_args) = @args;
		my $max_level = 0;
		my $timeout_sec = 0;
		my ($required_equip_slot, $required_equip_item_id);
		my $invalid_entry = 0;

		if (@optional_args) {
			# Strict positional optional syntax:
			# [maxLvl] [timeoutSec] [requiredEquipSlot requiredEquipItemID]
			if (@optional_args >= 1) {
				$max_level = shift @optional_args;
			}
			if (@optional_args >= 1) {
				$timeout_sec = shift @optional_args;
			}
			if (@optional_args >= 2) {
				($required_equip_slot, $required_equip_item_id) = splice(@optional_args, 0, 2);
			}

			if (@optional_args) {
				warning TF("Invalid teleport item entry at %s: unexpected trailing optional argument(s): %s\n", $file, join(' ', @optional_args));
				$invalid_entry = 1;
			}

			if (defined $required_equip_slot xor defined $required_equip_item_id) {
				warning TF("Invalid teleport item entry at %s: equipment requirement must include slot and itemID: %s\n", $file, $line);
				$invalid_entry = 1;
			}
		}

		next if $invalid_entry;

		unless ($itemID =~ /^\d+$/ && $dest_x =~ /^-?\d+$/ && $dest_y =~ /^-?\d+$/ && $min_level =~ /^\d+$/ && $max_level =~ /^\d+$/ && $timeout_sec =~ /^\d+$/) {
			warning TF("Invalid teleport item entry at %s: expected numeric values for item/coords/levels/timeout: %s\n", $file, $line);
			next;
		}
		if (defined $required_equip_slot && (!defined $required_equip_item_id || $required_equip_item_id !~ /^\d+$/)) {
			warning TF("Invalid teleport item entry at %s: required equip item id must be numeric: %s\n", $file, $line);
			next;
		}
		if (defined $required_equip_slot) {
			my $valid_slot = 0;
			for my $known_slot (keys %equipSlot_rlut) {
				next unless defined $known_slot;
				if ($known_slot =~ /^\Q$required_equip_slot\E$/i) {
					$valid_slot = 1;
					last;
				}
			}

			if (!$valid_slot) {
				warning TF("Invalid teleport item entry at %s: required equip slot is not recognized ($required_equip_slot): %s\n", $file, $line);
				next;
			}
		}

		$mode = lc $mode;
		if ($mode !~ /^(?:any|random|respawn|warp)$/) {
			warning TF("Invalid teleport item entry at %s: unrecognized mode '%s', defaulting to 'any': %s\n", $file, $mode, $line);
			$mode = 'any';
		}

		my $entry = {
			itemID => int($itemID),
			mode => $mode,
			destMap => $dest_map,
			destX => int($dest_x),
			destY => int($dest_y),
			minLevel => int($min_level),
			maxLevel => int($max_level),
			timeoutSec => int($timeout_sec),
		};
		$entry->{dynamicPortalGroup} = $dynamicPortalGroup if defined $dynamicPortalGroup;
		$entry->{dynamicPortalGroupBlock} = $dynamicPortalGroupBlock if defined $dynamicPortalGroupBlock;

		if (defined $required_equip_slot && defined $required_equip_item_id) {
			$entry->{requiredEquipSlot} = $required_equip_slot;
			$entry->{requiredEquipItemID} = int($required_equip_item_id);
		}

		Log::debug(
			"[parseTeleportItems] Item [$entry->{itemID}] -> [$entry->{destMap} $entry->{destX} $entry->{destY}] has dynamic portal group: $dynamicPortalGroup\n",
			"calc_map_route",
			2,
		) if defined $dynamicPortalGroup;
		Log::debug(
			"[parseTeleportItems] Item [$entry->{itemID}] -> [$entry->{destMap} $entry->{destX} $entry->{destY}] has dynamic portal group block: $dynamicPortalGroupBlock\n",
			"calc_map_route",
			2,
		) if defined $dynamicPortalGroupBlock;

		push @{$r_hash->{list}}, $entry;
	}

	return 1;
}

sub parseTimeouts {
	my $file = shift;
	my $r_hash = shift;
	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		next if ($line =~ /^#/);
		$line =~ s/[\r\n]//g;
		$line =~ s/\s*#.*//;
		next unless length $line;

		my ($key, $value) = $line =~ /([\s\S]+?) ([\s\S]*?)$/;
		my @args = split (/ /, $value);
		if ($key ne "") {
			$$r_hash{$key}{'timeout'} = $args[0];
		}
	}
	return 1;
}

sub parseWaypoint {
	my $file = shift;
	my $r_array = shift;
	@{$r_array} = ();

	open FILE, "< $file";
	foreach (<FILE>) {
		s/\x{FEFF}//g;
		next if (/^#/ || /^$/);
		s/[\r\n]//g;

		my @items = split / +/, $_;
		my %point = (
			map => $items[0],
			x => $items[1],
			y => $items[2]
		);
		push @{$r_array}, \%point;
	}
	close FILE;
	return 1;
}

sub parseItemStackLimit {
	my ($file, $r_hash) = @_;
	my $reader = Utils::TextReader->new($file);

	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]//g;
		$line =~ s/#.*$//g;
		$line =~ s/^\s+//g;

		next unless length $line;

		my ($ID, $stack, $mask) = split /\s+/, $line;

		next unless $mask;

		for (my $i = 1; $i < 16; $i = $i << 1) {
			next unless $mask & $i;
			$r_hash->{$ID}->{$i} = $stack;
		}
	}

	return 1;
}

##
# parseAttendanceRewards(file, attendance_rewards)
# file: Filename to parse
# attendance_rewards: Return hash
#
# Parses a attendance_rewards file. The attendance_rewards file should have the start time
# on its first line, should have end time on its second line followed by "$day\t$item_id\t$amount" on subsequent
# lines. Blank lines, or lines starting with "#" are ignored.
#
# Example:
# start 20200212
# end 20200311
# 1 14553 5
# 2 14556 5
# 3 14559 5
sub parseAttendanceRewards {
	my ($file, $attendance_rewards) = @_;

	%{$attendance_rewards} = ();
	my $reader = new Utils::TextReader($file);

	# start attendance rewards vars
	$attendance_rewards->{period} = ();
	$attendance_rewards->{items} = ();
	my $line;

	while (!$reader->eof()) {
		$line = $reader->readLine();
		chomp;

		$line =~ s/[\r\n\x{FEFF}]//g;
		next if $line =~ /^$/ || $line =~ /^#/;

		# Strip mid-line comments
		$line =~ s/\s*#.*//;
		next unless length $line;

		if($line =~ /^start\s(\d+)/) {
			$attendance_rewards->{period}{start} = $1;
			next;
		} elsif ($line =~ /^end\s(\d+)/) {
			$attendance_rewards->{period}{end} = $1;
			next;
		}

		my ($day, $item_id, $amount) = split(/ /, $line);
		$item_id =~ s/^\s+//g;
		$amount =~ s/^\s+//g;

		$attendance_rewards->{items}{$day}{item_id} = $item_id;
		$attendance_rewards->{items}{$day}{amount} =  $amount;
	}

	return 1;
}


# The ultimate config file format. This function is a parser and writer in one.
# The config file can be divided in section, example:
#
#   foo 1
#   bar 2
#
#   [Options]
#   username me
#   password p
#
#   [Names]
#   joe
#   mike
#
# Sections can be treated as hashes or arrays. It's defined by $rules.
# If you want [Names] to be an array:
# %rule = (Names => 'list');
#
# processUltimate("file", \%hash, \%rule) returns:
# {
#   foo => 1,
#   bar => 2,
#   Options => {
#       username => 'me',
#       password => 'p';
#   },
#   Names => [
#       "joe",
#       "mike"
#   ]
# }
#
# When in write mode, this function will automatically add new keys and lines,
# while preserving comments.
sub processUltimate {
	my ($file, $hash, $rules, $writeMode) = @_;
	my $f;
	my $secname = '';
	my ($section, $rule, @lines, %written, %sectionsWritten);

	undef %{$hash} if (!$writeMode);
	if (-f $file) {
		my $reader = new Utils::TextReader($file);
		while (!$reader->eof()) {
			my $line = $reader->readLine();
			$line =~ s/\x{FEFF}//g;
			$line =~ s/[\r\n]//g;

			if ($line eq '' || $line =~ /^[ \t]*#/) {
				push @lines, $line if ($writeMode);
				next;
			}

			if ($line =~ /^\[(.+)\]$/) {
				# New section
				if ($writeMode) {
					# First, finish writing everything in the previous section
					my $h = (defined $section) ? $section : $hash;
					my @add;

					if ($rule ne 'list') {
						foreach my $key (keys %{$h}) {
							if (!$written{$key} && !ref($h->{$key})) {
								push @add, "$key $h->{$key}";
							}
						}

					} else {
						foreach (@{$h}) {
							push @add, $_ if (!$written{$_});
						}
					}

					# Add after the first non-empty line from the end
					my $linesFromEnd;
					for (my $i = @lines - 1; $i >= 0; $i--) {
						if ($lines[$i] ne '') {
							$linesFromEnd = @lines - $i - 1;
							for (my $j = $i + 1; $j < @lines; $j++) {
								delete $lines[$j];
							}
							push @lines, @add;
							for (my $j = 0; $j < $linesFromEnd; $j++) {
								push @lines, '';
							}
							last;
						}
					}
					undef %written;
				}

				# Parse the new section
				$secname = $1;
				$rule = $rules->{$secname};
				if ($writeMode) {
					$section = $hash->{$secname};
					push @lines, $line;
					$sectionsWritten{$secname} = 1;

				} else {
					if ($rule ne 'list') {
						$section = {};
					} else {
						$section = [];
					}
					$hash->{$secname} = $section;
				}

			} elsif ($rule ne 'list') {
				# Line is a key-value pair
				my ($key, $val) = split / /, $line, 2;
				my $h = (defined $section) ? $section : $hash;

				if ($writeMode) {
					# Delete line if value doesn't exist
					if (exists $h->{$key}) {
						if (!defined $h->{$key}) {
							push @lines, $key;
						} else {
							push @lines, "$key $h->{$key}";
						}
						$written{$key} = 1;
					}

				} else {
					$h->{$key} = $val;
				}

			} else {
				# Line is part of a list
				if ($writeMode) {
					# Add line only if it exists in the hash
					push @lines, $line if (defined(binFind($section, $line)));
					$written{$line} = 1;

				} else {
					push @{$section}, $line;
				}
			}
		}
	}

	if ($writeMode) {
		# Add stuff that haven't already been added
		my $h = (defined $section) ? $section : $hash;

		if ($rule ne 'list') {
			foreach my $key (keys %{$h}) {
				if (!$written{$key} && !ref($h->{$key})) {
					push @lines, "$key $h->{$key}";
				}
			}

		} else {
			foreach my $line (@{$h}) {
				push @lines, $line if (!$written{$line});
			}
		}

		# Write sections that aren't already in the file
		foreach my $section (keys %{$hash}) {
			next if (!ref($hash->{$section}) || $sectionsWritten{$section});
			push @lines, "", "[$section]";
			if ($rules->{$section} eq 'list') {
				push @lines, @{$hash->{$section}};
			} else {
				foreach my $key (keys %{$hash->{$section}}) {
					push @lines, "$key $hash->{$section}{$key}";
				}
			}
		}

		open($f, ">:utf8", $file);
		print $f join("\n", @lines) . "\n";
		close $f;
	}
	return 1;
}

sub writeDataFile {
	my $file = shift;
	my $r_hash = shift;
	my ($key,$value);
	open(FILE, ">>:utf8", $file);
	foreach (keys %{$r_hash}) {
		if ($_ ne "") {
			print FILE $_;
			print FILE " $$r_hash{$_}" if $$r_hash{$_} ne '';
			print FILE "\n";
		}
	}
	close FILE;
}

sub writeDataFileIntact {
	my $file = shift;
	my $r_hash = shift;
	# following args for recursive call (!include)
	my $blocks = {};
	my $diffs = {};

	my (@lines, $key, $value, $inBlock, $commentBlock);
	my $reader = new Utils::TextReader($file, { hide_includes => 0, hide_comments => 0 });
	while (!$reader->eof()) {
		my $current_file = $reader->currentFile;
		my $lines = $reader->readLine;
		$lines =~ s/[\r\n]//g;	# Remove line endings
		if ($lines =~ /^[\s\t]*#/ || $lines =~ /^[\s\t]*$/ || $lines =~ /^\s*!include(?:_create_if_missing)?(?:\s|$)/) {
			push @lines, $lines if $current_file eq $file;
			next;
		}
		$lines =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
		$lines =~ s/\s+$//g;	# Remove trailing whitespace

		if (!defined $commentBlock && $lines =~ /^\/\*/) {
			push @lines, "$lines" if $current_file eq $file;
			$commentBlock = 1;
			next;

		} elsif ($lines =~ m/\*\/$/) {
			push @lines, "$lines" if $current_file eq $file;
			undef $commentBlock;
			next;

		} elsif ($commentBlock) {
			push @lines, "$lines" if $current_file eq $file;
			next;

		} elsif (!defined $inBlock && $lines =~ /{$/) {
			# Begin of block
			$lines =~ s/ *{$//;
			($key, $value) = $lines =~ /^(.*?) (.*)/;
			$key = $lines if ($key eq '');

			if (!exists $blocks->{$key}) {
				$blocks->{$key} = 0;
			} else {
				$blocks->{$key}++;
			}
			if ($key ne 'teleportAuto'){
				$inBlock = "${key}_$blocks->{$key}";
			} else {
				$inBlock = "${key}";
			}

			my $line = $key;
			$line .= " $r_hash->{$inBlock}" if ($r_hash->{$inBlock} ne '');
			push @lines, "$line {" if $current_file eq $file;

		} elsif (defined $inBlock && $lines eq "}") {
			# End of block
			undef $inBlock;
			push @lines, "}" if $current_file eq $file;

		} else {
			# Option
			($key, $value) = $lines =~ /^(.*?) (.*)/;
			if ($key eq "") {
				$key = $lines;
				$key =~ s/ *$//;
			}
			if (defined $inBlock) {
				my $realKey = "${inBlock}_${key}";
				my $line = "\t$key";
				$line .= " $r_hash->{$realKey}" if ($r_hash->{$realKey} ne '');
				push @lines, $line if $current_file eq $file;
			} else {
				my $line = $key;
				$line .= " $r_hash->{$key}" if ($r_hash->{$key} ne '');
				push @lines, $line if $current_file eq $file;
				$diffs->{$key} = 1 if $current_file ne $file && $r_hash->{$key} ne $value;
				delete $diffs->{$key} if $current_file eq $file || $r_hash->{$key} eq $value;
			}
		}
	}
	close FILE;

	debug TF("Saving %s...\n", $file), 'writeFile';

	# options that are different in memory and file data, but defined in !include'd (read only) files
	foreach (sort keys %$diffs) {
		push @lines, $r_hash->{$_} ne '' ? "$_ $r_hash->{$_}" : "$_";
	}

	open FILE, ">:utf8", $file;
	print FILE join("\n", @lines) . "\n";
	close FILE;
}

sub writeDataFileIntact2 {
	my $file = shift;
	my $r_hash = shift;
	my $data = '';
	my (%inMain, %included);

	my $reader = new Utils::TextReader($file, { hide_includes => 0, hide_comments => 0 });
	while (!$reader->eof()) {
		my $main = $reader->currentFile eq $file;
		my $line = $reader->readLine();
		$line =~ s/\x{FEFF}//g;
		$line =~ s/[\r\n]+$//;
		my ($key, $rest) = $line =~ /^(\w+)(.*)/;
		if (!defined $key || !exists $r_hash->{$key}) {
			$data .= "$line\n" if $main;
			next;
		}
		my ($value) = $rest =~ /^ ([^ #]*)/;
		if (!$main) {
			$included{$key} = $value;
			next;
		}
		$inMain{$key} = 1;
		my $timeout = $r_hash->{$key}{timeout};
		if (($value // '') ne ($timeout // '')) {
			my ($comment) = $rest =~ /(\s*#.*)$/;
			$line = $key . (defined $timeout && length $timeout ? " $timeout" : '') . ($comment // '');
		}
		$data .= "$line\n";
	}
	foreach my $key (sort grep { !$inMain{$_} } keys %included) {
		my $timeout = $r_hash->{$key}{timeout};
		next if ($timeout // '') eq ($included{$key} // '');
		$data .= $key . (defined $timeout && length $timeout ? " $timeout" : '') . "\n";
	}
	undef $reader;
	open(FILE, ">:utf8", $file);
	print FILE $data;
	close FILE;
}

sub writePortalsLOS {
	my $file = shift;
	my $r_hash = shift;
	open(FILE, "+> $file");
	foreach my $key (sort keys %{$r_hash}) {
		next if (!$$r_hash{$key} || !(keys %{$$r_hash{$key}}));
		print FILE $key;
		foreach (keys %{$$r_hash{$key}}) {
			print FILE " $_ $$r_hash{$key}{$_}";
		}
		print FILE "\n";
	}
	close FILE;
}

sub writeSectionedFileIntact {
	my $file = shift;
	my $r_hash = shift;
	my $section = "";
	my @lines;

	my $reader = new Utils::TextReader($file);
	while (!$reader->eof()) {
		my $line = $reader->readLine();
		$line =~ s/[\r\n]//g;
		if ($line =~ /^#/ || $line =~ /^ *$/) {
			push @lines, $line;
			next;
		}

		if ($line =~ /^\[(.*)\]$/) {
			$section = $1;
			push @lines, $line;
		} else {
			my ($key, $value);
			if ($line =~ / /) {
				($key) = $line =~ /^(.*?) /;
			} else {
				$key = $line;
			}
			$value = $r_hash->{$section}{$key};
			push @lines, "$key $value";
		}
	}
	close FILE;

	open(FILE, ">:utf8", $file);
	print FILE join("\n", @lines) . "\n";
	close FILE;
}

sub updateMonsterLUT {
	my $file = shift;
	my $ID = shift;
	my $name = shift;
	open FILE, ">>:utf8", $file;
	print FILE "$ID $name\n";
	close FILE;
}

sub updatePortalLUT {
	my ($file, $sourceMap, $sourceX, $sourceY, $destMap, $destX, $destY) = @_;

	my $plugin_args = {file => $file, sourceMap => $sourceMap, sourceX => $sourceX, sourceY => $sourceY, destMap => $destMap, destX => $destX, destY => $destY};
	Plugins::callHook('updatePortalLUT', $plugin_args);

	unless ($plugin_args->{return}) {
		return replacePortalLUT($file, undef, undef, undef, undef, undef, undef,
			"$sourceMap $sourceX $sourceY $destMap $destX $destY");
	}

	return $plugin_args->{return};
}

#Add: NPC talk Sequence
sub updatePortalLUT2 {
	my ($file, $sourceMap, $sourceX, $sourceY, $destMap, $destX, $destY, $steps) = @_;

	my $plugin_args = {file => $file, sourceMap => $sourceMap, sourceX => $sourceX, sourceY => $sourceY, destMap => $destMap, destX => $destX, destY => $destY, steps => $steps};
	Plugins::callHook('updatePortalLUT2', $plugin_args);

	unless ($plugin_args->{return}) {
		return replacePortalLUT($file, undef, undef, undef, undef, undef, undef,
			"$sourceMap $sourceX $sourceY $destMap $destX $destY $steps");
	}

	return $plugin_args->{return};
}

sub replacePortalLUT {
	my ($file,
		$oldSourceMap, $oldSourceX, $oldSourceY,
		$oldDestMap, $oldDestX, $oldDestY,
		$new_line) = @_;
	return 0 unless defined $new_line;

	open my $fh, '<:utf8', $file or return 0;
	my @lines = <$fh>;
	close $fh;
	chomp @lines;

	my $desired_normalized = $new_line;
	$desired_normalized =~ s/^\s+|\s+$//g;

	my $old_regex;
	if (defined $oldSourceMap && defined $oldSourceX && defined $oldSourceY
		&& defined $oldDestMap && defined $oldDestX && defined $oldDestY) {
		$old_regex = qr/^(\s*)\Q$oldSourceMap\E\s+\Q$oldSourceX\E\s+\Q$oldSourceY\E\s+\Q$oldDestMap\E\s+\Q$oldDestX\E\s+\Q$oldDestY\E(\s.*)?$/;
	}

	my @new_lines;
	my $insert_at;
	my $line_to_insert = $new_line;
	for my $line (@lines) {
		if ($line =~ /^\s*#/ || $line =~ /^\s*$/) {
			push @new_lines, $line;
			next;
		}

		if ($old_regex && $line =~ $old_regex) {
			$insert_at = scalar @new_lines if !defined $insert_at;
			my $leading = $1 // '';
			my $trailing = $2 // '';
			$line_to_insert = $leading . $desired_normalized . $trailing if $line_to_insert eq $new_line;
			next;
		}

		my $normalized_line = $line;
		$normalized_line =~ s/^\s+|\s+$//g;
		if ($normalized_line eq $desired_normalized) {
			$insert_at = scalar @new_lines if !defined $insert_at;
			$line_to_insert = $line if $line_to_insert eq $new_line;
			next;
		}

		push @new_lines, $line;
	}

	$insert_at = scalar @new_lines if !defined $insert_at;
	splice(@new_lines, $insert_at, 0, $line_to_insert);

	my $original_serialized = join("\n", @lines);
	my $new_serialized = join("\n", @new_lines);
	if ($original_serialized eq $new_serialized) {
		return 2;
	}

	open my $wh, '>:utf8', $file or return 0;
	print {$wh} $new_serialized . "\n";
	close $wh;
	return 1;
}

sub updateNPCLUT {
	my ($file, $location, $name) = @_;
	return unless $name;
	open FILE, ">>:utf8", $file;
	print FILE "$location $name\n";
	close FILE;
}

sub updateNPCShopFile {
	my ($file, $map, $x, $y, $items) = @_;
	return unless defined $file && defined $map && defined $x && defined $y;
	return unless $x =~ /^-?\d+$/ && $y =~ /^-?\d+$/;
	my $field_loaded = eval { require Field; 1 };
	$map = (Field::nameToBaseName(undef, $map))[0] if $field_loaded && defined $map;

	my @serialized_items;
	for my $item (@{$items || []}) {
		next unless $item && defined $item->{itemID} && defined $item->{price};
		next unless $item->{itemID} =~ /^\d+$/ && $item->{price} =~ /^-?\d+$/;
		push @serialized_items, int($item->{itemID}) . ':' . int($item->{price});
	}

	return if !-f $file && !@serialized_items;

	my $header = 'npcmap,npcx,npcy,item1id:item1price,item2id:item2price,etc';
	my $updated_line = join(',', $map, int($x), int($y), @serialized_items);
	my @lines;

	if (-f $file && open(my $fh, '<:utf8', $file)) {
		@lines = <$fh>;
		close $fh;
	}

	my @output;
	my $has_header = 0;
	my $updated = 0;

	for my $line (@lines) {
		$line =~ s/[\r\n]+$//;

		my $compare = $line;
		$compare =~ s/\x{FEFF}//g;

		if ($compare =~ /^npcmap,npcx,npcy,/i) {
			next if $has_header;
			$has_header = 1;
			push @output, $line;
			next;
		}

		my ($existing_map, $existing_x, $existing_y) = split /,/, $compare, 4;
		if (
			defined $existing_map && defined $existing_x && defined $existing_y
			&& $existing_map eq $map
			&& $existing_x =~ /^-?\d+$/ && $existing_y =~ /^-?\d+$/
			&& int($existing_x) == int($x) && int($existing_y) == int($y)
		) {
			if (!$updated && @serialized_items) {
				push @output, $updated_line;
			}
			$updated = 1;
			next;
		}

		push @output, $line;
	}

	unshift @output, $header unless $has_header;
	push @output, $updated_line if @serialized_items && !$updated;

	open(my $fh, '>:utf8', $file) or return;
	print {$fh} join("\n", @output) . "\n";
	close $fh;
}

1;
