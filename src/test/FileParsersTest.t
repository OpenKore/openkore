#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

# Unit test for FileParsers
package FileParsersTest;
use strict;

use Test::More;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use List::MoreUtils;
use FileParsers;
use Globals;
use Misc;
use File::Copy;
use File::Temp qw(tempfile);

use constant NOT_CONFIGURED_ITEM => 'Random Item';

sub start {
	my $test_dir = dirname(abs_path(__FILE__));
	my $data_dir = File::Spec->catdir($test_dir, 'data');
	subtest 'FileParsers' => sub { SKIP: {
		binmode STDOUT, ':utf8';
		binmode STDERR, ':utf8';

		my $items = do {
			use utf8;
			{
				501 => q(Red Potion),
				512 => q(Apple),
				528 => q(Monster's Feed),
				1207 => q(Main Gauche),
				1208 => q(Main Gauche),
				2784 => q(Caixinha "Noite Feliz"),
				12080 => q(Коктейль 'Дыхание дракона'),
				12153 => q(Bowman Scroll 1),
			}
		};

		my $itemSlotCount = {qw(
			1207 3
			1208 4
		)};

		subtest 'tables' => sub {
			for ('items.txt') {
				parseROLUT(File::Spec->catfile($test_dir, $_), \%items_lut);
				is_deeply(\%items_lut, $items, 'items.txt');
			}

			for ('itemslotcounttable.txt') {
				parseROLUT(File::Spec->catfile($test_dir, $_), \%itemSlotCount_lut);
				is_deeply(\%itemSlotCount_lut, $itemSlotCount, $_);
			}
			done_testing();
		} or skip 'failed to load tables', 1;

		subtest 'monsters_table.txt' => sub {
			my ($fh, $filename) = tempfile();
			print {$fh} join("\n",
				"ID\tName\tLevel\tHp\tAttackRange\tSkillRange\tAttackDelay\tAttackMotion\tSize\tRace\tElement\tElementLevel\tChaseRange\tAi\tisAIMode_Aggressive\tisAIMode_Looter\tisAIMode_Assist\tisAIMode_CanMove\tisAIMode_CastSensorIdle\tisAIMode_CastSensorChase\tisAIMode_MVP\tisAIMode_KnockbackImmune\tisAIMode_Detector\tisAIMode_TakesFixed_1_Damage_Melee\tisAIMode_TakesFixed_1_Damage_Ranged\tisAIMode_TakesFixed_1_Damage_Magic\tisAIMode_TakesFixed_1_Damage_None",
				"1002\tPoring\t1\t55\t1\t10\t1872\t672\tMedium\tPlant\tWater\t1\t12\t02\t0\t1\t0\t1\t0\t0\t0\t0\t0\t0\t0\t0\t0",
				"1038\tGolden Thief Bug\t78\t114480\t1\t10\t1736\t936\tLarge\tUndead\tHoly\t4\t14\t03\t0\t0\t1\t1\t0\t0\t0\t0\t0\t0\t0\t0\t0",
				"2000\tBroken Monster\t10\t100\t1\t10\t1000\t500\tSmall\tFormless\tNeutral\t1\t12\t99\t0\t2\t0\t1\t0\t0\t0\t0\t0\t0\t0\t0\t0",
			) . "\n";
			close $fh;

			my %monsters;
			parseMonstersTableFile($filename, \%monsters);

			is($monsters{1002}{Ai}, '02', 'parses Ai from tab-separated format');
			is($monsters{1002}{Name}, 'Poring', 'parses Name from column 2');
			is($monsters{1002}{isAIMode_Looter}, 1, 'parses precomputed looter flag');
			is($monsters{1002}{isAIMode_CanMove}, 1, 'parses precomputed can-move flag');
			is($monsters{1038}{Name}, 'Golden Thief Bug', 'parses Name with spaces');
			is($monsters{1038}{isAIMode_Assist}, 1, 'parses assist flag');
			ok(!exists $monsters{2000}, 'drops invalid monster rows instead of partially parsing them');

			unlink $filename;
			done_testing();
		};

		subtest 'item_hand_type.txt' => sub {
			my ($fh, $filename) = tempfile();
			print {$fh} join("\n",
				'# itemID AegisName type',
				'1813 Kaiser_Knuckle Knuckle',
				'2112 Novice_Guard Shield',
				'broken line',
				'badid Another_Item Dagger',
			) . "\n";
			close $fh;

			my %hand_types;
			parseItemHandTypeTable($filename, \%hand_types);

			is($hand_types{1813}{itemID}, 1813, 'parses item ID');
			is($hand_types{1813}{aegisName}, 'Kaiser_Knuckle', 'parses AegisName');
			is($hand_types{1813}{type}, 'Knuckle', 'parses weapon type');
			is($hand_types{2112}{type}, 'Shield', 'parses shield type');
			ok(!exists $hand_types{badid}, 'drops invalid rows');

			unlink $filename;
			done_testing();
		};

		# 502 - unknown item
		my %item_names = map {$_ => itemName({nameID => $_, cards => pack('v*', (0)x4)})} 502, keys %items_lut;
		my @item_names_part = map {[map {$item_names{$_}} @$_]} List::MoreUtils::part {$_ == 1208} keys %item_names;

		subtest 'items_control.txt' => sub {
			parseItemsControl(File::Spec->catfile($test_dir, 'items_control.txt'), \%items_control);

			is(items_control(NOT_CONFIGURED_ITEM)->{keep}, 9, 'all');
			is(items_control($_,$_)->{keep}, 2, $_) for @{$item_names_part[0]};
			is(items_control($_,$_)->{keep}, 22, $_) for @{$item_names_part[1]};
			done_testing();
		};


		subtest 'teleport_items.txt' => sub {
			my %teleport_items;
			parseTeleportItems(File::Spec->catfile($test_dir, 'teleport_items.txt'), \%teleport_items);
			is_deeply([sort keys %teleport_items], ['list'], 'stores only list structure for teleport items');
			is(scalar @{$teleport_items{list}}, 4, 'parses entries');
			is($teleport_items{list}[0]{itemID}, 22508, 'itemID');
			is($teleport_items{list}[0]{destMap}, 'moc_para01', 'destMap');
			is($teleport_items{list}[0]{destX}, 171, 'destX');
			is($teleport_items{list}[0]{destY}, 115, 'destY');
			is($teleport_items{list}[0]{maxLevel}, 0, 'parses explicit maxLvl');
			is($teleport_items{list}[0]{timeoutSec}, 1200, 'timeoutSec');
			is($teleport_items{list}[0]{dynamicPortalGroupBlock}, 'EdenPortalExit', 'parses teleport item dynamic portal block');
			is($teleport_items{list}[1]{mode}, 'random', 'supports comma syntax');
			is($teleport_items{list}[1]{maxLevel}, 99, 'parses maxLvl syntax');
			is($teleport_items{list}[2]{requiredEquipSlot}, 'midHead', 'preserves required equip slot case from table');
			is($teleport_items{list}[2]{requiredEquipItemID}, 15385, 'parses required equip item id');
			is($teleport_items{list}[3]{maxLevel}, 1200, 'single optional numeric is maxLvl by positional syntax');
			is($teleport_items{list}[3]{timeoutSec}, 0, 'timeoutSec defaults to 0 when omitted');
			done_testing();
		};

		subtest 'teleport_items_invalid.txt' => sub {
			my %teleport_items;
			parseTeleportItems(File::Spec->catfile($test_dir, 'teleport_items_invalid.txt'), \%teleport_items);
			is_deeply([sort keys %teleport_items], ['list'], 'invalid file still keeps list-only structure');
			is(scalar @{$teleport_items{list}}, 1, 'ignores malformed entries and keeps only valid ones');
			is($teleport_items{list}[0]{itemID}, 602, 'valid control line itemID');
			is($teleport_items{list}[0]{mode}, 'respawn', 'valid control line mode');
			is($teleport_items{list}[0]{timeoutSec}, 120, 'valid control line timeoutSec');
			done_testing();
		};

		subtest 'npc_shops.txt' => sub {
			my ($fh, $filename) = tempfile();
			print {$fh} join("\n",
				'npcmap,npcx,npcy,item1id:item1price,item2id:item2price,etc',
				'prontera,100,200,501:10,502:50,503:180',
				'alberta_in,182,97,611:40',
				'ignoreme,bad,x,501:10',
			) . "\n";
			close $fh;

			my %npc_shops;
			parseNPCShops($filename, \%npc_shops);

			is_deeply([sort keys %npc_shops], ['list'], 'stores only list structure for npc shops');
			is(scalar @{$npc_shops{list}}, 2, 'parses valid shop rows only');
			is($npc_shops{list}[0]{map}, 'prontera', 'parses map');
			is($npc_shops{list}[0]{x}, 100, 'parses x');
			is($npc_shops{list}[0]{y}, 200, 'parses y');
			is(scalar @{$npc_shops{list}[0]{items}}, 3, 'parses item list');
			is($npc_shops{list}[0]{items}[1]{itemID}, 502, 'parses item ID');
			is($npc_shops{list}[0]{items}[1]{price}, 50, 'parses item price');
			is($npc_shops{list}[0]{itemsByID}{503}, 180, 'builds itemsByID lookup');
			is($npc_shops{list}[1]{map}, 'alberta_in', 'keeps basename-normalized map names');

			unlink $filename;
			done_testing();
		};

		subtest 'npc_shops_instance_map_normalization' => sub {
			my ($fh, $filename) = tempfile();
			print {$fh} "0021\@cata,20,30,602:1000\n";
			close $fh;

			my %npc_shops;
			parseNPCShops($filename, \%npc_shops);

			is($npc_shops{list}[0]{map}, '1@cata', 'normalizes instance map names through Field::nameToBaseName');

			unlink $filename;
			done_testing();
		};

		subtest 'updateNPCShopFile' => sub {
			my ($fh, $filename) = tempfile();
			print {$fh} join("\n",
				'npcmap,npcx,npcy,item1id:item1price,item2id:item2price,etc',
				'prontera,100,200,501:10,502:50',
				'alberta_in,182,97,611:40',
			) . "\n";
			close $fh;

			updateNPCShopFile($filename, 'prontera', 100, 200, [
				{itemID => 501, price => 12},
				{itemID => 503, price => 180},
			]);
			updateNPCShopFile($filename, 'geffen', 50, 60, [
				{itemID => 601, price => 99},
			]);
			updateNPCShopFile($filename, 'alberta_in', 182, 97, []);

			my %npc_shops;
			parseNPCShops($filename, \%npc_shops);

			is(scalar @{$npc_shops{list}}, 2, 'updates existing shops, appends new shops, and removes emptied shops');
			is($npc_shops{list}[0]{itemsByID}{501}, 12, 'replaces stale prices for existing shops');
			is($npc_shops{list}[0]{itemsByID}{503}, 180, 'writes updated item lists for existing shops');
			is($npc_shops{list}[1]{map}, 'geffen', 'adds new shop rows when missing');
			is($npc_shops{list}[1]{items}[0]{price}, 99, 'stores new shop price');

			unlink $filename;
			done_testing();
		};

		subtest 'pickupitems.txt' => sub {
			parseDataFile_lc(File::Spec->catfile($test_dir, 'pickupitems.txt'), \%pickupitems);

			is(pickupitems(NOT_CONFIGURED_ITEM), 1, 'all');
			is(pickupitems($_), 2, $_) for grep {!/Bowman Scroll 1/} @{$item_names_part[0]};
			is(pickupitems($_), -1, $_) for @{$item_names_part[1]};
			done_testing();
		};

		subtest 'priority.txt' => sub {
			parsePriority(File::Spec->catfile($data_dir, 'priority.txt'), \%priority);

			is($priority{hydra}, 4, 'stores named monsters');
			is($priority{1096}, 3, 'stores monster IDs');
			is($priority{all}, 2, 'stores all fallback in list order');
			is(Misc::monsterPriority('Angeling', 1096), 3, 'prefers ID over name');
			is(Misc::monsterPriority('Hydra', 1053), 4, 'falls back to name when ID is missing');
			is(Misc::monsterPriority('Poring', 1002), 2, 'uses all for unlisted monsters');
			is(Misc::monsterPriority('Eclipse', 1093), 1, 'entries after all stay below the fallback');
			done_testing();
		};

		subtest 'writeDataFileIntact preserves optional includes' => sub {
			my ($fh, $filename) = tempfile(DIR => $data_dir, UNLINK => 1);
			print {$fh} "!include_create_if_missing child.txt\n";
			close $fh;

			my %config;
			parseConfigFile($filename, \%config);
			writeDataFileIntact($filename, \%config);
			open my $saved, '<', $filename or die $!;
			is(<$saved>, "!include_create_if_missing child.txt\n", 'keeps the optional include path');
			close $saved;
			done_testing();
		};

		subtest 'writeDataFileIntact' => sub {
			my $config = {};
			my $write_config = File::Spec->catfile($data_dir, 'write_config.txt');
			my $write_config_out = File::Spec->catfile($data_dir, 'write_config.out.txt');
			parseConfigFile($write_config, $config);

			my $expected = {
				parent_child_unchanged => 2,
				parent_child_changed => 2,
				block_0 => 'a',
				block_0_test => 1,
				block_1 => 'b',
				block_1_test => 2,
				leading => 'tab a',
				no_val_unchanged => undef,
				no_val_changed => undef,
				child_unchanged => 1,
				child_changed => 1,
				# TODO: Fix this? Not allowing tabs between key and value is probably a bug.
				"tab\ta" => undef,
			};
			is_deeply($config, $expected);

			$config->{parent_child_changed}++;
			$config->{block_0} = 'A';
			$config->{block_0_test}++;
			$config->{block_1} = 'B';
			$config->{block_1_test}++;
			$config->{no_val_changed}++;
			$config->{child_changed}++;

            File::Copy::cp $write_config => $write_config_out;
			writeDataFileIntact($write_config_out, $config);

			my $reader = Utils::TextReader->new( $write_config_out, { hide_includes => 0 } );
			is( $reader->readLine, "parent_child_unchanged 2\n" );
			is( $reader->readLine, "parent_child_changed 3\n" );
			is( $reader->readLine, "block A {\n" );
			is( $reader->readLine, "\ttest 2\n" );
			is( $reader->readLine, "}\n" );
			is( $reader->readLine, "!include write_config_a.txt\n" );
			is( $reader->readLine, "parent_child_unchanged 2\n" );
			is( $reader->readLine, "parent_child_changed 2\n" );
			is( $reader->readLine, "block b {\n" );
			is( $reader->readLine, "  test 2\n" );
			is( $reader->readLine, "}\n" );
			is( $reader->readLine, "child_unchanged 1\n" );
			is( $reader->readLine, "child_changed 1\n" );
			is( $reader->readLine, "leading tab a\n" );
			is( $reader->readLine, "leading tab a\n" );
			is( $reader->readLine, "tab\ta\n" );
			is( $reader->readLine, "no_val_unchanged\n" );
			is( $reader->readLine, "no_val_changed 1\n" );
			is( $reader->readLine, "child_changed 2\n" );
			is( $reader->readLine, "parent_child_changed 3\n" );
			is( $reader->eof, 1 );

			unlink $write_config_out;
			done_testing();
		};
	}
		subtest 'control file regex matching' => sub {
			my $write_tmp = sub {
				my ($name, $content) = @_;
				my $path = File::Spec->catfile($test_dir, $name);
				open my $fh, '>', $path or die "open $path: $!";
				print $fh $content;
				close $fh;
				return $path;
			};

			my @errors;
			no warnings 'redefine';
			local *FileParsers::error = sub { push @errors, $_[0]; };

			my $ic_file = $write_tmp->('tmp_regex_items.txt', join("\n",
				'all 9 0 0 0 0',
				'501 5 0 0 0 0',
				'Red Potion 7 0 0 0 0',
				'/\D+ Potion$/ 3 1 0 0 0 # inline comment',
				'/Potion$/ 4 0 0 0 0',
				'/a\/b/i 8 0 0 0 0',
				'/[unclosed/ 6 0 0 0 0',
				'/(?{1})/ 6 0 0 0 0',
				'',
			));
			my %saved_ic = %items_control;
			parseItemsControl($ic_file, \%items_control);
			is(scalar(@errors), 2, 'invalid regexes logged and skipped');
			is(items_control('Red Potion', 501)->{keep}, 7, 'exact name overrides id and regex');
			is(items_control('Unknown Potion', 501)->{keep}, 5, 'exact id overrides regex');
			is(items_control('White Potion', 504)->{keep}, 3, 'first matching regex with \D wins');
			is(items_control('Potion', 999)->{keep}, 4, 'later regex matches when earlier fails');
			is(items_control('A/B Item', 998)->{keep}, 8, 'escaped slash matches literal slash');
			is(items_control('Jellopy', 909)->{keep}, 9, 'falls back to all');
			is(exists $items_control{'white potion'}, '', 'cache does not pollute items_control hash');
			is(scalar(grep { m{^/} } keys %items_control), 0, 'regex keys stay out of items_control hash');

			$write_tmp->('tmp_regex_items.txt', "all 1 0 0 0 0\n");
			parseItemsControl($ic_file, \%items_control);
			is(items_control('White Potion', 504)->{keep}, 1, 'reload clears old items regexes and cache');
			%items_control = %saved_ic;
			unlink $ic_file;

			my $mc_file = $write_tmp->('tmp_regex_mon.txt', join("\n",
				'all 0 0 0',
				'1002 3 0 0',
				'Drops 1 0 0',
				'/^poring 1$/i 4 0 0',
				'/^Poring/i 2 0 0 # trailing comment',
				'',
			));
			my %saved_mc = %mon_control;
			parseMonControl($mc_file, \%mon_control);
			is(mon_control('Drops', 1113)->{attack_auto}, 1, 'mon exact name wins');
			is(mon_control('Other', 1002)->{attack_auto}, 3, 'mon exact id wins');
			is(mon_control('Poring 1', 2000)->{attack_auto}, 4, 'mon regex with space and digit matches');
			is(mon_control('Poring', 2001)->{attack_auto}, 2, 'mon regex matches case-insensitively');
			is(mon_control('Lunatic', 1063)->{attack_auto}, 0, 'mon falls back to all');

			$write_tmp->('tmp_regex_mon.txt', "all 0 0 0\n");
			parseMonControl($mc_file, \%mon_control);
			is(mon_control('Poring', 2001)->{attack_auto}, 0, 'reload clears old mon regexes and cache');
			%mon_control = %saved_mc;
			unlink $mc_file;

			my $pk_file = $write_tmp->('tmp_regex_pickup.txt', join("\n",
				'all 1',
				'Fabre Card 2',
				'4003 -1',
				'/card #1/i 2',
				'/.* Card/ 0 # falsy value',
				'',
			));
			my %saved_pk = %pickupitems;
			parseDataFile_lc($pk_file, \%pickupitems);
			is(pickupitems('Fabre Card', 4002), 2, 'pickup exact name overrides regex');
			is(pickupitems('Pupa Card', 4003), -1, 'pickup exact id overrides regex');
			is(pickupitems('Card #1', 9001), 2, 'pickup preserves # inside regex pattern');
			is(pickupitems('Poring Card', 4001), 0, 'pickup preserves falsy 0 regex result');
			is(pickupitems('Jellopy', 909), 1, 'pickup falls back to all');
			is(exists $pickupitems{'poring card'}, '', 'cache does not pollute pickupitems hash');

			$write_tmp->('tmp_regex_pickup.txt', "all 1\n");
			parseDataFile_lc($pk_file, \%pickupitems);
			is(pickupitems('Poring Card', 4001), 1, 'reload clears old pickup regexes and cache');
			%pickupitems = %saved_pk;
			unlink $pk_file;

			done_testing();
		};
	done_testing();
	}
	
}

FileParsersTest->start();
Test::More::done_testing();
