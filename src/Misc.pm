#########################################################################
#  OpenKore - Miscellaneous functions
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
# MODULE DESCRIPTION: Miscellaneous functions
#
# This module contains functions that do not belong in any other modules.
# The difference between Misc.pm and Utils.pm is that Misc.pm can have
# dependencies on other Kore modules.

package Misc;

use strict;
use Exporter;
use Carp::Assert;
use Data::Dumper;
use Scalar::Util qw(refaddr);
use Compress::Zlib;
use base qw(Exporter);
use utf8;

use Globals;
use Log qw(message warning error debug);
use Plugins;
use FileParsers;
use Settings qw(%sys);
use Utils;
use Utils::Assert;
use Skill;
use Field;
use Network;
use Network::Send ();
use AI;
use Actor;
use Actor::You;
use Actor::Player;
use Actor::Monster;
use Actor::Party;
use Actor::NPC;
use Actor::Portal;
use Actor::Pet;
use Actor::Slave;
use Actor::Unknown;
use Task;
use Time::HiRes qw(time usleep);
use Translation;
use Utils::Exceptions;
use Utils::PathFinding;

our @EXPORT = (
	# Config modifiers
	qw/auth
	configModify
	bulkConfigModify
	bulkSetTimeout
	setTimeout
	saveConfigFile/,

	# Debugging
	qw/debug_showSpots
	visualDump/,

	# Field math
	qw/calcRectArea2
	objectInsideSpell
	objectInsideCasting
	objectIsMovingTowards
	objectIsMovingTowardsPlayer
	get_dance_position/,

	# Inventory management
	qw/inInventory
	inventoryItemRemoved
	storageGet
	transferItems
	cardName
	itemName
	itemNameSimple
	itemNameToID
	itemNameToIDList
	containsItemNameToIDList/,

	# File Parsing and Writing
	qw/chatLog
	shopLog
	monsterLog
	playerLog
	deadLog
	searchStoreInfo/,

	# Logging
	qw/itemLog/,

	# OS specific
	qw/launchURL/,

	# Misc
	qw/
	actorAdded
	actorRemoved
	actorListClearing
	avoidGM_talk
	avoidList_talk
	avoidList_ID
	calcStat
	center
	charSelectScreen
	chatLog_clear
	checkAllowedMap
	checkFollowMode
	isMySlaveID
	isNotMySlaveID
	is_aggressive
	is_aggressive_slave
	checkMonsterCleanness
	slave_checkMonsterCleanness
	createCharacter
	deal
	dealAddItem
	drop
	dumpData
	getEmotionByCommand
	getIDFromChat
	getNPCName
	getPlayerNameFromCache
	getPortalDestName
	getResponse
	getSpellName
	headgearName
	itemLog_clear
	look
	lookAtPosition
	lookAtPositionNaturally
	getNaturalLookDirections
	getClosestWalls
	manualMove
	meetingPosition
	objectAdded
	objectRemoved
	items_control
	pickupitems
	mon_control
	monsterName
	positionNearPlayer
	positionNearPortal
	printItemDesc
	processNameRequestQueue
	quit
	offlineMode
	relog
	sendMessage
	setSkillUseTimer
	setPartySkillTimer
	setStatus
	countCastOn
	stripLanguageCode
	switchConfigFile
	updateDamageTables
	update_npc_shop_cache
	updatePlayerNameCache
	canUseTeleport
	isTeleportItemEquipRequirementSatisfied
	canTeleportItemEquipRequirementBeSatisfied
	tryEquipTeleportItemRequirement
	registerTeleportItemPendingUse
	clearTeleportItemPendingUse
	markTeleportItemUsed
	setTeleportItemCooldownFromRemainingSeconds
	top10Listing
	whenGroundStatus
	writeStorageLog
	getBestTarget
	isSafe
	isSafeActorQuery
	getActorNameSafe
	itemNameSimpleWithSlots
	get_closest_npc_shop_for_item
	sumByNameID_all
	isCellOccupied/,

	# Actor's Actions Text
	qw/attack_string
	skillCast_string
	skillUse_string
	skillUseLocation_string
	skillUseNoDamage_string
	status_string/,

	# AI Math
	qw/lineIntersection
	percent_hp
	percent_sp
	percent_ap
	percent_weight/,

	# Misc Functions
	qw/avoidGM_near
	avoidList_near
	compilePortals
	compilePortals_check
	refreshDynamicPortalGroups
	refreshDynamicPortalStates
	applyDynamicPortalStates
	getDynamicPortalDestinations
	hasMapCoords
	isRoutePointDefined
	isRoutePointReachableOnField
	isRouteSourceRemoved
	suspendRouteSource
	restoreSuspendedRouteSource
	portalExists
	portalExists2
	portalExistsAirship
	redirectXKoreMessages
	monKilled
	countMonsterKill
	getActorName
	getActorNames
	findPartyUserID
	getNPCInfo
	skillName
	checkSelfCondition
	checkPlayerCondition
	checkMonsterCondition
	makeShop
	openShop
	closeShop
	makeBuyerShop
	openBuyerShop
	closeBuyerShop
	inLockMap
	getAttackAutoModeForContext
	getAttackAutoMode
	getEffectiveAttackOnRoute
	parseReload
	setCharDeleteDate
	toBase62
	fromBase62
	solveItemLink
	solveMessage
	solveMSG
	get_lockMap_cell
	absunit
	print_callers
	autoNpcTalk/,

	# Npc buy and sell
	qw/cancelNpcBuySell
	completeNpcSell
	completeNpcBuy/,

	# Char login
	qw/CharacterLogin/,
	);


# use SelfLoader; 1;
# __DATA__

# sumByNameID_all
# Returns how many units of an item we own across inventory, cart and/or storage.
sub sumByNameID_all {
	my ($itemID, $useInventory, $useCart, $useStorage) = @_;
	
	my $total = 0;

	if ($useInventory && $char->inventory->isReady()) {
		$total += $char->inventory->sumByNameID($itemID, 1);
	}

	if ($useCart && $char->cart->isReady()) {
		$total += $char->cart->sumByNameID($itemID, 1);
	}

	if ($useStorage && $char->storage->wasOpenedThisSession()) {
		$total += $char->storage->sumByNameID($itemID, 1);
	}
	
	return $total;
}

sub _checkActorHash($$$$) {
	my ($name, $hash, $type, $hashName) = @_;
	foreach my $actor (values %{$hash}) {
		if (!UNIVERSAL::isa($actor, $type)) {
			die "$name\nUnblessed item in $hashName list:\n" .
				Dumper($hash);
		}
	}
}

sub _normalizeDynamicPortalSelection {
	my ($selection) = @_;
	return unless defined $selection;

	$selection =~ s/^\s+|\s+$//g;
	$selection =~ s/\s+/ /g;
	return if $selection eq '';

	my ($map, $x, $y) = split / /, $selection, 3;
	($map) = Field::nameToBaseName(undef, $map);
	$map = lc $map;

	if (defined $x && defined $y && $x =~ /^\d+$/ && $y =~ /^\d+$/) {
		return "$map $x $y";
	}

	return $map;
}

sub _dynamicPortalSelectionMatches {
	my ($selection, $destID) = @_;
	return 0 unless defined $selection && defined $destID;

	my ($map, $x, $y) = split / /, $destID, 3;
	my $normalizedDestID = join(' ', lc($map), $x, $y);
	return 1 if $selection eq $normalizedDestID;
	return 1 if $selection eq lc($map);
	return 0;
}

sub _isDynamicPortalConfigKey {
	my ($key) = @_;
	return 0 unless defined $key;

	foreach my $group (values %dynamicPortalGroups) {
		return 1 if defined $group->{config_key} && $group->{config_key} eq $key;
	}

	return 0;
}

sub refreshDynamicPortalStates {
	refreshDynamicPortalGroups();
	applyDynamicPortalStates();
}

sub refreshDynamicPortalGroups {
	%dynamicPortalGroups = ();

	foreach my $portal (keys %portals_lut) {
		foreach my $destID (keys %{$portals_lut{$portal}{dest}}) {
			my $dest = $portals_lut{$portal}{dest}{$destID};
			next unless $dest;
			next unless $dest->{dynamicPortalGroup};
			next if $dest->{map} eq '';
			next if defined $dest->{steps} && $dest->{steps} ne '';

			my $groupName = $dest->{dynamicPortalGroup};
			$dynamicPortalGroups{$groupName}{config_key} = $groupName;
			$dynamicPortalGroups{$groupName}{sources}{$portal}{destinations}{$destID} = 1;
		}
	}
}

sub applyDynamicPortalStates {
	foreach my $group (values %dynamicPortalGroups) {
		next unless $group->{config_key};
		next unless keys %{$group->{sources}};

		my $selection = _normalizeDynamicPortalSelection($config{$group->{config_key}});
		my $matched = 0;
		my $hasDestinations = 0;

		foreach my $source (keys %{$group->{sources}}) {
			my $sourceDestinations = $group->{sources}{$source}{destinations};
			next unless $sourceDestinations && keys %{$sourceDestinations};
			$hasDestinations = 1;

			next unless exists $portals_lut{$source} && exists $portals_lut{$source}{dest};

			foreach my $destID (keys %{$sourceDestinations}) {
				next unless exists $portals_lut{$source}{dest}{$destID};
				my $enabled = _dynamicPortalSelectionMatches($selection, $destID) ? 1 : 0;
				$portals_lut{$source}{dest}{$destID}{enabled} = $enabled;
				if ($enabled) {
					debug "Dynamic portal enabled for group $group->{config_key}: $source -> $destID\n", "route", 1 if Log::debugEnabled('route', 1);
				} elsif (!$enabled) {
					debug "Dynamic portal disabled for group $group->{config_key}: $source -> $destID\n", "route", 2 if Log::debugEnabled('route', 2);
				}
				$matched ||= $enabled;
			}
		}

		next unless $hasDestinations;

		if (defined $selection && !$matched) {
			warning TF(
				"Dynamic portal setting '%s' has no match for %s; all detected destinations are disabled.\n",
				$config{$group->{config_key}}, $group->{config_key}
			);
		}
	}
}

sub getDynamicPortalDestinations {
	my ($groupName) = @_;
	return {} unless exists $dynamicPortalGroups{$groupName};

	my %destinations;

	foreach my $source (keys %{$dynamicPortalGroups{$groupName}{sources}}) {
		my $sourceDestinations = $dynamicPortalGroups{$groupName}{sources}{$source}{destinations};
		next unless $sourceDestinations;

		$destinations{$_} = 1 foreach keys %{$sourceDestinations};
	}

	return \%destinations;
}

sub hasMapCoords {
	my ($point) = @_;
	return 0 unless ref($point) eq 'HASH';
	return 0 unless defined $point->{x} && $point->{x} ne '';
	return 0 unless defined $point->{y} && $point->{y} ne '';
	return 1;
}

sub isRoutePointDefined {
	my ($entry) = @_;
	return 0 unless defined $entry && ref($entry) eq 'HASH';
	return 0 unless defined $entry->{map} && $entry->{map} ne '';
	return 0 unless defined $entry->{x} && $entry->{x} ne '';
	return 0 unless defined $entry->{y} && $entry->{y} ne '';
	return 1;
}

sub isRoutePointReachableOnField {
	my ($fieldObj, $entry) = @_;
	return 0 unless isRoutePointDefined($entry);
	return 0 unless $fieldObj;
	return 1 if $fieldObj->closestWalkableSpot($entry, 1);
	return 1 if $fieldObj->closestWalkableSpot($entry, 10);
	return 0;
}

sub isRouteSourceRemoved {
	my ($entry) = @_;
	return 0 unless defined $entry && ref($entry) eq 'HASH';
	return $entry->{removed} ? 1 : 0;
}

# Checks whether the internal state of some variables are correct.
sub checkValidity {
	return if (!DEBUG || $ENV{OPENKORE_NO_CHECKVALIDITY});
	my ($name) = @_;
	$name = "Validity check:" if (!defined $name);

	assertClass($char, 'Actor::You') if ($net && $net->getState() == Network::IN_GAME
						&& $net->isa('Network::XKore'));
	assertClass($char, 'Actor::You') if ($char);
	return;

	_checkActorHash($name, \%items, 'Actor::Item', 'item');
	_checkActorHash($name, \%monsters, 'Actor::Monster', 'monster');
	_checkActorHash($name, \%players, 'Actor::Player', 'player');
	_checkActorHash($name, \%pets, 'Actor::Pet', 'pet');
	_checkActorHash($name, \%npcs, 'Actor::NPC', 'NPC');
	_checkActorHash($name, \%portals, 'Actor::Portal', 'portals');
}


#######################################
#######################################
### CATEGORY: Configuration modifiers
#######################################
#######################################

sub auth {
	my $user = shift;
	my $flag = shift;
	if ($flag) {
		message TF("Authorized user '%s' for admin\n", $user), "success";
	} else {
		message TF("Revoked admin privilages for user '%s'\n", $user), "success";
	}
	$overallAuth{$user} = $flag;
	writeDataFile(Settings::getControlFilename("overallAuth.txt"), \%overallAuth);
}

##
# void configModify(String key, String value, ...)
# key: a key name.
# value: the new value.
#
# Changes the value of the configuration option $key to $value.
# Both %config and config.txt will be updated.
#
# You may also call configModify() with additional optional options:
# `l
# - autoCreate (boolean): Whether the configuration option $key
#                         should be created if it doesn't already exist.
#                         The default is true.
# - silent (boolean): By default, output will be printed, notifying the user
#                     that a config option has been changed. Setting this to
#                     true will surpress that output.
# `l`
sub configModify {
	my $key = shift;
	my $val = shift;
	my %args;

	if (@_ == 1) {
		$args{silent} = $_[0];
	} else {
		%args = @_;
	}
	$args{autoCreate} = 1 if (!exists $args{autoCreate});

	Plugins::callHook('configModify', {
		key => $key,
		val => $val,
		bulk => 0,
		additionalOptions => \%args
	});

	my $silent = ($args{silent} || $key =~ /password/i) ? 1 : 0;
	
	if (!exists $config{$key}) {
		return unless ($args{autoCreate});
		my $f;
		if (open($f, ">>", Settings::getConfigFilename())) {
			print $f "$key\n";
			close($f);
			unless ($silent) {
				message TF("Config '%s' autocreated\n", $key), "info";
				if (!defined $val) {
					message TF("Config '%s' set to *None*\n", $key), "info";
				} else {
					message TF("Config '%s' set to %s\n", $key, $val), "info";
				}
			}
		} else {
			error TF("Failed to autocreate config key '%s'\n", $key), "info";
			return;
		}
	} elsif (!defined $config{$key}) {
		if (!defined $val) {
			message TF("Config '%s' is already *None*\n", $key), "info" unless ($silent);
			return;
		} else {
			message TF("Config '%s' set to %s (was *None*)\n", $key, $val), "info" unless ($silent);
		}
	} else {
		if (!defined $val) {
			message TF("Config '%s' unset (was %s)\n", $key, $config{$key}), "info" unless ($silent);
		} elsif ($config{$key} eq $val) {
			message TF("Config '%s' is already %s\n", $key, $val), "info" unless ($silent);
			return;
		} else {
			message TF("Config '%s' set to %s (was %s)\n", $key, $val, $config{$key}), "info" unless ($silent);
		}
	}

	$config{$key} = $val;
	if (_isDynamicPortalConfigKey($key)) {
		applyDynamicPortalStates();
	}
	Settings::update_log_filenames() if $key =~ /^(username|char|server)$/o;
	saveConfigFile();
	
	Plugins::callHook('post_configModify', {
		key => $key,
		bulk => 0
	});
}

##
# bulkConfigModify (r_hash, [silent])
# r_hash: key => value to change
# silent: if set to 1, do not print a message to the console.
#
# like configModify but for more than one value at the same time.
sub bulkConfigModify {
	my $r_hash = shift;
	my $silent = shift;
	my $oldval;
	
	
	my %create_keys;
	my %changed_keys;
	foreach my $key (keys %{$r_hash}) {
		my $val = $r_hash->{$key};

		my $local_silent = ($silent || $key =~ /password/i) ? 1 : 0;
		
		if (!exists $config{$key}) {
			$create_keys{$key} = 1;
			unless ($local_silent) {
				message TF("Config '%s' autocreated\n", $key), "info";
				if (!defined $val) {
					message TF("Config '%s' set to *None*\n", $key), "info";
				} else {
					message TF("Config '%s' set to %s\n", $key, $val), "info";
				}
			}
		} elsif (!defined $config{$key}) {
			if (!defined $val) {
				message TF("Config '%s' is already *None*\n", $key), "info" unless ($local_silent);
				next;
			} else {
				message TF("Config '%s' set to %s (was *None*)\n", $key, $val), "info" unless ($local_silent);
			}

		} else {
			if (!defined $val) {
				message TF("Config '%s' unset (was %s)\n", $key, $config{$key}), "info" unless ($local_silent);
			} elsif ($config{$key} eq $val) {
				message TF("Config '%s' is already %s\n", $key, $val), "info" unless ($local_silent);
				next;
			} else {
				message TF("Config '%s' set to %s (was %s)\n", $key, $val, $config{$key}), "info" unless ($local_silent);
			}
		}
		
		Plugins::callHook('configModify', {
			key => $key,
			val => $val,
			silent => $silent,
			bulk => 1
		});

		$changed_keys{$key} = 1;
		$config{$key} = $val;
	}

	return unless (scalar keys %changed_keys > 0);
	
	if (scalar keys %create_keys > 0) {
		my $f;
		if (open($f, ">>", Settings::getConfigFilename())) {
			foreach my $key (keys %create_keys) {
				print $f "$key\n";
			}
			close($f);
		}
	}

	if (grep { _isDynamicPortalConfigKey($_) } keys %{$r_hash}) {
		applyDynamicPortalStates();
	}
	saveConfigFile();
	
	Plugins::callHook('post_bulkConfigModify', {
		keys => \%changed_keys
	});
}

##
# bulkSetTimeout (r_hash, [silent])
# r_hash: key => value to change
# silent: if set to 1, do not print a message to the console.
#
# like setTimeout but for more than one value at the same time.
sub bulkSetTimeout {
	my $r_hash = shift;
	my $silent = shift;
	my $oldtime;

	my %create_keys;
	foreach my $name (keys %{$r_hash}) {
		Plugins::callHook('setTimeout', {
			timeout => $name,
			time => $r_hash->{$name},
			additionalOptions => {
				silent => $silent
			}
		});

		$oldtime = $timeout{$name}{timeout};

		if (!exists $timeout{$name}{timeout}) {
			$create_keys{$name} = 1;
		}

		$timeout{$name}{timeout} = $r_hash->{$name};

		message TF("Timeout '%s' set to %s (was %s)\n", $name, $r_hash->{$name}, $oldtime), "info" unless ($silent);
	}

	if (scalar keys %create_keys > 0) {
		my $f;
		if (open($f, ">>", Settings::getControlFilename("timeouts.txt"))) {
			foreach my $name (keys %create_keys) {
				print $f "$name\n";
			}
			close($f);
		}
	}

	writeDataFileIntact2(Settings::getControlFilename("timeouts.txt"), \%timeout);
}

##
# saveConfigFile()
#
# Writes %config to config.txt.
sub saveConfigFile {
	writeDataFileIntact(Settings::getConfigFilename(), \%config);
}

sub setTimeout {
	my $timeout = shift;
	my $time = shift;
	my $silent = shift;
	my %args;

	if (@_ == 1) {
		$args{silent} = $_[0];
	} else {
		%args = @_;
	}

	$args{autoCreate} = 1 if (!exists $args{autoCreate});

	Plugins::callHook('setTimeout', {
		timeout => $timeout,
		time => $time,
		additionalOptions => \%args
	});

	if (!$args{silent}) {
		my $oldtime = $timeout{$timeout}{timeout};
		if (!defined $oldtime) {
			$oldtime = "not set";
		}

		if ($timeout{$timeout}{timeout} eq $time) {
			if ($time) {
				message TF("Timeout '%s' is already %s\n", $timeout, $time), "info" unless ($silent);
			} else {
				message TF("Timeout '%s' is already *None*\n", $timeout), "info" unless ($silent);
			}
			return;
		}

		if (!defined $time) {
			message TF("Timeout '%s' unset (was %s)\n", $timeout, $oldtime), "info" unless ($silent);
		} else {
			message TF("Timeout '%s' set to %s (was %s)\n", $timeout, $time, $oldtime), "info" unless ($silent);
		}
	}
	if ($args{autoCreate} && !exists $timeout{$timeout}{timeout}) {
		my $f;
		if (open($f, ">>", Settings::getControlFilename("timeouts.txt"))) {
			print $f "$timeout\n";
			close($f);
		}
	}

	$timeout{$timeout}{timeout} = $time;
	writeDataFileIntact2(Settings::getControlFilename("timeouts.txt"), \%timeout);
}


#######################################
#######################################
### Category: Debugging
#######################################
#######################################

our %debug_showSpots_list;

sub debug_showSpots {
	return unless $net->clientAlive();
	my $ID = shift;
	my $spots = shift;
	my $special = shift;

	if ($debug_showSpots_list{$ID}) {
		foreach (@{$debug_showSpots_list{$ID}}) {
			my $msg = pack("C*", 0x20, 0x01) . pack("V", $_);
			$net->clientSend($msg);
		}
	}

	my $i = 1554;
	$debug_showSpots_list{$ID} = [];
	foreach (@{$spots}) {
		next if !defined $_;
		my $msg = pack("C*", 0x1F, 0x01)
			. pack("V*", $i, 1550)
			. pack("v*", $_->{x}, $_->{y})
			. pack("C*", 0x93, 0);
		$net->clientSend($msg);
		$net->clientSend($msg);
		push @{$debug_showSpots_list{$ID}}, $i;
		$i++;
	}

	if ($special) {
		my $msg = pack("C*", 0x1F, 0x01)
			. pack("V*", 1553, 1550)
			. pack("v*", $special->{x}, $special->{y})
			. pack("C*", 0x83, 0);
		$net->clientSend($msg);
		$net->clientSend($msg);
		push @{$debug_showSpots_list{$ID}}, 1553;
	}
}

##
# visualDump(data [, label])
#
# Show the bytes in $data on screen as hexadecimal.
# Displays the label if provided.
sub visualDump {
	my ($msg, $label) = @_;
	my $dump;
	my $puncations = quotemeta '~!@#$%^&*()_-+=|\"\'';

	# doesn't work right with debugPacket_sent
	#no encoding 'utf8';
	#use bytes;

	$dump = "================================================\n";
	if (defined $label) {
		$dump .= sprintf("%-15s [%d bytes]   %s\n", $label, length($msg), getFormattedDate(int(time)));
	} else {
		$dump .= sprintf("%d bytes   %s\n", length($msg), getFormattedDate(int(time)));
	}

	for (my $i = 0; $i < length($msg); $i += 16) {
		my $line;
		my $data = substr($msg, $i, 16);
		my $rawData = '';

		for (my $j = 0; $j < length($data); $j++) {
			my $char = substr($data, $j, 1);
			if (ord($char) < 32 || ord($char) > 126) {
				$rawData .= '.';
			} else {
				$rawData .= substr($data, $j, 1);
			}
		}

		$line = getHex(substr($data, 0, 8));
		$line .= '    ' . getHex(substr($data, 8)) if (length($data) > 8);

		$line .= ' ' x (50 - length($line)) if (length($line) < 54);
		$line .= "    $rawData\n";
		$line = sprintf("%3d>  ", $i) . $line;
		$dump .= $line;
	}
	message $dump;
}


#######################################
#######################################
### CATEGORY: Field math
#######################################
#######################################

##
# calcRectArea2($x, $y, $radius, $minRange)
# Returns: an array with position hashes. Each has contains an x and a y key.
#
# Creates a rectangle with center ($x,$y) and radius $radius,
# and returns a list of positions inside the rectangle that are
# not closer than $minRange to the center.
sub calcRectArea2 {
	my ($cx, $cy, $r, $min) = @_;

	my @rectangle;
	for (my $x = $cx - $r; $x <= $cx + $r; $x++) {
		for (my $y = $cy - $r; $y <= $cy + $r; $y++) {
			next if distance({x => $cx, y => $cy}, {x => $x, y => $y}) < $min;
			push(@rectangle, {x => $x, y => $y});
		}
	}
	return @rectangle;
}

##
# objectInsideSpell(object, [ignore_party_members = 1])
# object: reference to a player or monster hash.
#
# Checks whether an object is inside someone else's spell area.
# (Traps are also "area spells").
sub objectInsideSpell {
	my $object = shift;
	my $ignore_party_members = shift;
	$ignore_party_members = 1 if (!defined $ignore_party_members);

	my ($x, $y) = ($object->{pos_to}{x}, $object->{pos_to}{y});
	foreach (@spellsID) {
		my $spell = $spells{$_};
		if ((!$ignore_party_members || !$char->{party}{joined} || !$char->{party}{users}{$spell->{sourceID}})
		  && $spell->{sourceID} ne $accountID
		  && isNotMySlaveID($spell->{sourceID})
		  && $spell->{pos}{x} == $x && $spell->{pos}{y} == $y) {
			return 1;
		}
	}
	return 0;
}

sub objectInsideCasting {
	my ($monster) = @_;
	
	# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
	my $monsterPos = calcPosition($monster);

	foreach my $caster (@$playersList, @$slavesList) {
		next if (isMySlaveID($caster->{ID}));
		next if ($char->{party} && $char->{party}{joined} && exists $char->{party}{users}{$caster->{ID}});

		next unless (exists $caster->{casting} && defined $caster->{casting} && $caster->{casting});

		my $cast = $caster->{casting};
		next unless ($cast->{x} != 0 || $cast->{y} != 0);

		my $skill = $cast->{skill};
		my $skillID = $skill->getIDN();
		my $range = judgeSkillArea($skillID);

		my %coords;
		$coords{x} = $cast->{x};
		$coords{y} = $cast->{y};

		my $distFromCenter = blockDistance($monsterPos, \%coords);

		if ($distFromCenter <= $range) {
			#warning TF("Target %s is inside skill %s (range %d | dist %d) from caster %s.\n", $monster, $skill, $range, $distFromCenter, $caster), 'slave_attack';
			return 1;
		}
	}
	return 0;
}

sub actorIsBeingCastedOn {
	my ($target, $skills) = @_;
	return 0 unless $target && defined $target->{ID} && defined $skills;

	my @skills = grep { $_ ne '' } split / *, */, $skills;
	return 0 unless @skills;

	foreach my $caster ($char, @$playersList, @$monstersList, @$npcsList, @$slavesList, @$elementalsList) {
		next unless $caster && exists $caster->{casting} && defined $caster->{casting} && $caster->{casting};

		my $cast = $caster->{casting};
		my $targetID = defined $cast->{targetID} ? $cast->{targetID} : ($cast->{target} && $cast->{target}{ID});
		next unless defined $targetID && $targetID eq $target->{ID};

		return 1 if castMatchesAnySkill($cast, \@skills);
	}

	return 0;
}

sub nearPartyMemberIsCasting {
	my ($skills) = @_;
	return 0 unless defined $skills;
	return 0 unless $char->{party}{joined};

	my @skills = grep { $_ ne '' } split / *, */, $skills;
	return 0 unless @skills;

	foreach my $member (@$playersList) {
		next unless $member && defined $member->{ID};
		next unless $char->{party}{users}{$member->{ID}};
		next unless exists $member->{casting} && defined $member->{casting} && $member->{casting};

		return 1 if castMatchesAnySkill($member->{casting}, \@skills);
	}

	return 0;
}

sub castMatchesAnySkill {
	my ($cast, $skills) = @_;
	return 0 unless $cast && $cast->{skill} && $skills && @$skills;

	my $castSkill = $cast->{skill};
	my $castIDN = $castSkill->getIDN();
	my $castHandle = $castSkill->getHandle();
	my $castName = $castSkill->getName();

	foreach my $skillName (@$skills) {
		return 1 if defined $castHandle && $castHandle eq $skillName;
		return 1 if defined $castName && lc($castName) eq lc($skillName);
		return 1 if defined $castIDN && $skillName =~ /^\d+$/ && $castIDN == $skillName;

		my $requestedSkill = Skill->new(auto => $skillName);
		my $requestedIDN = $requestedSkill->getIDN();
		return 1 if defined $castIDN && defined $requestedIDN && $castIDN == $requestedIDN;
	}

	return 0;
}

##
# objectIsMovingTowards(object1, object2, [max_variance])
#
# Check whether $object1 is moving towards $object2.
sub objectIsMovingTowards {
	my $obj = shift;
	my $obj2 = shift;
	my $max_variance = (shift || 15);

	if (!actorFinishedMovement($obj, $field)) {
		# $obj is still moving
		my %vec;
		getVector(\%vec, $obj->{pos_to}, $obj->{pos});
		return checkMovementDirection($obj->{pos}, \%vec, $obj2->{pos_to}, $max_variance);
	}
	return 0;
}

##
# objectIsMovingTowardsPlayer(object, [ignore_party_members = 1])
#
# Check whether an object is moving towards a player.
sub objectIsMovingTowardsPlayer {
	my $obj = shift;
	my $ignore_party_members = shift;
	$ignore_party_members = 1 if (!defined $ignore_party_members);

	if (!actorFinishedMovement($obj, $field) && @playersID) {
		# Monster is still moving, and there are players on screen
		my %vec;
		getVector(\%vec, $obj->{pos_to}, $obj->{pos});

		for my $player (@$playersList) {
			my $ID = $player->{ID};
			next if (
			     ($ignore_party_members && $char->{party}{joined} && $char->{party}{users}{$ID})
			  || (defined($player->{name}) && existsInList($config{tankersList}, $player->{name}))
			  || $player->statusActive('EFFECTSTATE_SPECIALHIDING'));
			if (checkMovementDirection($obj->{pos}, \%vec, $player->{pos}, 15)) {
				return 1;
			}
		}
	}
	return 0;
}

use constant USE_DIAGONAL => 0;

##
# get_dance_position(slave, target)
# slave: reference to the slave actor which is dancing.
# target: reference to the target actor which you are attacking.
#
# Returns: reference to a hash containing both x and y coordinates of the next dance position.
#
# Dance algorithm used in attack_dance
# Based on AzzyAI dance
sub get_dance_position {
	my ($slave, $target) = @_;
	my ($dy, $dx);

	# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
	my $my_pos = calcPosition($slave);
	my $target_pos = calcPosition($target);

	my @possible;

	# same x and y
	if ($my_pos->{x} == $target_pos->{x} && $my_pos->{y} == $target_pos->{y}) {
		push(@possible,(
			{ x => 1, y => 0 },
			{ x => 0, y => 1 },
			{ x => 0, y => -1 },
			{ x => -1, y => 0 }
		));
		push(@possible,(
			{ x => 1, y => 1 },
			{ x => -1, y => -1 },
			{ x => 1, y => -1 },
			{ x => -1, y => 1 }
		)) if (USE_DIAGONAL == 1);

	} elsif ($my_pos->{x} == $target_pos->{x}) {
		$dy = abs($my_pos->{y} - $target_pos->{y});
		if ($my_pos->{y} > $target_pos->{y}) {
			# same x, 2 y north
			if ($dy == 2) {
				push(@possible,(
					{ x => 0, y => -1 }
				));
				push(@possible,(
					{ x => 1, y => -1 },
					{ x => -1, y => -1 }
				)) if (USE_DIAGONAL == 1);
			# same x, 1 y north
			} else {
				push(@possible,(
					{ x => 1, y => 0 },
					{ x => -1, y => 0 },
					{ x => 0, y => 1 }
				));
			}
		} else {
			# same x, 2 y south
			if ($dy == 2) {
				push(@possible,(
					{ x => 0, y => 1 }
				));
				push(@possible,(
					{ x => 1, y => 1 },
					{ x => -1, y => 1 }
				)) if (USE_DIAGONAL == 1);
			# same x, 1 y south
			} else {
				push(@possible,(
					{ x => 1, y => 0 },
					{ x => -1, y => 0 },
					{ x => 0, y => -1 }
				));
			}
		}

	} elsif ($my_pos->{y} == $target_pos->{y}) {
		$dx = abs($my_pos->{x} - $target_pos->{x});
		if ($my_pos->{x} > $target_pos->{x}) {
			# same y, 2 x east
			if ($dx == 2) {
				push(@possible,(
					{ x => -1, y => 0 }
				));
				push(@possible,(
					{ x => -1, y => 1 },
					{ x => -1, y => -1 }
				)) if (USE_DIAGONAL == 1);
			# same y, 1 x east
			} else {
				push(@possible,(
					{ x => 0, y => 1 },
					{ x => 0, y => -1 },
					{ x => 1, y => 0 }
				));
			}
		} else {
			# same y, 2 x west
			if ($dx == 2) {
				push(@possible,(
					{ x => 1, y => 0 }
				));
				push(@possible,(
					{ x => 1, y => 1 },
					{ x => 1, y => -1 }
				)) if (USE_DIAGONAL == 1);
			# same y, 1 x west
			} else {
				push(@possible,(
					{ x => 0, y => 1 },
					{ x => 0, y => -1 },
					{ x => -1, y => 0 }
				));
			}
		}

	} elsif ($my_pos->{y} > $target_pos->{y}) {
		# 1 northeast
		if ($my_pos->{x} > $target_pos->{x}) {
			push(@possible,(
				{ x => -1, y => 0 },
				{ x => 0, y => -1 }
			));
			push(@possible,(
				{ x => -1, y => 1 },
				{ x => 1, y => -1 }
			)) if (USE_DIAGONAL == 1);
		# 1 northwest
		} else {
			push(@possible,(
				{ x => 1, y => 0 },
				{ x => 0, y => -1 }
			));
			push(@possible,(
				{ x => 1, y => 1 },
				{ x => -1, y => -1 }
			)) if (USE_DIAGONAL == 1);
		}

	} else {
		# 1 southeast
		if ($my_pos->{x} > $target_pos->{x}) {
			push(@possible,(
				{ x => -1, y => 0 },
				{ x => 0, y => 1 }
			));
			push(@possible,(
				{ x => -1, y => -1 },
				{ x => 1, y => 1 }
			)) if (USE_DIAGONAL == 1);
		# 1 southwest
		} else {
			push(@possible,(
				{ x => 1, y => 0 },
				{ x => 0, y => 1 }
			));
			push(@possible,(
				{ x => 1, y => -1 },
				{ x => -1, y => 1 }
			)) if (USE_DIAGONAL == 1);
		}
	}

	shuffleArray(\@possible);

	my %dance_pos;
	foreach my $pos_add (@possible) {
		my $x = $my_pos->{x} + $pos_add->{x};
		my $y = $my_pos->{y} + $pos_add->{y};
		next unless ($field->isWalkable($x, $y));

		$dance_pos{x} = $x;
		$dance_pos{y} = $y;
		last;
	}

	return \%dance_pos;
}

#########################################
#########################################
### CATEGORY: Logging
#########################################
#########################################

# TODO: merge?
sub itemLog {
	my $crud = shift;
	return if (!$config{'itemHistory'});
	open ITEMLOG, ">>:utf8", $Settings::item_log_file;
	print ITEMLOG "[".getFormattedDate(int(time))."] $crud";
	close ITEMLOG;
}

sub chatLog {
	my $type = shift;
	my $message = shift;
	open CHAT, ">>:utf8", $Settings::chat_log_file;
	print CHAT "[".getFormattedDate(int(time))."][".uc($type)."] $message";
	close CHAT;
}

sub shopLog {
	my $crud = shift;
	open SHOPLOG, ">>:utf8", $Settings::shop_log_file;
	print SHOPLOG "[".getFormattedDate(int(time))."] $crud";
	close SHOPLOG;
}

sub monsterLog {
	my $crud = shift;
	return if (!$config{'monsterLog'});
	open MONLOG, ">>:utf8", $Settings::monster_log_file;
	print MONLOG "[".getFormattedDate(int(time))."] $crud\n";
	close MONLOG;
}

sub playerLog {
	my $crud = shift;
	return if (!$config{'playerLog'});
	open PLAYERLOG, ">>:utf8", $Settings::player_log_file;
	print PLAYERLOG "[".getFormattedDate(int(time))."] $crud\n";
	close PLAYERLOG;
}

sub deadLog {
	my $crud = shift;
	return if (!$config{'logDead'});
	open DEADLOG, ">>:utf8", $Settings::dead_log_file;
	print DEADLOG "[DEAD] $crud\n";
	close DEADLOG;
}

#########################################
#########################################
### CATEGORY: Operating system specific
#########################################
#########################################


##
# launchURL(url)
#
# Open $url in the operating system's preferred web browser.
sub launchURL {
	my $url = shift;

	if ($^O eq 'MSWin32') {
		require Utils::Win32;
		Utils::Win32::ShellExecute(0, undef, $url);

	} else {
		my $mod = 'use POSIX;';
		eval $mod;

		# This is a script I wrote for the autopackage project
		# It autodetects the current desktop environment
		my $detectionScript = <<EOF;
			function detectDesktop() {
				if [[ "\$DISPLAY" = "" ]]; then
                			return 1
				fi

				local LC_ALL=C
				local clients
				if ! clients=`xlsclients`; then
			                return 1
				fi

				if echo "\$clients" | grep -qE '(gnome-panel|nautilus|metacity)'; then
					echo gnome
				elif echo "\$clients" | grep -qE '(kicker|slicker|karamba|kwin)'; then
        			        echo kde
				else
        			        echo other
				fi
				return 0
			}
			detectDesktop
EOF

		my ($r, $w, $desktop);

		my $pid = IPC::Open2::open2($r, $w, '/bin/bash');
		print $w $detectionScript;
		close $w;
		$desktop = <$r>;
		$desktop =~ s/\n//;
		close $r;
		waitpid($pid, 0);

		sub checkCommand {
			foreach (split(/:/, $ENV{PATH})) {
				return 1 if (-x "$_/$_[0]");
			}
			return 0;
		}

		if (checkCommand('xdg-open')) {
			launchApp(1, 'xdg-open', $url);

		} elsif ($desktop eq "gnome" && checkCommand('gnome-open')) {
			launchApp(1, 'gnome-open', $url);

		} elsif ($desktop eq "kde") {
			launchApp(1, 'kfmclient', 'exec', $url);

		} else {
			if (checkCommand('firefox')) {
				launchApp(1, 'firefox', $url);
			} elsif (checkCommand('mozilla')) {
				launchApp(1, 'mozilla', $url);
			} else {
				$interface->errorDialog(TF("No suitable browser detected. Please launch your favorite browser and go to:\n%s", $url));
			}
		}
	}
}


#######################################
#######################################
### CATEGORY: Other functions
#######################################
#######################################

# TODO: move actorAdded/Removed to Actor?
sub actorAddedRemovedVars {
	my ($actor) = @_;
	# returns (type, list, hash)
	if ($actor->isa ('Actor::Item')) {
		return ('item', \@itemsID, \%items);
	} elsif ($actor->isa ('Actor::Player')) {
		return ('player', \@playersID, \%players);
	} elsif ($actor->isa ('Actor::Monster')) {
		return ('monster', \@monstersID, \%monsters);
	} elsif ($actor->isa ('Actor::Portal')) {
		return ('portal', \@portalsID, \%portals);
	} elsif ($actor->isa ('Actor::Pet')) {
		return ('pet', \@petsID, \%pets);
	} elsif ($actor->isa ('Actor::NPC')) {
		return ('npc', \@npcsID, \%npcs);
	} elsif ($actor->isa ('Actor::Slave')) {
		return ('slave', \@slavesID, \%slaves);
	} elsif ($actor->isa ('Actor::Elemental')) {
		return ('elemental', \@elementalsID, \%elementals);
	}else {
		return (undef, undef, undef);
	}
}

sub actorAdded {
	my (undef, $source, $arg) = @_;
	my ($actor, $index) = @{$arg};

	$actor->{binID} = $index;

	my ($type, $list, $hash) = actorAddedRemovedVars ($actor);

	if (defined $type) {
		debug TF("Actor added: %s %s (%s), size %s\n", $type, (unpack 'V', $actor->{ID}), $actor->{binID}, $source->size), 'actorlist', 3;

		if (DEBUG && scalar(keys %{$hash}) + 1 != $source->size()) {
			use Data::Dumper;

			my $ol = '';
			my $items = $source->getItems();
			foreach my $item (@{$items}) {
				$ol .= $item->nameIdx . "\n";
			}

			die "$type: " . scalar(keys %{$hash}) . " + 1 != " . $source->size() . "\n" .
				"List:\n" .
				Dumper($list) . "\n" .
				"Hash:\n" .
				Dumper($hash) . "\n" .
				"ObjectList:\n" .
				$ol;
		}
		should(binSize($list) + 1, $source->size()) if DEBUG;

		binAdd($list, $actor->{ID});
		$hash->{$actor->{ID}} = $actor;
		objectAdded($type, $actor->{ID}, $actor);

		should(scalar(keys %{$hash}), $source->size()) if DEBUG;
		should(binSize($list), $source->size()) if DEBUG;
	} else {
		warning "Unknown actor type in actorAdded\n", 'actorlist' if DEBUG;
	}
}

sub actorRemoved {
	my (undef, $source, $arg) = @_;
	my ($actor, $index) = @{$arg};

	my ($type, $list, $hash) = actorAddedRemovedVars ($actor);

	if (defined $type) {
		debug TF("Actor removed: %s %s (%s), size %s\n", $type, (unpack 'V', $actor->{ID}), $actor->{binID}, $source->size), 'actorlist', 3;

		if (DEBUG && scalar(keys %{$hash}) - 1 != $source->size()) {
			use Data::Dumper;

			my $ol = '';
			my $items = $source->getItems();
			foreach my $item (@{$items}) {
				$ol .= $item->nameIdx . "\n";
			}

			die "$type:" . scalar(keys %{$hash}) . " - 1 != " . $source->size() . "\n" .
				"List:\n" .
				Dumper($list) . "\n" .
				"Hash:\n" .
				Dumper($hash) . "\n" .
				"ObjectList:\n" .
				$ol;
		}
		should(binSize($list) - 1, $source->size()) if DEBUG;

		binRemove($list, $actor->{ID});
		delete $hash->{$actor->{ID}};
		objectRemoved($type, $actor->{ID}, $actor);

		if ($type eq "player" && $venderLists{ID}) {
			binRemove(\@venderListsID, $actor->{ID});
			delete $venderLists{$actor->{ID}};
		}

		if ($type eq "player" && $buyerLists{ID}) {
			binRemove(\@buyerListsID, $actor->{ID});
			delete $buyerLists{$actor->{ID}};
		}

		should(scalar(keys %{$hash}), $source->size()) if DEBUG;
		should(binSize($list), $source->size()) if DEBUG;
	} else {
		warning "Unknown actor type in actorRemoved\n", 'actorlist' if DEBUG;
	}
}

sub actorListClearing {
	undef %items;
	undef %players;
	undef %monsters;
	undef %portals;
	undef %npcs;
	undef %pets;
	undef %slaves;
	undef %elementals;
	undef @itemsID;
	undef @playersID;
	undef @monstersID;
	undef @portalsID;
	undef @npcsID;
	undef @petsID;
	undef @slavesID;
	undef @elementalsID;
}

sub calcStat {
	my $damage = shift;
	$totaldmg += $damage;
}

##
# center(string, width, [fill])
#
# This function will center $string within a field $width characters wide,
# using $fill characters for padding on either end of the string for
# centering. If $fill is not specified, a space will be used.
sub center {
	my ($string, $width, $fill) = @_;

	$fill ||= ' ';
	my $left = int(($width - length($string)) / 2);
	my $right = ($width - length($string)) - $left;
	return $fill x $left . $string . $fill x $right;
}

# Returns: 0 if user chose to quit, 1 if user chose a character, 2 if user created or deleted a character
sub charSelectScreen {
	my %plugin_args = (autoLogin => shift);
	# A list of character names
	my @charNames;
	# An array which maps an index in @charNames to an index in @chars
	my @charNameIndices;
	my $mode;

	# Check system version to delete a character
	my $charDeleteVersion;
	$charDeleteVersion = 1 if ($masterServer->{charBlockSize} >= 132);

	# the client also does this
	$questList = {};

	TOP: {
		undef $mode;
		@charNames = ();
		@charNameIndices = ();
	}

	for (my $num = 0; $num < @chars; $num++) {
		next unless ($chars[$num] && %{$chars[$num]});
		if (0) {
			# The old (more verbose) message
			swrite(
				T("-------  Character \@< ---------\n" .
				"Name: \@<<<<<<<<<<<<<<<<<<<<<<<<\n" .
				"Job:  \@<<<<<<<      Job Exp: \@<<<<<<<\n" .
				"Lv:   \@<<<<<<<      Str: \@<<<<<<<<\n" .
				"J.Lv: \@<<<<<<<      Agi: \@<<<<<<<<\n" .
				"Exp:  \@<<<<<<<      Vit: \@<<<<<<<<\n" .
				"HP:   \@||||/\@||||   Int: \@<<<<<<<<\n" .
				"SP:   \@||||/\@||||   Dex: \@<<<<<<<<\n" .
				"zeny: \@<<<<<<<<<<  Luk: \@<<<<<<<<\n" .
				"-------------------------------"),
				$num, $chars[$num]{'name'}, $jobs_lut{$chars[$num]{'jobID'}}, $chars[$num]{'exp_job'},
				$chars[$num]{'lv'}, $chars[$num]{'str'}, $chars[$num]{'lv_job'}, $chars[$num]{'agi'},
				$chars[$num]{'exp'}, $chars[$num]{'vit'}, $chars[$num]{'hp'}, $chars[$num]{'hp_max'},
				$chars[$num]{'int'}, $chars[$num]{'sp'}, $chars[$num]{'sp_max'}, $chars[$num]{'dex'},
				$chars[$num]{'zeny'}, $chars[$num]{'luk'});
		}

		my $messageDeleteDate;
		if ($chars[$num]{deleteDate}) {
			if (int(time) > $chars[$num]{deleteDateTimestamp}) {
				$messageDeleteDate = TF("\n     -> Deleting is possible since %s.", $chars[$num]{deleteDate});
			} else {
				$messageDeleteDate = TF("\n     -> This character cannot be deleted until %s!", $chars[$num]{deleteDate});
			}
		}

		my $messageMapName;

		if (exists $chars[$num]{last_map} && $chars[$num]{last_map}) {
			my $map_lut_key = $chars[$num]{last_map} . ".rsw";

			if (exists $maps_lut{$map_lut_key} && length $maps_lut{$map_lut_key} <= 16) {
				$messageMapName = sprintf(", %s", $maps_lut{$map_lut_key});
			} else {
				$messageMapName = sprintf(", %s", $chars[$num]{last_map});
			}
		}

		push @charNames, TF("Slot %d: %s (%s, %s, level %d/%d%s)%s",
			$num,
			$chars[$num]{name},
			$jobs_lut{$chars[$num]{'jobID'}},
			$sex_lut{$chars[$num]{sex}},
			$chars[$num]{lv},
			$chars[$num]{lv_job},
			$messageMapName,
			$messageDeleteDate);
		push @charNameIndices, $num;
	}

	return 0 if (exists $charSvrSet{sync_Count} && $charSvrSet{sync_received_characters} < $charSvrSet{sync_Count});

	if (@charNames) {
		my $msg =  center(T(" Character List "), 79, '-') ."\n";
		$msg .= join("\n", @charNames) ."\n";
		$msg .= ('-'x79) . "\n";
		message $msg, "connection";
	}
	return 1 if ($net->clientAlive && $net->version);

	Plugins::callHook('charSelectScreen', \%plugin_args);
	return $plugin_args{pin_return} if ($plugin_args{pin_return});
	return $plugin_args{return} if ($plugin_args{return});

	if ($plugin_args{autoLogin} && @chars && $config{char} ne "" && $chars[$config{char}]) {
		if ($chars[$config{char}]{deleteDate}) {
			error TF("Cannot select character \"%s\" that requested for deletion.\n", $chars[$config{char}]{name});
			configModify("char",'');
			relog(10);
			return 0;
		} else {
			$messageSender->sendCharLogin($config{char});
			$timeout{charlogin}{time} = time;
			return 1;
		}
	}

	my @choices = @charNames;
	push @choices, T('Create a new character');
	if (@chars) {
		if ($charDeleteVersion) {
			push @choices, T('Delete or cancel the deletion a character');
		} else {
			push @choices, T('Delete a character');
		}
	} else {
		message T("There are no characters on this account.\n"), "connection";
      if ($config{char} ne "switch" && defined($char)) {
         message T("Please use the : \"conf char switch\" command, if you are switching your account.\n"), "connection";
         relog(10);
         return 0;
      }
	}

	my $choice = $interface->showMenu(
		T("Please choose a character or an action."), \@choices,
		title => T("Character selection"));
	if ($choice == -1) {
		# User cancelled
		quit();
		return 0;

	} elsif ($choice < @charNames) {
		if ($chars[$charNameIndices[$choice]]{deleteDate}) {
			error TF("Cannot select character \"%s\" that requested for deletion.\n", $chars[$charNameIndices[$choice]]{name});
			goto TOP;
		} else {
			# Character chosen
			configModify('char', $charNameIndices[$choice], 1);
			$messageSender->sendCharLogin($config{char});
			$timeout{charlogin}{time} = time;
			return 1;
		}

	} elsif ($choice == @charNames) {
		# 'Create character' chosen
		$mode = "create";

	} else {
		# 'Delete character' chosen
		$mode = "delete";
	}

	if ($mode eq "create") {
		while (1) {
			my $message;
			if ( $messageSender->{char_create_version} == 0x0A39 ) {
				$message
					= T( "Please enter the desired properties for your characters, in this form:\n" )
					. T( "(slot) \"(name)\" [ (hairstyle) [(haircolor)] ] [(job)] [(sex)]\n" )
					. T( "Job should be one of 'novice' or 'summoner' (default is 'novice').\n" )
					. T( "Sex should be one of 'M' or 'F' (default is 'F').\n" );
			} elsif ($messageSender->{char_create_version}) {
				$message = T("Please enter the desired properties for your characters, in this form:\n" .
					"(slot) \"(name)\" [ (hairstyle) [(haircolor)] ]");
			} else {
				$message = T("Please enter the desired properties for your characters, in this form:\n" .
					"(slot) \"(name)\" [ (str) (agi) (vit) (int) (dex) (luk) [ (hairstyle) [(haircolor)] ] ]");
			}

			my $input = $interface->query($message);
			unless ($input =~ /\S/) {
				goto TOP;
			} else {
				my @args = parseArgs($input);
				if (@args < 2) {
					$interface->errorDialog(T("You didn't specify enough parameters."), 0);
					next;
				}

				message TF("Creating character \"%s\" in slot \"%s\"...\n", $args[1], $args[0]), "connection";
				$timeout{charlogin}{time} = time;
				last if (createCharacter(@args));
			}
		}

	} elsif ($mode eq "delete") {
		my $choice = $interface->showMenu(
			T("Select the character you want to delete."),
			\@charNames,
			title => T("Delete character"));
		if ($choice == -1) {
			goto TOP;
		}
		my $charIndex = @charNameIndices[$choice];

		if ($charDeleteVersion) {
			$messageSender->{char_delete_slot} = $charIndex;

			if ($chars[$charIndex]{deleteDate}) {
				my $confirm = $interface->showMenu(
					TF("Are you ABSOLUTELY SURE you want to delete:\n%s", $charNames[$choice]),
					[T("Back"), T("No, don't delete"), T("Yes, delete")],
					title => T("Confirm delete"));

				if ($confirm == 0) {
					goto TOP;
				} elsif ($confirm == 1) { # Request cancel
					$chars[$charIndex]{deleteDate} = undef;
					$chars[$charIndex]{deleteDateTimestamp} = undef;
					message TF("Canceling delete request for character %s...\n", $chars[$charIndex]{name}), "connection";
					$messageSender->sendCharDelete2Cancel($chars[$charIndex]{charID});
				} elsif ($confirm == 2 && int(time) > $chars[$charIndex]{deleteDateTimestamp}) {
					my $code = $interface->query(T("Enter your birthdate, deletion code or e-mail."));
					if (!defined($code)) {
						goto TOP;
					}

					my $confirmation = $interface->showMenu(
						TF("Are you ABSOLUTELY SURE you want to delete:\n%s", $charNames[$choice]),
						[T("No, don't delete"), T("Yes, delete")],
						title => T("Confirm delete"));
					if ($confirmation != 1) {
						goto TOP;
					}

					$messageSender->sendCharDelete2Accept($chars[$charIndex]{charID}, $code);
					message TF("Deleting character %s...\n", $chars[$charIndex]{name}), "connection";
					$AI::temp::delIndex = $charIndex;
					$timeout{charlogin}{time} = time;
				} else {
					message TF("Character %s cannot be deleted yet. Please wait until %s\n", $chars[$charIndex]{name}, $chars[$charIndex]{deleteDate}), "info";
					goto TOP;
				}
			} else {
				$messageSender->sendCharDelete2($chars[$charIndex]{charID}); # Request date deletion.
			}
		} else {
			my $email = $interface->query("Enter your email address.");
			if (!defined($email)) {
				goto TOP;
			}

			my $confirmation = $interface->showMenu(
				TF("Are you ABSOLUTELY SURE you want to delete:\n%s", $charNames[$choice]),
				[T("No, don't delete"), T("Yes, delete")],
				title => T("Confirm delete"));
			if ($confirmation != 1) {
				goto TOP;
			}

			$messageSender->sendCharDelete($chars[$charIndex]{charID}, $email);
			message TF("Deleting character %s...\n", $chars[$charIndex]{name}), "connection";
			$AI::temp::delIndex = $charIndex;
			$timeout{charlogin}{time} = time;
		}
	}
	return 2;
}

sub chatLog_clear {
	if (-f $Settings::chat_log_file) {
		unlink($Settings::chat_log_file);
	}
}

##
# checkAllowedMap($map)
#
# Checks whether $map is in $config{allowedMaps}.
# Disconnects if it is not, and $config{allowedMaps_reaction} != 0.
sub checkAllowedMap {
	my $map = shift;

	return unless AI::state() == AI::AUTO();
	return unless $config{allowedMaps};
	return if existsInList($config{allowedMaps}, $map);
	return if $config{allowedMaps_reaction} == 0;

	warning TF("The current map (%s) is not on the list of allowed maps.\n", $map);
	main::chatLog("k", TF("** The current map (%s) is not on the list of allowed maps.\n", $map));
	main::chatLog("k", T("** Exiting...\n"));
	quit();
}

##
# checkFollowMode()
# Returns: 1 if in follow mode, 0 if not.
#
# Check whether we're current in follow mode.
sub checkFollowMode {
	my $followIndex;
	if ($config{follow} && defined($followIndex = AI::findAction("follow"))) {
		return 1 if (AI::args($followIndex)->{following});
	}
	return 0;
}

sub isMySlaveID {
	my ($ID, $exclude) = @_;
	return 0 if (defined $exclude && $ID eq $exclude);
	return 0 unless ($char);
	return 1 if (exists $char->{homunculus} && exists $char->{homunculus}{ID} && $char->{homunculus}{ID} eq $ID);
	return 0 unless ($char->{slaves});
	return 0 unless (exists $char->{slaves}{$ID});
	return 1;
}

sub isNotMySlaveID {
	my ($ID) = @_;
	return 0 if ($char && $char->{slaves} && exists $char->{slaves}{$ID});
	return 1;
}

sub isPartyUserID {
	my ($ID) = @_;
	return 0 unless ($char && $char->{party}{joined});
	return 0 unless ($char->{party}{users}{$ID} && %{$char->{party}{users}{$ID}});
	return 1;
}

sub isPartyAggroActorID {
	my ($ID, $actor) = @_;
	return 0 unless ($char && defined $ID && $actor);
	return 1 if existsInList($config{tankersList}, $actor->{name});
	return 1 if isMySlaveID($ID);
	return 1 if isPartyUserID($ID);
	return 0;
}

sub isCastSensorMonster {
	my ($monster) = @_;
	return 0 unless $monster;
	return 0 unless defined $monster->{nameID} && exists $monstersTable{$monster->{nameID}};

	my $mob = $monstersTable{$monster->{nameID}};
	return 1 if $mob->{isAIMode_CastSensorIdle};
	return 1 if $mob->{isAIMode_CastSensorChase};
	return 0;
}

sub is_aggressive {
	my ($monster, $control, $type, $party) = @_;

	my %plugin_args;
	$plugin_args{monster} = $monster;
	$plugin_args{control} = $control;
	$plugin_args{type} = $type;
	$plugin_args{party} = $party;
	$plugin_args{return} = 0;
	Plugins::callHook('ai_check_Aggressiveness' => \%plugin_args);

	if (
		($plugin_args{return}) ||
		($type == 2 && $control->{attack_auto} == 2) ||
		(($monster->{dmgToYou} || $monster->{missedYou} || $monster->{castOnToYou})) ||
		($config{"attackAuto_considerDamagedAggressive"} && $monster->{dmgFromYou} > 0) ||
		($config{"attackAuto_considerAggressiveIfCastOnCastSensor"} && $monster->{castOnByYou} && isCastSensorMonster($monster)) ||
		($party && $config{"attackAuto_considerAggressiveIfCastOnCastSensor"} && $monster->{castOnByParty} && isCastSensorMonster($monster)) ||
		($party &&
		 (
			   $monster->{dmgToParty}
			|| $monster->{castOnToParty}
			|| $monster->{missedToParty}
			|| $monster->{dmgFromParty}
			|| $monster->{castOnByParty}
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{missedFromPlayer}})
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgFromPlayer}})
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnByPlayer}})
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{missedToPlayer}})
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgToPlayer}})
			|| scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnToPlayer}})
		 )
		)
	) {
		return 1;
	}
	return 0;
}

sub is_aggressive_slave {
	my ($slave, $monster, $control, $type, $party) = @_;

	my %plugin_args;
	$plugin_args{slave} = $slave;
	$plugin_args{monster} = $monster;
	$plugin_args{control} = $control;
	$plugin_args{type} = $type;
	$plugin_args{return} = 0;
	Plugins::callHook('ai_slave_check_Aggressiveness' => \%plugin_args);

	if (
		($plugin_args{return}) ||
		($type && ($control->{attack_auto} == 2)) ||
		($monster->{dmgToPlayer}{$slave->{ID}} || $monster->{missedToPlayer}{$slave->{ID}} || $monster->{castOnToPlayer}{$slave->{ID}}) ||
		($config{$slave->{configPrefix}."attackAuto_considerDamagedAggressive"} && $monster->{dmgFromPlayer}{$slave->{ID}} > 0) ||
		($config{$slave->{configPrefix}."attackAuto_considerAggressiveIfCastOnCastSensor"} && $monster->{castOnByPlayer}{$slave->{ID}} && isCastSensorMonster($monster)) ||
		($party && $config{$slave->{configPrefix}."attackAuto_considerAggressiveIfCastOnCastSensor"} && $monster->{castOnByParty} && isCastSensorMonster($monster)) ||
		($party &&
		 (
			   $monster->{dmgToParty}
			|| $monster->{castOnToParty}
			|| $monster->{missedToParty}
			|| $monster->{dmgFromParty}
			|| $monster->{castOnByParty}
			|| $monster->{missedFromParty}
			|| $monster->{missedFromYou}
			|| $monster->{dmgFromYou}
			|| $monster->{castOnByYou}
			|| $monster->{dmgToYou}
			|| $monster->{missedYou}
			|| $monster->{castOnToYou}
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{missedFromPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{dmgFromPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{castOnByPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{missedToPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{dmgToPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{castOnToPlayer}})
		 )
		)
	) {
		return 1;
	}
	return 0;
}

##
# boolean checkMonsterCleanness(Bytes ID)
# ID: the monster's ID.
# Requires: $ID is a valid monster ID.
#
# Checks whether a monster is "clean" (not being attacked by anyone).
sub checkMonsterCleanness {
	my ($ID) = @_;
	return 1 if (!$config{attackAuto});
	return 1 if $playersList->getByID($ID) || $slavesList->getByID($ID);
	my $monster = $monstersList->getByID($ID);

	# If party attacked monster, or if monster attacked/missed/cast on party
	if ($config{attackAuto_party} && ($monster->{dmgFromParty} > 0 || $monster->{castOnByParty} > 0 || $monster->{missedFromParty} > 0 || $monster->{dmgToParty} > 0 || $monster->{castOnToParty} > 0 || $monster->{missedToParty} > 0)) {
		return 1;
	}

	if (
		   scalar(grep { isMySlaveID($_) } keys %{$monster->{missedFromPlayer}})
		|| scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgFromPlayer}})
		|| scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnByPlayer}})
		|| scalar(grep { isMySlaveID($_) } keys %{$monster->{missedToPlayer}})
		|| scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgToPlayer}})
		|| scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnToPlayer}})
	) {
		return 1;
	}

	if ($config{aggressiveAntiKS}) {
		# Aggressive anti-KS mode, for people who are paranoid about not kill stealing.

		# If we attacked the monster first, do not drop it, we are being KSed
		return 1 if ($monster->{dmgFromYou} || $monster->{missedFromYou} || $monster->{castOnByYou});

		# If others attacked the monster then always drop it, wether it attacked us or not!
		if (
			   scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedFromPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgFromPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnByPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedToPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgToPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnToPlayer}})
		) {
			return 0;
		}
	}

	# If monster attacked/missed you
	return 1 if ($monster->{'dmgToYou'} || $monster->{'missedYou'} || $monster->{'castOnToYou'});

	# If we're in follow mode
	if (defined(my $followIndex = AI::findAction("follow"))) {
		my $following = AI::args($followIndex)->{following};
		my $followID = AI::args($followIndex)->{ID};

		if ($following) {
			# And master attacked monster, or the monster attacked/missed master
			if (
				   $monster->{dmgToPlayer}{$followID} > 0
				|| $monster->{missedToPlayer}{$followID} > 0
				|| $monster->{dmgFromPlayer}{$followID} > 0
				|| $monster->{missedFromPlayer}{$followID} > 0
				|| $monster->{castOnToPlayer}{$followID} > 0
				|| $monster->{castOnByPlayer}{$followID} > 0
			) {
				return 1;
			}
		}
	}

	if (objectInsideSpell($monster)) {
		# Prohibit attacking this monster in the future
		$monster->{dmgFromPlayer}{$char->{ID}} = 1;
		return 0;
	}

	if (objectInsideCasting($monster)) {
		# Prohibit attacking this monster in the future
		$monster->{dmgFromPlayer}{$char->{ID}} = 1;
		return 0;
	}

	#check party casting on mob
	my $allowed = 1;
	if (scalar(keys %{$monster->{castOnByPlayer}}) > 0)
	{
		foreach my $ID1 (keys %{$monster->{castOnByPlayer}})
		{
			my $source = Actor::get($ID1);
			unless (
				existsInList($config{tankersList}, $source->{name}) ||
				isMySlaveID($ID1) ||
				($char->{party}{joined} && $char->{party}{users}{$ID1} && %{$char->{party}{users}{$ID1}})
			) {
				$allowed = 0;
				last;
			}
		}
	}

	if (
		   $allowed
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedFromPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgFromPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedToPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgToPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnToPlayer}}) == 0
	) {
		# The monster might be getting lured by another player.
		# So we check whether it's walking towards any other player, but only
		# if we haven't already attacked the monster.
		if ($monster->{dmgFromYou} || $monster->{missedFromYou} || $monster->{castOnByYou}) {
			return 1;
		} else {
			return !objectIsMovingTowardsPlayer($monster);
		}
	}

	# The monster didn't attack you.
	# Other players attacked it, or it attacked other players.
	if ($monster->{dmgFromYou} || $monster->{missedFromYou} || $monster->{castOnByYou}) {
		# If you have already attacked the monster before, then consider it clean
		return 1;
	}
	# If you haven't attacked the monster yet, it's unclean.

	return 0;
}

sub slave_checkMonsterCleanness {
	my ($slave, $ID) = @_;
	return 1 if (!$config{$slave->{configPrefix}.'attackAuto'});
	return 1 if $playersList->getByID($ID) || $slavesList->getByID($ID);
	my $monster = $monstersList->getByID($ID);

	# Since openKore considers the slave as a member of the player party we check for attacks against/made by master and/or other slaves
	if (
		$config{$slave->{configPrefix}.'attackAuto_party'} &&
		(
			   $monster->{dmgFromParty}
			|| $monster->{castOnByParty}
			|| $monster->{missedFromParty}
			|| $monster->{dmgToParty}
			|| $monster->{castOnToParty}
			|| $monster->{missedToParty}
			|| $monster->{dmgFromYou}
			|| $monster->{missedFromYou}
			|| $monster->{castOnByYou}
			|| $monster->{dmgToYou}
			|| $monster->{missedYou}
			|| $monster->{castOnToYou}
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{missedFromPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{dmgFromPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{castOnByPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{missedToPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{dmgToPlayer}})
			|| scalar(grep { isMySlaveID($_, $slave->{ID}) } keys %{$monster->{castOnToPlayer}})
		)
	) {
		return 1;
	}

	if ($config{aggressiveAntiKS}) {
		# Aggressive anti-KS mode, for people who are paranoid about not kill stealing.

		# If we attacked the monster first, do not drop it, we are being KSed
		return 1 if ($monster->{dmgFromPlayer}{$slave->{ID}} || $monster->{missedFromPlayer}{$slave->{ID}} || $monster->{castOnByPlayer}{$slave->{ID}});

		# If others attacked the monster then always drop it, wether it attacked us or not!
		if (
			   scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedFromPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgFromPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnByPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedToPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgToPlayer}})
			|| scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnToPlayer}})
		) {
			return 0;
		}
	}

	# If monster attacked/missed you
	return 1 if ($monster->{dmgToPlayer}{$slave->{ID}} || $monster->{missedToPlayer}{$slave->{ID}} || $monster->{castOnToPlayer}{$slave->{ID}});

	if (objectInsideSpell($monster)) {
		# Prohibit attacking this monster in the future
		$monster->{dmgFromPlayer}{$char->{ID}} = 1;
		return 0;
	}

	if (objectInsideCasting($monster)) {
		# Prohibit attacking this monster in the future
		$monster->{dmgFromPlayer}{$char->{ID}} = 1;
		return 0;
	}

	#check party casting on mob
	my $allowed = 1;
	if (scalar(keys %{$monster->{castOnByPlayer}}) > 0)
	{
		foreach my $ID1 (keys %{$monster->{castOnByPlayer}})
		{
			my $source = Actor::get($ID1);
			unless (
				existsInList($config{tankersList}, $source->{name}) ||
				isMySlaveID($ID1, $slave->{ID}) ||
				($char->{party}{joined} && $char->{party}{users}{$ID1} && %{$char->{party}{users}{$ID1}})
			) {
				$allowed = 0;
				last;
			}
		}
	}

	# If monster hasn't been attacked by other players
	if (
		   $allowed
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedFromPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgFromPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{missedToPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{dmgToPlayer}}) == 0
		&& scalar(grep { isNotMySlaveID($_) } keys %{$monster->{castOnToPlayer}}) == 0
	) {
		# The monster might be getting lured by another player.
		# So we check whether it's walking towards any other player, but only
		# if we haven't already attacked the monster.
		if ($monster->{dmgFromPlayer}{$slave->{ID}} || $monster->{missedFromPlayer}{$slave->{ID}} || $monster->{castOnByPlayer}{$slave->{ID}}) {
			return 1;
		} else {
			return !objectIsMovingTowardsPlayer($monster);
		}
	}

	# The monster didn't attack you.
	# Other players attacked it, or it attacked other players.
	if ($monster->{dmgFromPlayer}{$slave->{ID}} || $monster->{missedFromPlayer}{$slave->{ID}} || $monster->{castOnByPlayer}{$slave->{ID}}) {
		# If you have already attacked the monster before, then consider it clean
		return 1;
	}
	# If you haven't attacked the monster yet, it's unclean.

	return 0;
}

##
# boolean createCharacter(int slot, String name, int [str,agi,vit,int,dex,luk] = 5)
# slot: The slot in which to create the character (1st slot is 0).
# name: The name of the character to create.
# Returns: Whether the parameters are correct. Only a character creation command
#          will be sent to the server if all parameters are correct.
#
# Create a new character. You must be currently connected to the character login server.
#
# Observation: From the RagexeRE_2012_03_07f, are no longer the chosen artributos when
#              selecting the character!
sub createCharacter {
	my $slot = shift;
	my $name = shift;

	if ($net->getState() != 3 && $net->getState() != 1.5) {
		$interface->errorDialog(T("We're not currently connected to the character login server."), 0);
		return 0;
	} elsif ($slot !~ /^\d+$/) {
		$interface->errorDialog(TF("Slot \"%s\" is not a valid number.", $slot), 0);
		return 0;
	} elsif (exists $charSvrSet{total_slot} && ($slot < 0 || $slot > $charSvrSet{total_slot})) {
		$interface->errorDialog(TF("The slot must be comprised between 0 and %s.", $charSvrSet{total_slot}), 0);
		return 0;
	} elsif (exists $charSvrSet{normal_slot} && ($slot < 0 || $slot > $charSvrSet{normal_slot})) {
		$interface->errorDialog(TF("The slot must be comprised between 0 and %s.", $charSvrSet{normal_slot}), 0);
		return 0;
	} elsif ($chars[$slot]) {
		$interface->errorDialog(TF("Slot %s already contains a character (%s).", $slot, $chars[$slot]{name}), 0);
		return 0;
	} elsif (length($name) > 23) {
		$interface->errorDialog(T("Name must not be longer than 23 characters."), 0);
		return 0;
	}

	if ( $messageSender->{char_create_version} == 0x0A39 ) {
		my $hair_style = shift if @_ && $_[0] =~ /^\d+$/;
		my $hair_color = shift if @_ && $_[0] =~ /^\d+$/;

		if ( grep { !/^(novice|summoner|male|female|m|f)$/io } @_ ) {
			$interface->errorDialog( T( 'Unknown job or sex.' ), 0 );
			return 0;
		}

		my $job_id = scalar( grep {/^summoner$/io} @_ ) ? 4218 : 0;
		my $sex    = scalar( grep {/^male|m$/io} @_ )   ? 1    : 0;

		$messageSender->sendCharCreate( $slot, $name, $hair_style, $hair_color, $job_id, $sex );
	} elsif ($messageSender->{char_create_version}) {
		my ($hair_style, $hair_color) = @_;

		$messageSender->sendCharCreate($slot, $name,
			$hair_style, $hair_color);
	} else {
		my ($str, $agi, $vit, $int, $dex, $luk, $hair_style, $hair_color) = @_;

		if (!@_) {
			($str, $agi, $vit, $int, $dex, $luk) = (5, 5, 5, 5, 5, 5);
		}

		for ($str, $agi, $vit, $int, $dex, $luk) {
			if ($_ > 9 || $_ < 1) {
				$interface->errorDialog(T("Stats must be comprised between 1 and 9."), 0);
				return 0;
			}
		}

		for ($str+$int, $agi+$luk, $vit+$dex) {
			if ($_ != 10) {
				$interface->errorDialog(T("The sums Str + Int, Agi + Luk and Vit + Dex must all be equal to 10."), 0);
				return 0;
			}
		}

		$messageSender->sendCharCreate($slot, $name,
			$str, $agi, $vit, $int, $dex, $luk,
			$hair_style, $hair_color);
	}

	return 1;
}

##
# void deal(Actor::Player player)
# Requires: defined($player)
# Ensures: exists $outgoingDeal{ID}
#
# Sends $player a deal request.
sub deal {
	my $player = $_[0];
	assert(defined $player, "Can't deal with undef player") if DEBUG;
	assertClass($player, 'Actor::Player') if DEBUG;

	$outgoingDeal{ID} = $player->{ID};
	$messageSender->sendDeal($player->{ID});
}

##
# dealAddItem($item, $amount)
#
# Adds $amount of $item to the current deal.
sub dealAddItem {
	my ($item, $amount) = @_;

	$messageSender->sendDealAddItem($item->{ID}, $amount);
}

##
# drop(itemIndex, amount)
#
# Drops $amount of the item specified by $itemIndex. If $amount is not specified or too large, it defaults
# to the number of items you have.
sub drop {
	my ($itemIndex, $amount) = @_;
	my $item = $char->inventory->get($itemIndex);
	if ($item) {
		if (!$amount || $amount > $item->{amount}) {
			$amount = $item->{amount};
		}
		$messageSender->sendDrop($item->{ID}, $amount);
	}
}

sub dumpData {
	my $msg = shift;
	my $silent = shift;
	my $desc = shift;
	my $dump;
	my $puncations = quotemeta '~!@#$%^&*()_+|\"\'';
	my $messageID = uc(unpack("H2", substr($msg, 1, 1))) . uc(unpack("H2", substr($msg, 0, 1)));

	$dump = "\n\n================================================\n" .
		getFormattedDate(int(time)) . "\n\n" .
		($desc == 1 ? 'Send ' : 'Recv ') . #0 = Recv (default), 1 = Send
		$messageID . ' [' .
		length($msg) . " bytes]\n\n";

	for (my $i = 0; $i < length($msg); $i += 16) {
		my $line;
		my $data = substr($msg, $i, 16);
		my $rawData = '';

		for (my $j = 0; $j < length($data); $j++) {
			my $char = substr($data, $j, 1);

			if (($char =~ /\W/ && $char =~ /\S/ && !($char =~ /[$puncations]/))
			    || ($char eq chr(10) || $char eq chr(13) || $char eq "\t")) {
				$rawData .= '.';
			} else {
				$rawData .= substr($data, $j, 1);
			}
		}

		$line = getHex(substr($data, 0, 8));
		$line .= '    ' . getHex(substr($data, 8)) if (length($data) > 8);

		$line .= ' ' x (50 - length($line)) if (length($line) < 54);
		$line .= "    $rawData\n";
		$line = sprintf("%3d>  ", $i) . $line;
		$dump .= $line;
	}

	open DUMP, ">> DUMP.txt";
	print DUMP $dump;
	close DUMP;

	debug "$dump\n", "parseMsg", 2;
	message T("Message Dumped into DUMP.txt!\n"), undef, 1 unless ($silent);
}

sub getEmotionByCommand {
	my $command = shift;
	foreach (keys %emotions_lut) {
		if (existsInList($emotions_lut{$_}{command}, $command)) {
			return $_;
		}
	}
	return undef;
}

sub getIDFromChat {
	my $r_hash = shift;
	my $msg_user = shift;
	my $match_text = shift;
	my $qm;
	if ($match_text !~ /\w+/ || $match_text eq "me" || $match_text eq "") {
		foreach (keys %{$r_hash}) {
			next if ($_ eq "");
			if ($msg_user eq $r_hash->{$_}{name}) {
				return $_;
			}
		}
	} else {
		foreach (keys %{$r_hash}) {
			next if ($_ eq "");
			$qm = quotemeta $match_text;
			if ($r_hash->{$_}{name} =~ /$qm/i) {
				return $_;
			}
		}
	}
	return undef;
}

##
# getNPCName(ID)
# ID: the packed ID of the NPC
# Returns: the name of the NPC
#
# Find the name of an NPC: could be NPC, monster, or unknown.
sub getNPCName {
	my $ID = shift;
	if ((my $npc = $npcsList->getByID($ID))) {
		return $npc->name;
	} elsif ((my $monster = $monstersList->getByID($ID))) {
		return $monster->name;
	} else {
		return T("Unknown #") . unpack("V1", $ID);
	}
}

sub update_npc_shop_cache {
	my ($npc_id, $items) = @_;
	return unless defined $npc_id;

	my $npc = $npcs{$npc_id};
	return unless $npc && $field && $field->baseName;
	return unless defined $npc->{pos}{x} && defined $npc->{pos}{y};

	my $map = $field->baseName;
	my $x = int($npc->{pos}{x});
	my $y = int($npc->{pos}{y});
	my @shop_items = map {
		{
			itemID => int($_->{itemID}),
			price  => int($_->{price}),
		}
	} grep {
		$_ && defined $_->{itemID} && defined $_->{price}
		&& $_->{itemID} =~ /^\d+$/
		&& $_->{price} =~ /^-?\d+$/
	} @{$items || []};
	@shop_items = sort {
		$a->{itemID} <=> $b->{itemID}
		||
		$a->{price} <=> $b->{price}
	} @shop_items;

	my $shop_file = Settings::getTableFilename('npc_shops.txt');
	if (!defined $shop_file) {
		my @table_dirs = grep { -d $_ } Settings::getTablesFolders();
		$shop_file = "$table_dirs[-1]/npc_shops.txt" if @table_dirs;
	}

	if (defined $shop_file) {
		updateNPCShopFile($shop_file, $map, $x, $y, \@shop_items);
		Settings::loadByRegexp(qr/npc_shops/);
		debug TF("Updated npc shop cache for %s (%s, %s).\n", getNPCName($npc_id) || T('Unknown'), $x, $y), "parseMsg", 2;
		return;
	}
}

sub get_closest_npc_shop_for_item {
	my ($itemID, $silent) = @_;
	$silent = $silent ? 1 : 0;
	if (!(defined $itemID && $itemID =~ /^\d+$/)) {
		warning TF("[get_closest_npc_shop_for_item] Invalid itemID '%s'.\n", (defined $itemID ? $itemID : 'undef')) unless $silent;
		return;
	}
	if (!($field && $char && $char->{pos_to})) {
		warning TF("[get_closest_npc_shop_for_item] Missing route context for item %s (field=%s char=%s pos_to=%s).\n",
			$itemID, ($field ? 1 : 0), ($char ? 1 : 0), ($char && $char->{pos_to} ? 1 : 0)) unless $silent;
		return;
	}
	if (!(exists $itemIDtoShops{$itemID} && ref($itemIDtoShops{$itemID}) eq 'ARRAY' && @{$itemIDtoShops{$itemID}})) {
		warning TF("[get_closest_npc_shop_for_item] No indexed npc shop entries found for %s.\n", $itemID) unless $silent;
		return;
	}
	if (!(eval { require Task::CalcMapRoute; 1 })) {
		warning TF("[get_closest_npc_shop_for_item] Unable to load Task::CalcMapRoute for item %s: %s\n", $itemID, $@) unless $silent;
		return;
	}

	my @targets;
	my %target_shop_by_key;
	foreach my $shop (@{$itemIDtoShops{$itemID}}) {
		if (!($shop && defined $shop->{map} && defined $shop->{x} && defined $shop->{y})) {
			warning TF("[get_closest_npc_shop_for_item] Skipping incomplete shop entry for item %s.\n", $itemID) unless $silent;
			next;
		}
		if (!($shop->{x} =~ /^-?\d+$/ && $shop->{y} =~ /^-?\d+$/)) {
			warning TF("[get_closest_npc_shop_for_item] Skipping shop with invalid coordinates for item %s: %s,%s,%s\n",
				$itemID, $shop->{map}, $shop->{x}, $shop->{y}) unless $silent;
			next;
		}

		my $map = eval { (Field::nameToBaseName(undef, $shop->{map}))[0] };
		if (!defined $map) {
			warning TF("[get_closest_npc_shop_for_item] Failed to normalize map '%s' for item %s: %s\n",
				$shop->{map}, $itemID, ($@ || 'unknown error')) unless $silent;
			next;
		}

		my $key = join("\t", $map, int($shop->{x}), int($shop->{y}));
		next if exists $target_shop_by_key{$key};

		push @targets, {
			map => $map,
			x   => int($shop->{x}),
			y   => int($shop->{y}),
		};
		$target_shop_by_key{$key} = $shop;
	}
	if (!@targets) {
		warning TF("[get_closest_npc_shop_for_item] Item %s has indexed entries but none produced valid route targets.\n", $itemID) unless $silent;
		return;
	}

	debug TF("[get_closest_npc_shop_for_item] Item %s has %s indexed entries and %s unique route targets.\n",
		$itemID, scalar(@{$itemIDtoShops{$itemID}}), scalar(@targets)), "parseMsg", 2 unless $silent;

	my $task = Task::CalcMapRoute->new(
		targets      => \@targets,
		sourceMap    => $field->baseName,
		sourceX      => $char->{pos_to}{x},
		sourceY      => $char->{pos_to}{y},
		noGoCommand  => 1,
	);
	if (!defined $task) {
		warning TF("[get_closest_npc_shop_for_item] Task::CalcMapRoute->new returned undef for item %s with %s targets.\n",
			$itemID, scalar @targets) unless $silent;
		return;
	}

	$task->activate;
	$task->iterate until ($task->getStatus == Task::DONE);
	if (my $error = $task->getError) {
		warning TF("[get_closest_npc_shop_for_item] CalcMapRoute failed for item %s from %s (%s,%s).\n",
			$itemID, $field->baseName, $char->{pos_to}{x}, $char->{pos_to}{y}) unless $silent;
		warning sprintf("[get_closest_npc_shop_for_item] CalcMapRoute error: %s\n", Data::Dumper::Dumper($error)) unless $silent;
		return;
	}

	my $chosen = $task->{target};
	if (!($chosen && defined $chosen->{map} && defined $chosen->{x} && defined $chosen->{y})) {
		warning TF("[get_closest_npc_shop_for_item] CalcMapRoute completed without a chosen target for item %s.\n", $itemID) unless $silent;
		return;
	}
	my $chosen_key = join("\t", $chosen->{map}, int($chosen->{x}), int($chosen->{y}));
	my $shop = $target_shop_by_key{$chosen_key};
	if (!$shop) {
		warning TF("[get_closest_npc_shop_for_item] Chosen target %s,%s,%s for item %s was not found in target_shop_by_key.\n",
			$chosen->{map}, $chosen->{x}, $chosen->{y}, $itemID) unless $silent;
		return;
	}

	my $move_cost = 5000;
	if (defined $task->{mapSolution} && ref($task->{mapSolution}) eq 'ARRAY' && @{$task->{mapSolution}}) {
		my $last = $task->{mapSolution}[-1];
		if ($last && defined $last->{zeny} && $last->{zeny} >= 0) {
			$move_cost = $last->{zeny};
		}
	} elsif ($field->baseName eq $chosen->{map}) {
		$move_cost = 0;
	}

	return {
		shop        => $shop,
		map         => $chosen->{map},
		x           => int($chosen->{x}),
		y           => int($chosen->{y}),
		destination => join(' ', $chosen->{map}, int($chosen->{x}), int($chosen->{y})),
		price       => (defined $shop->{itemsByID}{$itemID}) ? $shop->{itemsByID}{$itemID} : undef,
		move_cost   => $move_cost,
		route       => $task->getRouteString(),
	};
}

##
# getPlayerNameFromCache(player)
# player: an Actor::Player object.
# Returns: 1 on success, 0 if the player isn't in cache.
#
# Retrieve a player's name from cache and modify the player object.
sub getPlayerNameFromCache {
	my ($player) = @_;

	return if (!$config{cachePlayerNames});
	my $entry = $playerNameCache{$player->{ID}};
	return if (!$entry);

	# Check whether the cache entry is too old or inconsistent.
	# Default cache life time: 15 minutes.
	if (timeOut($entry->{time}, $config{cachePlayerNames_duration}) || $player->{lv} != $entry->{lv} || $player->{jobID} != $entry->{jobID}) {
		binRemove(\@playerNameCacheIDs, $player->{ID});
		delete $playerNameCache{$player->{ID}};
		compactArray(\@playerNameCacheIDs);
		return 0;
	}

	$player->{name} = $entry->{name};
	$player->{guild} = $entry->{guild} if ($entry->{guild});
	return 1;
}

sub getPortalDestName {
	my $ID = shift;
	my %hash; # We only want unique names, so we use a hash
	my @destinations = grep { $portals_lut{$ID}{dest}{$_}{enabled} } keys %{$portals_lut{$ID}{dest}};
	@destinations = keys %{$portals_lut{$ID}{dest}} unless @destinations;
	foreach (@destinations) {
		my $key = $portals_lut{$ID}{'dest'}{$_}{'map'};
		$hash{$key} = 1;
	}

	my @destinationNames = sort keys %hash;
	return join('/', @destinationNames);
}

sub getResponse {
	my $type = quotemeta shift;

	my @keys;
	foreach my $key (keys %responses) {
		if ($key =~ /^$type\_\d+$/) {
			push @keys, $key;
		}
	}

	my $msg = $responses{$keys[int(rand(@keys))]};
	$msg =~ s/\%\$(\w+)/$responseVars{$1}/eig;
	return $msg;
}

sub getSpellName {
	my $spell = shift;
	return $spells_lut{$spell} || "Unknown $spell";
}

##
# inInventory($itemName, $quantity = 1)
#
# Returns the item's index (can be 0!) if you have at least $quantity units of the item
# specified by $itemName in your inventory.
# Returns nothing otherwise.
sub inInventory {
	my ($itemIndex, $quantity) = @_;
	$quantity ||= 1;

	my $item = $char->inventory->getByName($itemIndex);
	return if !$item;
	return unless $item->{amount} >= $quantity;
	return $item->{binID};
}

##
# inventoryItemRemoved($binID, $amount)
#
# Removes $amount of $binID from $char->{inventory}.
# Also prints a message saying the item was removed (unless it is an arrow you
# fired).
sub inventoryItemRemoved {
	my ($binID, $amount) = @_;

	return if $amount == 0;
	my $item = $char->inventory->get($binID);
	if (!$char->{arrow} || ($item && $char->{arrow} ne $item->{ID})) {
		# This item is not an equipped arrow
		message TF("Inventory Item Removed: %s (%d) x %d\n", $item->{name}, $binID, $amount), "inventory";
	}
	$item->{amount} -= $amount;
	if ($item->{amount} <= 0) {
		if ($char->{arrow} && $char->{arrow} eq $item->{ID}) {
			message TF("Run out of Arrow/Bullet: %s (%d)\n", $item->{name}, $binID), "inventory";
			delete $char->{equipment}{arrow};
			delete $char->{arrow};
		}
		if( defined $item->{'name'}) {
			$char->inventory->remove($item);
		} else {
			warning "Server sended item_removed but we not have this item anymore. binID: ".$binID."\n";
		}
	}
	$itemChange{$item->{name}} -= $amount;
	Plugins::callHook('inventory_item_removed', {
		item => $item,
		index => $binID,
		amount => $amount,
		remaining => ($item->{amount} <= 0 ? 0 : $item->{amount})
	});
}

##
# storageItemRemoved($binID, $amount)
#
# Removes $amount of $binID from $char->{storage}.
# Also prints a message saying the item was removed
sub storageItemRemoved {
	my ($binID, $amount) = @_;

	return if $amount == 0;
	my $item = $char->storage->get($binID);
	message TF("Storage Item Removed: %s (%d) x %s\n", $item->{name}, $binID, $amount), "storage";
	$item->{amount} -= $amount;
	if ($item->{amount} <= 0) {
		$char->storage->remove($item);
	}
	$itemChange{$item->{name}} -= $amount;
	Plugins::callHook('storage_item_removed', {
		item => $item,
		index => $binID,
		amount => $amount,
		remaining => ($item->{amount} <= 0 ? 0 : $item->{amount})
	});
}

##
# cartItemRemoved($binID, $amount)
#
# Removes $amount of $binID from $char->{cart}.
# Also prints a message saying the item was removed
sub cartItemRemoved {
	my ($binID, $amount) = @_;

	return if $amount == 0;
	my $item = $char->cart->get($binID);
	message TF("Cart Item Removed: %s (%d) x %s\n", $item->{name}, $binID, $amount), "cart";
	$item->{amount} -= $amount;
	if ($item->{amount} <= 0) {
		$char->cart->remove($item);
	}
	$itemChange{$item->{name}} -= $amount;
	Plugins::callHook('cart_item_removed', {
		item => $item,
		index => $binID,
		amount => $amount,
		remaining => ($item->{amount} <= 0 ? 0 : $item->{amount})
	});
}

# Resolve the name of a card
sub cardName {
	my $cardID = shift;

	# If card name is unknown, just return ?number
	my $card = $items_lut{$cardID};
	return "?$cardID" if !$card;
	$card =~ s/ Card$//;
	return $card;
}

# Resolve the name of a monster
# This function will only look at the data in monsters.txt
# DO NOT USE THIS FUNCTION when you want to get the real name of a monster,
# servers can change this name internally use getNPCName instead.
sub monsterName {
	my $ID = shift;
	return 'Unknown' unless defined($ID);
	return 'None' unless $ID;
	return $monsters_lut{$ID} || "Unknown #$ID";
}

# Resolve the name of a simple item with ID
sub itemNameSimple {
	my $ID = shift;
	return T("Unknown") unless defined($ID);
	return T("None") unless $ID;
	return $items_lut{$ID} || T("Unknown #")."$ID";
}

# Resolve the name of a simple item with ID, also adds slots
sub itemNameSimpleWithSlots {
	my $ID = shift;
	return T("Unknown") unless defined($ID);
	return T("None") unless $ID;
	return (T("Unknown #")."$ID") unless (exists $items_lut{$ID} && defined $items_lut{$ID});
	
	my $name = $items_lut{$ID};
	my $numSlots = $itemSlotCount_lut{$ID};
	$name .= " [$numSlots]" if $numSlots;

	return $name;
}

##
# itemName($item)
#
# Resolve the name of an item. $item should be a hash with these keys:
# nameID  => integer index into %items_lut
# cards   => 8-byte binary data as sent by server
# upgrade => integer upgrade level
sub itemName {
	my $item = shift;

	my $name = itemNameSimple($item->{nameID});

	# Resolve item prefix/suffix (carded or forged)
	my $prefix = "";
	my $suffix = "";
	my @cards;
	my %cards;

	my $item_len = length($item);
	my $card_unpack;

	# FIXME WORKAROUND TO ITEMID 4BYTES
	if ($masterServer->{itemListType}) {
		$card_unpack = "V";
	} else {
		$card_unpack = "v";
	}

	my $card_len = length pack $card_unpack;
	for (my $i = 0; $i < 4; $i++) {
		my $card = unpack($card_unpack, substr($item->{cards}, $i*$card_len, $card_len));
		next unless $card;
		push(@cards, $card);
		($cards{$card} ||= 0) += 1;
	}
	if ($cards[0] == 254) {
		# Alchemist-made potion
		#
		# Ignore the "cards" inside.
	} elsif ($cards[0] == 65280 || $cards[0] == 1) {
		# Pet egg
		# cards[0] == 65280
		# substr($item->{cards}, 2, 4) = packed pet ID
		# cards[3] == 1 if named, 0 if not named

	} elsif ($cards[0] == 255) {
		# Forged weapon
		#
		# Display e.g. "VVS Earth" or "Fire"
		my $elementID = $cards[1] % 10;
		my $elementName = $elements_lut{$elementID};
		my $starCrumbs = ($cards[1] >> 8) / 5;

		# Translation-friendly
		if ($starCrumbs == 1) {
			$prefix .= T("VS ");
		} elsif ($starCrumbs == 2) {
			$prefix .= T("VVS ");
		} elsif ($starCrumbs == 3) {
			$prefix .= T("VVVS ");
		}

		# $prefix .= "$elementName " if ($elementName ne "");
		$suffix = "$elementName" if ($elementName ne "");
	} elsif (@cards) {
		# Carded item
		#
		# List cards in alphabetical order.
		# Stack identical cards.
		# e.g. "Hydra*2,Mummy*2", "Hydra*3,Mummy"
		$suffix = join(':', map {
			cardName($_).($cards{$_} > 1 ? "*$cards{$_}" : '')
		} sort { cardName($a) cmp cardName($b) } keys %cards);
	}

	my @options = _parseItemOptions($item->{options});
	my $total_options = scalar @options;

	my $numSlots = $itemSlotCount_lut{$item->{nameID}} if ($prefix eq "");

	my $display = "";
	$display .= T("BROKEN ") if $item->{broken};
	$display .= "+$item->{upgrade} " if $item->{upgrade};
	$display .= $prefix if $prefix;
	$display .= $name;
	$display .= " [$suffix]" if $suffix;
	$display .= " [$numSlots]" if $numSlots;
	if ($total_options) {
		if ($config{showFullItemOptions}) {
			$display .= " [" . join(", ", map { _formatItemOption($_) } @options) . "]";
		} else {
			$display .= " [$total_options Option]";
		}
	}

	return $display;
}

sub _parseItemOptions {
	my ($rawOptions) = @_;
	return grep { $_->{type} }
		map { my @c = unpack 'vvC', $_; { type => $c[0], value => $c[1], param => $c[2] } }
		unpack '(a5)*', $rawOptions || '';
}

sub _formatItemOption {
	my ($opt) = @_;
	my $option = ($itemOptionHandle{$opt->{type}} && $itemOption_lut{$itemOptionHandle{$opt->{type}}}) || $itemOption_lut{$opt->{type}};
	return sprintf($option, $opt->{value}) if $option;
	return TF("Option (%d, %d, %d)", $opt->{type}, $opt->{value}, $opt->{param});
}

sub itemNameToID {
	my $itemName = lc shift;
	return if !$itemName;
	$itemName =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
	$itemName =~ s/\s+$//g;	# Remove trailing whitespace
	# Several items can have the same name: always return the same one, the lowest ID.
	my $found;
	for my $hashID (keys %items_lut) {
		if ($itemName eq lc($items_lut{$hashID}) && (!defined $found || $hashID < $found)) {
			$found = $hashID;
		}
	}
	return $found;
}

sub itemNameToIDList {
	my $itemName = lc shift;
	return if !$itemName;
	$itemName =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
	$itemName =~ s/\s+$//g;	# Remove trailing whitespace

	my @id_list;

	for my $hashID (keys %items_lut) {
		if ($itemName eq lc($items_lut{$hashID})) {
			push @id_list, $hashID;
		}
	}

	return @id_list;
}

sub containsItemNameToIDList {
	my $itemName = lc shift;
	return if !$itemName;
	$itemName =~ s/^[\t\s]*//;	# Remove leading tabs and whitespace
	$itemName =~ s/\s+$//g;	# Remove trailing whitespace

	my @id_list;

	for my $hashID (keys %items_lut) {
		if (index(lc($items_lut{$hashID}), $itemName) != -1) {
			push @id_list, $hashID;
		}
	}

	return @id_list;
}

##
# DEPRECATED: Use transferItems() instead.
#
# storageGet(items, amount)
# items: reference to an array of storage item hashes.
# amount: the maximum amount to get, for each item, or 0 for unlimited.
#
# Get one or more items from storage.
#
# Example:
# # Get items $a and $b from storage.
# storageGet([$a, $b]);
# # Get items $a and $b from storage, but at most 30 of each item.
# storageGet([$a, $b], 30);
sub storageGet {
	my ( $items, $amount ) = @_;
	transferItems( $items, $amount, 'storage' => 'inventory' );
}

##
# transferItems(items, amount, source, target)
# items: reference to an array of Actor::Items.
# amount: the maximum amount to get, for each item, or 0 for unlimited.
# source: where the items come from; one of 'inventory', 'storage', 'cart'
# target: where the items should go; one of 'inventory', 'storage', 'cart'
#
# Transfer one or more items from their current location to another location.
#
# Example:
# # Get items $a and $b from storage to inventory.
# transferItems([$a, $b], 'storage' => 'inventory');
# # Send items $a and $b from cart to storage, but at most 30 of each item.
# transferItems([$a, $b], 30, 'cart' => 'storage');
sub transferItems {
	my ( $items, $amount, $source, $target ) = @_;

	AI::queue(
		transferItems => {
			timeout => $timeout{ai_transfer_items}{timeout} || 0.15,
			items => [ map { { item => $_, source => $source, target => $target, amount => $amount } } @$items ],
		}
	);

	# Immediately run the AI sequence once. This will remove it from the queue if there's only one item to transfer.
	AI::CoreLogic::processTransferItems();
}

##
# headgearName(lookID)
#
# Resolves a lookID of a headgear into a human readable string.
#
# A lookID corresponds to a line number in tables/headgears.txt.
# The number on that line is the itemID for the headgear.
sub headgearName {
	my ($lookID) = @_;

	return T("Nothing") if $lookID == 0;

	my $itemID = $headgears_lut[$lookID];

	if (!$itemID or $itemID =~ /^#/) {
		warning TF("Unknown lookID_%d. Need to update the file headgears.txt (from data.grf)\n", $lookID);
		return T("Unknown lookID_") . $lookID;
	}

	warning TF("Unknown item (ID=%d). Need to update the file items.txt or headgears.txt (from data.grf)\n", $itemID) unless $items_lut{$itemID};
	return main::itemName({nameID => $itemID});
}

##
# void initUserSeed()
#
# Generate a unique seed for the current user and save it to
# a file, or load the seed from that file if it exists.
=pod
sub initUserSeed {
	my $seedFile = "$Settings::logs_folder/seed.txt";
	my $f;

	if (-f $seedFile) {
		if (open($f, "<", $seedFile)) {
			binmode $f;
			$userSeed = <$f>;
			$userSeed =~ s/\n.*//s;
			close($f);
		} else {
			$userSeed = '0';
		}
	} else {
		$userSeed = '';
		for (0..10) {
			$userSeed .= rand(2 ** 49);
		}

		if (open($f, ">", $seedFile)) {
			binmode $f;
			print $f $userSeed;
			close($f);
		}
	}
}
=cut

sub itemLog_clear {
	if (-f $Settings::item_log_file) { unlink($Settings::item_log_file); }
}

##
# look(bodydir, [headdir])
# bodydir: a number 0-7. See directions.txt.
# headdir: 0 = look directly, 1 = look right, 2 = look left
#
# Look in the given directions.
sub look {
	my %args = (
		look_body => shift,
		look_head => shift
	);
	AI::queue("look", \%args);
}

##
# lookAtPosition(pos, [headdir])
# pos: a reference to a coordinate hash.
# headdir: 0 = face directly, 1 = look right, 2 = look left
#
# Turn face and body direction to position %pos.
sub lookAtPosition {
	my $pos2 = shift;
	my $headdir = shift;
	my %vec;
	my $direction;

	getVector(\%vec, $pos2, $char->{pos_to});
	$direction = int(sprintf("%.0f", (360 - vectorToDegree(\%vec)) / 45)) % 8;
	look($direction, $headdir);
}

##
# getNaturalLookDirections(from_pos, to_pos, [current_body])
# from_pos: source position hashref (character)
# to_pos: target position hashref
# current_body: optional current body direction, defaults to $char->{look}{body}
#
# Calculates look change using partial-turn strategy.
# Returns: (body, head) where body is 0-7 and head is 0-2.
sub getNaturalLookDirections {
	my ($from_pos, $to_pos, $current_body) = @_;
	return unless ($from_pos && $to_pos);

	$current_body = $char->{look}{body} unless defined $current_body;

	my %vec;
	getVector(\%vec, $to_pos, $from_pos);
	my $target_body = int(sprintf("%.0f", (360 - vectorToDegree(\%vec)) / 45)) % 8;

	my $body = $current_body;
	my $head = 0;
	my $offset = ($target_body - $body + 8) % 8;
	$offset -= 8 if ($offset > 4);

	if ($offset != 0) {
		if (abs($offset) <= 1) {
			$head = $offset > 0 ? 2 : 1;
		} else {
			my $step = $offset > 0 ? 1 : -1;
			$body = ($target_body - $step + 8) % 8;
			$head = $step > 0 ? 2 : 1;
		}
	}

	return ($body, $head);
}

##
# lookAtPositionNaturally(from_pos, to_pos, [current_body])
# from_pos: source position hashref (character)
# to_pos: target position hashref
# current_body: optional current body direction, defaults to $char->{look}{body}
#
# Calculates and executes look change using partial-turn strategy.
# Returns: (body, head) where body is 0-7 and head is 0-2.
sub lookAtPositionNaturally {
	my ($from_pos, $to_pos, $current_body) = @_;
	my ($body, $head) = getNaturalLookDirections($from_pos, $to_pos, $current_body);
	return unless defined $body;

	look($body, $head) if ($body != $char->{look}{body} || $head != $char->{look}{head});
	return ($body, $head);
}

##
# getClosestWalls(from_pos, wall_range, [field_obj])
# from_pos: source position hashref
# wall_range: search range around from_pos
# field_obj: optional field object, defaults to current global field
#
# Returns: arrayref with all nearest non-walkable cells found in range.
sub getClosestWalls {
	my ($from_pos, $wall_range, $field_obj) = @_;
	return [] unless ($from_pos && defined $wall_range && $wall_range > 0);

	$field_obj ||= $field;
	return [] unless $field_obj;

	my $closest_distance;
	my @closest_walls;
	for (my $dx = -$wall_range; $dx <= $wall_range; $dx++) {
		for (my $dy = -$wall_range; $dy <= $wall_range; $dy++) {
			next if $dx == 0 && $dy == 0;

			my $candidate = {
				x => $from_pos->{x} + $dx,
				y => $from_pos->{y} + $dy,
			};
			next if $field_obj->isWalkable($candidate->{x}, $candidate->{y});

			my $distance = distance($candidate, $from_pos);
			if (!defined $closest_distance || $distance < $closest_distance) {
				$closest_distance = $distance;
				@closest_walls = ($candidate);
			} elsif ($distance == $closest_distance) {
				push @closest_walls, $candidate;
			}
		}
	}

	return \@closest_walls;
}

##
# manualMove(dx, dy)
#
# Moves the character offset from its current position.
sub manualMove {
	my ($dx, $dy) = @_;

	# Stop following if necessary
	if ($config{'follow'}) {
		configModify('follow', 0);
		AI::clear('follow');
	}

	# Stop moving if necessary
	AI::clear(qw/move route mapRoute/);
	main::ai_route($field->baseName, $char->{pos_to}{x} + $dx, $char->{pos_to}{y} + $dy);
}

sub getMeetingPositionCandidateSpots {
	my ($realMyPos, $target_solution, $target_start_step, $max_path_dist, $attackMaxDistance, $min_destination_dist) = @_;

	$target_start_step = 0 if (!defined $target_start_step || $target_start_step < 0);

	my %seen;
	foreach my $target_step ($target_start_step .. $#{$target_solution}) {
		my $targetPos = $target_solution->[$target_step];
		next if !$targetPos;

		for (my $x = $targetPos->{x} - $attackMaxDistance; $x <= $targetPos->{x} + $attackMaxDistance; $x++) {
			for (my $y = $targetPos->{y} - $attackMaxDistance; $y <= $targetPos->{y} + $attackMaxDistance; $y++) {
				my %spot = (
					x => $x,
					y => $y,
				);
				my $key = "$x $y";
				next if exists $seen{$key};


				my $dist_to_target = blockDistance(\%spot, $targetPos);
				next if $dist_to_target > $attackMaxDistance;
				next if $dist_to_target < $min_destination_dist;

				my $dist_to_spot = blockDistance($realMyPos, \%spot);
				next if $dist_to_spot > $max_path_dist;

				$seen{$key} = {
					x => $x,
					y => $y,
					dist_to_spot => $dist_to_spot,
					target_step => $target_step,
				};
			}
		}
	}

	return sort {
		$a->{dist_to_spot} <=> $b->{dist_to_spot}
		|| $a->{target_step} <=> $b->{target_step}
		|| $a->{x} <=> $b->{x}
		|| $a->{y} <=> $b->{y}
	} values %seen;
}

##
# meetingPosition(actor, actorType, target_actor, attackMaxDistance, runFromTargetActive)
# actor: current object.
# actorType: 1 - char | 2 - slave
# target_actor: actor to meet.
# attackMaxDistance: attack distance based on attack method.
# runFromTargetActive: Wheter meetingPosition was called by a runFromTarget check, if 2 then use runFromTarget_noAttackMethodFallback values
#
# Returns: the position where the character should go to meet a moving monster.
sub meetingPosition {
	my ($actor, $actorType, $target, $attackMaxDistance, $runFromTargetActive) = @_;

	my $start_time = time;

	if ($attackMaxDistance < 1) {
		error "attackMaxDistance must be positive ($attackMaxDistance).\n";
		return;
	}

	my $extra_time = exists $timeout{'ai_route_position_prediction_delay'}{'timeout'} ? $timeout{'ai_route_position_prediction_delay'}{'timeout'} : 0.1;
	$extra_time = 0 unless (defined $extra_time);

	my $future_reachability_lookup_time = exists $timeout{'meetingPosition_future_reachability_lookup'}{'timeout'} ? $timeout{'meetingPosition_future_reachability_lookup'}{'timeout'} : 0.3;
	$future_reachability_lookup_time = 0 unless (defined $future_reachability_lookup_time);

	my $max_leeway_time = exists $timeout{'ai_attack_allowed_waitForTarget'}{'timeout'} ? $timeout{'ai_attack_allowed_waitForTarget'}{'timeout'} : 0.3;
	$max_leeway_time -= $extra_time;
	$max_leeway_time = 0 if (!defined $max_leeway_time || $max_leeway_time < 0);

	my $mySpeed = ($actor->{walk_speed} || 0.12);

	my $attackRouteMaxPathDistance;
	my $attackCanSnipe;
	my $followDistanceMax;
	my $master;
	my $masterPos;
	my $runFromTarget;
	my $runFromTarget_dist;
	my $runFromTarget_minStep;
	my $runFromTarget_maxPathDistance;

	# actor is char
	if ($actorType == 1) {
		$attackRouteMaxPathDistance = $config{attackRouteMaxPathDistance} || 13;
		$runFromTarget_maxPathDistance = $config{runFromTarget_maxPathDistance} || 13;
		$runFromTarget = $config{runFromTarget};
		$runFromTarget_dist = $config{runFromTarget_dist};
		if ($runFromTargetActive == 2) {
			$runFromTarget_minStep = $config{runFromTarget_noAttackMethodFallback_minStep};
		} else {
			$runFromTarget_minStep = $config{runFromTarget_minStep};
		}
		$followDistanceMax = $config{followAttackDistance} || $config{followDistanceMax};
		$attackCanSnipe = $config{attackCanSnipe};
		if ($config{follow}) {
			foreach (keys %players) {
				if ($players{$_}{name} eq $config{followTarget}) {
					$master = $players{$_};
					last;
				}
			}
			if ($master) {
				$masterPos = 1;
			}
		}

	# actor is a slave
	} elsif ($actorType == 2) {
		$attackRouteMaxPathDistance = $config{$actor->{configPrefix}.'attackRouteMaxPathDistance'} || 20;
		$runFromTarget_maxPathDistance = $config{$actor->{configPrefix}.'runFromTarget_maxPathDistance'} || 20;
		$runFromTarget = $config{$actor->{configPrefix}.'runFromTarget'};
		$runFromTarget_dist = $config{$actor->{configPrefix}.'runFromTarget_dist'};
		if ($runFromTargetActive == 2) {
			$runFromTarget_minStep =  $config{$actor->{configPrefix}.'runFromTarget_noAttackMethodFallback_minStep'};
		} else {
			$runFromTarget_minStep =  $config{$actor->{configPrefix}.'runFromTarget_minStep'};
		}
		$followDistanceMax = $config{$actor->{configPrefix}.'followAttackDistance'} || $config{$actor->{configPrefix}.'followDistanceMax'};
		$attackCanSnipe = $config{$actor->{configPrefix}.'attackCanSnipe'};
		$master = $char;
		$masterPos = 1;
	}

	my $realMyPos = calcPosFromPathfinding($field, $actor, $extra_time, 1);

	# Fall back to the server-reported destination if pathfinding could not infer a position.
	$realMyPos = $actor->{pos_to} if (!$realMyPos && $actor->{pos_to});

	# Should never happen, but keep a nearby walkable fallback when possible.
	if ($realMyPos && !$field->isWalkable($realMyPos->{x}, $realMyPos->{y})) {
		my $closest_walkable = $field->closestWalkableSpot($realMyPos, 1);
		$realMyPos = $closest_walkable if $closest_walkable;
	}

	return unless $realMyPos && defined $realMyPos->{x} && defined $realMyPos->{y};

	my $targetSpeed = ($target->{walk_speed} || 0.12);
	my $timeSinceTargetMoved = time - $target->{time_move} + $extra_time;

	my $target_solution = $target->{pos}{x} == $target->{pos_to}{x} && $target->{pos}{y} == $target->{pos_to}{y}
		? [$target->{pos_to}]
		: get_solution($field, $target->{pos}, $target->{pos_to});

	# Calculate the time target will need to finish moving from pos to pos_to
	my $timeTargetFinishMove = calcTimeFromSolution($target_solution, $targetSpeed);

	my $realTargetPos;
	my $targetTotalSteps;
	my $targetCurrentStep;

	# Target has finished moving
	if ($timeSinceTargetMoved >= $timeTargetFinishMove) {
		$realTargetPos = $target->{pos_to};
		$targetCurrentStep = 0;

	# Target is currently moving
	} else {
		$targetTotalSteps = $#{$target_solution};
		$targetCurrentStep = calcStepsWalkedFromTimeAndSolution($target_solution, $targetSpeed, $timeSinceTargetMoved);
		$realTargetPos = $target_solution->[$targetCurrentStep];
	}

	my $master_moving;
	my $master_solution;
	my $timeSinceMasterMoved;
	my $realMasterPos;
	my $masterSpeed;
	if ($masterPos) {
		$masterSpeed = ($master->{walk_speed} || 0.12);
		$timeSinceMasterMoved = time - $master->{time_move} + $extra_time;

		$master_solution = get_solution($field, $master->{pos}, $master->{pos_to});

		# Calculate the time master will need to finish moving from pos to pos_to
		my $timeMasterFinishMove = calcTimeFromSolution($master_solution, $masterSpeed);

		# master has finished moving
		if ($timeSinceMasterMoved >= $timeMasterFinishMove) {
			$master_moving = 0;
			$realMasterPos = $master->{pos_to};

		# master is currently moving
		} else {
			$master_moving = 1;
		}
	}

	my $min_destination_dist = 1;
	if ($runFromTarget) {
		$min_destination_dist = $runFromTarget_minStep;
	}

	my $max_path_dist;
	if ($runFromTargetActive) {
		$max_path_dist = $runFromTarget_maxPathDistance;
	} else {
		$max_path_dist = $attackRouteMaxPathDistance;
	}
	# Add 1 here to account for pos from solution so we don't have to do it multiple times later
	$max_path_dist += 1;

	my @candidate_spots = getMeetingPositionCandidateSpots(
		$realMyPos,
		$target_solution,
		$targetCurrentStep,
		$max_path_dist,
		$attackMaxDistance,
		$min_destination_dist,
	);
	my $allspots_count = scalar @candidate_spots;

	my %prohibitedSpots;
	foreach my $prohibited_actor (@$playersList, @$monstersList, @$npcsList, @$petsList, @$slavesList, @$elementalsList, @$portalsList) {
		next unless ($prohibited_actor->{pos_to});
		next unless (defined $prohibited_actor->{ID});
		next if ($prohibited_actor->{ID} eq $target->{ID});
		next if ($prohibited_actor->{ID} eq $actor->{ID});
		next if ($masterPos && $master && defined $master->{ID} && $prohibited_actor->{ID} eq $master->{ID});
		$prohibitedSpots{$prohibited_actor->{pos_to}{x}}{$prohibited_actor->{pos_to}{y}} = 1;
	}

	my %prohibitedCells;
	my %plugin_args = ( cells => \%prohibitedCells, field => $field, caller => 'meetingPosition' );
	Plugins::callHook('add_prohibitedCells' => \%plugin_args);

	my $best_spot;
	my $best_targetPosInStep;
	my $best_dist_to_target;
	my $best_dist_to_spot;
	my $best_path_dist;
	my $best_time;
	my $best_solution;
	my %meeting_rejections;

	require Task::Route;
	my $solution;

	debug "[meetingPosition] before allspots. candidates=$allspots_count max_path_dist=$max_path_dist myPos=$realMyPos->{x} $realMyPos->{y} targetPos=$realTargetPos->{x} $realTargetPos->{y}\n", "ai_attack", 2;
	foreach my $candidate (@candidate_spots) {
		my $spot = {
			x => $candidate->{x},
			y => $candidate->{y},
		};

		if ($spot->{x} == $realMyPos->{x} && $spot->{y} == $realMyPos->{y}) {
			$meeting_rejections{same_as_self}++;
			next;
		}

		# Is this spot acceptable?

		# 1. It must be walkable.
		unless ($field->isWalkable($spot->{x}, $spot->{y})) {
			$meeting_rejections{not_walkable}++;
			next;
		}
		
		# 1.2 It must not be occupied
		if (exists $prohibitedSpots{$spot->{x}} && exists $prohibitedSpots{$spot->{x}}{$spot->{y}}) {
			$meeting_rejections{occupied}++;
			next;
		}

		# 1.3 It must not be inside plugin-provided prohibited cells.
		if (exists $prohibitedCells{$spot->{x}} && exists $prohibitedCells{$spot->{x}}{$spot->{y}}) {
			$meeting_rejections{prohibited_cell}++;
			next;
		}

		my $dist_to_spot = $candidate->{dist_to_spot};

		if (defined $best_path_dist && $dist_to_spot >= $best_path_dist) {
			$meeting_rejections{worse_than_best}++;
			next;
		}
		
		# 2. It must not be close to a portal.
		if (positionNearPortal($spot, $config{'attackMinPortalDistance'})) {
			$meeting_rejections{near_portal}++;
			next;
		}

		@{$solution} = ();
		unless (Task::Route->getRoute($solution, $field, $realMyPos, $spot, $config{'route_avoidWalls'}, 0, 0, 1, 1)) {
			$meeting_rejections{route_failed}++;
			next;
		}

		# 3. It must be reachable.
		if (scalar @{$solution} == 0) {
			$meeting_rejections{empty_solution}++;
			next;
		}
		
		my $path_dist = scalar @{$solution};
		
		# 4. It must have at max $max_path_dist of route distance to it from our current position.
		if ($path_dist > $max_path_dist) {
			$meeting_rejections{path_too_long}++;
			next;
		}

		my $time_actor_to_get_to_spot = calcTimeFromSolution($solution, $mySpeed);

		my $total_time = ($timeSinceTargetMoved+$time_actor_to_get_to_spot);

		my $temp_targetCurrentStep = calcStepsWalkedFromTimeAndSolution($target_solution, $targetSpeed, $total_time);
		# Position target would be at if it doesn't change route (and is not following us)
		my $targetPosInStep = $target_solution->[$temp_targetCurrentStep];

		# 5. It must not be the same position the target will be in
		if ($spot->{x} == $targetPosInStep->{x} && $spot->{y} == $targetPosInStep->{y}) {
			$meeting_rejections{same_as_target}++;
			next;
		}

		if (exists $prohibitedCells{$targetPosInStep->{x}} && exists $prohibitedCells{$targetPosInStep->{x}}{$targetPosInStep->{y}}) {
			$meeting_rejections{prohibited_cell}++;
			next;
		}

		my $leeway = 0;
		# 6. We must be able to attack the target from this spot
		if (canAttack($field, $spot, $targetPosInStep, $attackCanSnipe, $attackMaxDistance, $config{clientSight}) != 1) {
			my $leeway_targetCurrentStep = calcStepsWalkedFromTimeAndSolution($target_solution, $targetSpeed, ($total_time + $max_leeway_time));
			my $leeway_targetPosInStep = $target_solution->[$leeway_targetCurrentStep];
			if (canAttack($field, $spot, $leeway_targetPosInStep, $attackCanSnipe, $attackMaxDistance, $config{clientSight}) != 1) {
				$meeting_rejections{cannot_attack}++;
				next;
			} else {
				$leeway = $max_leeway_time;
			}
		}

		if ($future_reachability_lookup_time) {
			my $future_targetCurrentStep = calcStepsWalkedFromTimeAndSolution($target_solution, $targetSpeed, ($total_time + $leeway + $future_reachability_lookup_time));
			my $future_targetPosInStep = $target_solution->[$future_targetCurrentStep];

			# 6.1. We must be able to attack the target from this spot in the near future (exclude very thin attack window)
			if (canAttack($field, $spot, $future_targetPosInStep, $attackCanSnipe, $attackMaxDistance, $config{clientSight}) != 1) {
				$meeting_rejections{cannot_attack_future}++;
				next;
			}
		}
		
		# 7. It must not be too close to the target if we have runfromtarget set
		# TODO: Maybe we should assume the target will keep following us after it reaches its destination and take that into consideration when runfromtarget is set
		my $dist_to_target = blockDistance($spot, $targetPosInStep);
		if ($dist_to_target < $min_destination_dist) {
			$meeting_rejections{too_close_to_target}++;
			next;
		}

		# 8. It must be within $followDistanceMax of MasterPos, if we have a master.
		if ($realMasterPos) {
			my $masterPosNow;
			if ($master_moving) {
				my $totalTime = $timeSinceMasterMoved + $time_actor_to_get_to_spot;
				my $master_CurrentStep = calcStepsWalkedFromTimeAndSolution($master_solution, $masterSpeed, $totalTime);
				$masterPosNow = $master_solution->[$master_CurrentStep];
			} else {
				$masterPosNow = $realMasterPos;
			}
			if ($spot->{x} == $masterPosNow->{x} && $spot->{y} == $masterPosNow->{y}) {
				$meeting_rejections{same_as_master}++;
				next;
			}
			if (blockDistance($spot, $masterPosNow) > $followDistanceMax) {
				$meeting_rejections{too_far_from_master}++;
				next;
			}
			if (blockDistance($targetPosInStep, $masterPosNow) > $followDistanceMax) {
				$meeting_rejections{target_too_far_from_master}++;
				next;
			}
		}

		# 8. We must be able to get to the spot before our target
		# TODO: Fix me. The target does not need to get to the spot, but to at least 2 cells away to be able to attack us, so take that into account
		if ($runFromTargetActive) {
			my $time_target_to_get_to_spot = calcTimeFromPathfinding($field, $realTargetPos, $spot, $targetSpeed);
			if ($time_actor_to_get_to_spot > $time_target_to_get_to_spot) {
				$meeting_rejections{target_gets_there_first}++;
				next;
			}
		}

		# We then choose the spot which takes the least amount of time to reach
		# TODO: Maybe this is not the best idea when runfromtarget is set
		if (!defined($best_time) || $time_actor_to_get_to_spot < $best_time) {
			$best_time = $time_actor_to_get_to_spot;
			$best_spot = $spot;
			$best_dist_to_spot = $dist_to_spot;
			$best_path_dist = $path_dist;
			$best_targetPosInStep = $targetPosInStep;
			$best_dist_to_target = $dist_to_target;
			$best_solution = $solution;
		}
	}
	my $end_time = time;

	my $elapsed = $end_time - $start_time;
	debug "[meetingPosition] Elapsed time $elapsed\n", "ai_attack", 2;

	debug "[meetingPosition] Rejections: " . join(', ', map { $_ . '=' . $meeting_rejections{$_} } sort keys %meeting_rejections) . "\n", "ai_attack", 2;

	if (defined $best_spot) {
		debug "[meetingPosition] Best spot is $best_spot->{x} $best_spot->{y}, mob will be at $best_targetPosInStep->{x} $best_targetPosInStep->{y}, dist $best_dist_to_target, it will take $best_time seconds to get there.\n", "ai_attack", 1;
		debug "[meetingPosition] Solution: ". join(' >> ', map { "$_->{x} $_->{y}" } @{$best_solution}) ."\n", "ai_attack", 3 if Log::debugEnabled('ai_attack', 3);
		return $best_spot;
	}

	debug "[meetingPosition] No valid spot found.\n", "ai_attack", 1;
}

sub objectAdded {
	my ($type, $ID, $obj) = @_;

	if ($type eq 'player' || $type eq 'slave') {
		# Try to retrieve the player name from cache.
		if (!getPlayerNameFromCache($obj) && !$obj->{clone}) {
			push @unknownPlayers, $ID;
		}

	} elsif ($type eq 'npc') {
		push @unknownNPCs, $ID;
	}

	if ($type eq 'monster') {
		if (mon_control($obj->{name},$obj->{nameID})->{teleport_search}) {
			$ai_v{temp}{searchMonsters}++;
		}
	}

	Plugins::callHook('objectAdded', {
		type => $type,
		ID => $ID,
		obj => $obj
	});
}

sub objectRemoved {
	my ($type, $ID, $obj) = @_;

	if ($type eq 'monster') {
		# FIXME: what if mon_control was changed since the counter was increased?
		if (mon_control($obj->{name},$obj->{nameID})->{teleport_search}) {
			$ai_v{temp}{searchMonsters}--;
		}
	}

	Plugins::callHook('objectRemoved', {
		type => $type,
		ID => $ID
	});
}

##
# items_control($name, $nameID)
#
# Returns the items_control.txt settings for item name $name.
# If $name has no specific settings, try using the setting for $nameID.
# If both have no specific setting, use 'all'.
# If 'all' is not set, return "do nothing" (empty hash);
sub items_control {
	my ($name, $nameID) = @_;
	my $lc_name = defined $name ? lc($name) : '';

	return $items_control{$lc_name}
		|| (defined $nameID ? $items_control{$nameID} : undef)
		|| ($FileParsers::has_control_regex ? FileParsers::matchControlRegex(\%items_control, $name) : undef)
		|| $items_control{all}
		|| {};
}

##
# mon_control($name, $nameID)
#
# Returns the mon_control.txt settings for monster name $name.
# If $name has no specific settings, try using the setting for $nameID.
# If both have no specific setting, use 'all'.
# If 'all' is not set, return "attack";
sub mon_control {
	my ($name, $nameID) = @_;
	my $lc_name = defined $name ? lc($name) : '';

	return $mon_control{$lc_name}
		|| (defined $nameID ? $mon_control{$nameID} : undef)
		|| ($FileParsers::has_control_regex ? FileParsers::matchControlRegex(\%mon_control, $name) : undef)
		|| $mon_control{all}
		|| { attack_auto => 1 };
}

##
# monsterPriority($name, $nameID)
#
# Returns the priority.txt priority for a monster.
# Checks monster ID first, then monster name, then the 'all' fallback.
# If nothing matches, return 0.
sub monsterPriority {
	my ($name, $nameID) = @_;

	if (defined $nameID && exists $priority{$nameID}) {
		return $priority{$nameID};
	}

	if (defined $name && exists $priority{lc $name}) {
		return $priority{lc $name};
	}

	return $priority{all} if exists $priority{all};
	return 0;
}

##
# pickupitems($name, $nameID)
#
# Returns the pickupitems.txt settings for item name $name.
# If $name has no specific settings, try using the setting for $nameID.
# If both have no specific setting, use 'all'.
# If 'all' is not set, return "pick up" (1);
sub pickupitems {
	my ($name, $nameID) = @_;
	my $lc_name = defined $name ? lc($name) : '';

	if (exists $pickupitems{$lc_name}) {
		return $pickupitems{$lc_name};
	} elsif (defined $nameID && exists $pickupitems{$nameID}) {
		return $pickupitems{$nameID};
	}
	if ($FileParsers::has_control_regex) {
		my $regex_match = FileParsers::matchControlRegex(\%pickupitems, $name);
		return $regex_match if defined $regex_match;
	}
	if (exists $pickupitems{all}) {
		return $pickupitems{all};
	}

	return 1;
}

sub positionNearPlayer {
	my $r_hash = shift;
	my $dist = shift;

	for my $player (@$playersList) {
		my $ID = $player->{ID};
		next if ($char->{party}{joined} && $char->{party}{users}{$ID});
		next if (defined($player->{name}) && existsInList($config{tankersList}, $player->{name}));
		return 1 if (blockDistance($r_hash, $player->{pos_to}) <= $dist);
	}
	return 0;
}

sub positionNearPortal {
	my $r_hash = shift;
	my $dist = shift;

	for my $portal (@$portalsList) {
		return 1 if (blockDistance($r_hash, $portal->{pos}) <= $dist);
	}
	return 0;
}

##
# printItemDesc(obj $item)
#
# Print the description for $item.
sub printItemDesc {
	my $item = shift;

	my $description = $itemsDesc_lut{$item->{nameID}} || T("Error: No description available.\n");
	my $msg =  center(T(" Item Description "), 79, '-') ."\n";
	$msg .= TF("Item: %s, ID: %s, Amount: %s\n\n", $item->{name}, $item->{nameID}, $item->{amount}), "info";
	my @options = _parseItemOptions($item->{options});
	my $option_index = 1;
	foreach ( @options ) {
		$msg .= TF("OPTION %s: ", $option_index) . _formatItemOption($_) . "\n";
		$option_index++;
	}
	$msg .=  $description;
	$msg .= ('-'x79) . "\n";
	message $msg, "info";
}

sub processNameRequestQueue {
	my ($queue, $actorLists, $foo) = @_;

	while (@{$queue}) {
		my $ID = $queue->[0];

		my $actor;
		foreach my $actorList (@$actorLists) {
			last if $actor = $actorList->getByID($ID);
		}

		# Some private servers ban you if you request info for an object with
		# GM Perfect Hide status
		if (!$actor || defined($actor->{info}) || $actor->statusActive('EFFECTSTATE_SPECIALHIDING')) {
			shift @{$queue};
			next;
		}

		# Remove actors with a distance greater than clientSight. Some private servers (notably Freya) use
		# a technique where they send actor_exists packets with ridiculous distances in order to automatically
		# ban bots. By removingthose actors, we eliminate that possibility and emulate the client more closely.
		if (defined $actor->{pos_to} && (my $block_dist = blockDistance($char->{pos_to}, $actor->{pos_to})) >= ($config{clientSight} || 16)) {
			debug "[NameRequestQueue] Removed from list actor at $actor->{pos_to}{x} $actor->{pos_to}{y} (distance: $block_dist)\n";
			shift @{$queue};
			next;
		}

		if (defined $actor && $actor->{avoid}) {
			debug TF("[NameRequestQueue] Removed from list actor %s (flag avoid).\n", $actor);
			shift @{$queue};
			next;
		}

		$messageSender->sendGetPlayerInfo($ID) if (isSafeActorQuery($ID) == 1); # Do not Query GM's
		$actor = shift @{$queue};
		push @{$queue}, $actor if ($actor);
		last;
	}
}

sub quit {
	$quit = 1;
	message T("Exiting...\n"), "system";
}

sub offlineMode {
	$net->setState(Network::NOT_CONNECTED) if ($net);
	undef $conState_tries;
	$net->serverDisconnect() if ($net);
	$Settings::no_connect = 1;
	message TF("Openkore will stay disconnected. Type \"connect\" in order to connect again.\n"), "connection";
}

sub relog {
	my $timeout = (shift || 5);
	my $silent = shift;
	$net->setState(1) if ($net);
	undef $conState_tries;
	$timeout_ex{'master'}{'time'} = time;
	$timeout_ex{'master'}{'timeout'} = $timeout;
	$net->serverDisconnect() if ($net);
	message TF("Relogging in %d seconds...\n", $timeout), "connection" unless $silent;
}

##
# sendMessage(String type, String msg, String user)
# type: Specifies what kind of message this is. "c" for public chat, "g" for guild chat,
#       "p" for party chat, "pm" for private message, "k" for messages that only the RO
#       client will see (in X-Kore mode.)
# msg: The message to send.
# user:
#
# Send a chat message to a user.
sub sendMessage {
	my ($sender, $type, $msg, $user) = @_;
	my ($j, @msgs, $amount, $space);
	my $msgMaxLen = $config{'message_length_max'} || 80;

	@msgs = split /\\n/, $msg;
	for ($j = 0; $j < @msgs; $j++) {
		my (@msg, $i);

		@msg = split / /, $msgs[$j];
		undef $msg;
		for ($i = 0; $i < @msg; $i++) {
			if (!length($msg[$i])) {
				$msg[$i] = " ";
				$space = 1;
			}
			if (length($msg[$i]) > $msgMaxLen) {
				while (length($msg[$i]) > $msgMaxLen) {
					$amount = length($msg) ? $msgMaxLen - 1 - length($msg) : $msgMaxLen;
					$amount = 0 if $amount < 0;
					$msg .= (length($msg) ? " " : "") . substr($msg[$i], 0, $amount) if $amount;
					sendMessage_send($sender, $type, $msg, $user);
					$msg[$i] = substr($msg[$i], $amount);
					undef $msg;
				}
			}
			if (length($msg[$i]) && length($msg) + length($msg[$i]) <= $msgMaxLen) {
				if (length($msg)) {
					if (!$space) {
						$msg .= " " . $msg[$i];
					} else {
						$space = 0;
						$msg .= $msg[$i];
					}
				} else {
					$msg .= $msg[$i];
				}
			} else {
				sendMessage_send($sender, $type, $msg, $user);
				$msg = $msg[$i];
			}
			if (length($msg) && $i == @msg - 1) {
				sendMessage_send($sender, $type, $msg, $user);
			}
		}
	}
}

sub sendMessage_send {
	my ($sender, $type, $msg, $user) = @_;

	if ($type eq "c") {
		$sender->sendChat($msg);
	} elsif ($type eq "g") {
		$sender->sendGuildChat($msg);
	} elsif ($type eq "p") {
		$sender->sendPartyChat($msg);
	} elsif ($type eq "bg") {
		$sender->sendBattlegroundChat($msg);
	} elsif ($type eq "pm") {
		%lastpm = (
			msg => $msg,
			user => $user
		);
		push @lastpm, {%lastpm} if ($user !~ '#\w+');
		$sender->sendPrivateMsg($user, $msg);
	} elsif ($type eq "k") {
		$sender->injectMessage($msg);
	} elsif ($type eq "cln") {
		$sender->sendClanChat($msg);
	}
}

# Keep track of when we last cast a skill
sub setSkillUseTimer {
	my ($skillID, $targetID, $wait) = @_;
	my $skill = new Skill(idn => $skillID);
	my $handle = $skill->getHandle();
	my $now = time;

	$char->{skills}{$handle}{time_used} = $now;
	delete $char->{time_cast};
	delete $char->{cast_cancelled};
	$char->{last_skill_time} = $now;
	$char->{last_skill_used} = $skillID;
	$char->{last_skill_target} = $targetID;

	if ($char->{combo_state}
		&& defined $char->{combo_state}{expires_at}
		&& $now <= $char->{combo_state}{expires_at}) {
		$char->{combo_state}{source_skill} = $skillID;
		$char->{combo_state}{target_id} = $targetID;
		$char->{combo_state}{skill_packet_at} = $now;

		my $target = defined $targetID ? Actor::get($targetID) : undef;
		my $target_name = $target ? $target->nameString() : 'no target';
		my $remaining_seconds = $char->{combo_state}{expires_at} - $now;
		$remaining_seconds = 0 if $remaining_seconds < 0;

		debug sprintf(
			"%s combo window synchronized with self skill packet: opener=%s, target=%s, delay=%dms, received_at=%.6f, skill_packet_at=%.6f, expires_at=%.6f, remaining=%.3fs\n",
			$char,
			$skill->getName(),
			$target_name,
			$char->{combo_state}{delay},
			$char->{combo_state}{received_at},
			$char->{combo_state}{skill_packet_at},
			$char->{combo_state}{expires_at},
			$remaining_seconds,
		), "parseMsg_comboDelay";
	}

	# increment monsterSkill maxUses counter
	if (defined $targetID && $skill->getOwnerType != Skill::OWNER_CHAR) {
		my $actor = Actor::get($targetID);
		$actor->{skillUses}{$skill->getHandle()}++;
	}

	# Set encore skill if applicable
	$char->{encoreSkill} = $skill if $targetID eq $accountID && $skillsEncore{$skill->getHandle()};
}

sub setPartySkillTimer {
	my ($skillID, $targetID) = @_;
	my $skill = new Skill(idn => $skillID);
	my $handle = $skill->getHandle();

	# set partySkill target_time
	my $i = $targetTimeout{$targetID}{$handle};
	$ai_v{"partySkill_${i}_time"} = time if $i ne "";
	$ai_v{"partySkill_${i}_target_time"}{$targetID} = time if $i ne "";
}

##
# boolean isCellOccupied(pos, ignore_actor)
# pos: position hash.
# ignore_actor: actor to ignore (usually self).
#
# Returns 1 if there is a player, npc or mob in the cell, otherwise return 0.
# TODO: Check if a character can move to a cell with a pet, elemental, homunculus or mercenary
sub isCellOccupied {
	my ($pos, $ignore_actor) = @_;

	if ($ignore_actor && $char && $ignore_actor->{ID} ne $char->{ID}) {
		return 1 if ($char->{pos_to}{x} == $pos->{x} && $char->{pos_to}{y} == $pos->{y});
	}

	foreach my $actor (@$playersList, @$monstersList, @$npcsList, @$petsList, @$slavesList, @$elementalsList) {
		next if ($ignore_actor && $ignore_actor->{ID} eq $actor->{ID});
		return 1 if ($actor->{pos_to}{x} == $pos->{x} && $actor->{pos_to}{y} == $pos->{y});
	}

	return 0;
}

##
# boolean setStatus(Actor actor, opt1, opt2, option)
# opt1: the state information of the actor.
# opt2: the ailment information of the actor.
# option: the "look" information of the actor.
# Returns: Whether the actor should be removed from the actor list.
#
# Sets the state, ailment, and "look" statuses of the actor.
# Does not include skillsstatus.txt items.
# TODO: move to Actor?
sub setStatus {
	my ($actor, $opt1, $opt2, $option) = @_;
	assert(defined $actor, "Can't set status of undef actor") if DEBUG;
	assertClass($actor, 'Actor') if DEBUG;
	my $changed = 0;

	my $match_id = sub {return ($_[0] == $_[1])};
	my $match_bitflag = sub {return (($_[0] & $_[1]) == $_[1])};

	# TODO: we could possibly make the search faster (binary search?)
	for (
		[$opt1, \%stateHandle, $match_id, 'state'],
		[$opt2, \%ailmentHandle, $match_bitflag, 'ailment'],
		[$option, \%lookHandle, $match_bitflag, 'look'],
	) {
		my ($option, $handle, $match, $name) = @$_;
		#next unless $option; # skip option 0 (no state, ailment, look has such id or bitflag) (we can't have this, the state resets its statuses using this)
		for (keys %$handle) {
			if (&$match($option, $_)) {
				unless ($actor->{statuses}{$handle->{$_}}) {
					$actor->{statuses}{$handle->{$_}}{time} = time;
					$actor->{statuses}{$handle->{$_}}{tick} = 0;
					statusMessage($actor, $handle->{$_}, 'now', 0, $name);
					$changed = 1;
				}
				#last; # stop this for loop if found (we cannot do this because of bit flag match must loop all)
			} elsif ($actor->{statuses}{$handle->{$_}}) {
				delete $actor->{statuses}{$handle->{$_}};
				statusMessage($actor, $handle->{$_}, 'no longer', 0, $name);
				$changed = 1;
				#last; # stop this for loop if found (we cannot do this because of bit flag match must loop all)
			}
		}
	}
	Plugins::callHook('changed_status',{
		actor => $actor,
		changed => $changed
	});

	# Remove perfectly hidden objects
	if ($actor->statusActive('EFFECTSTATE_SPECIALHIDING')) {
		if (UNIVERSAL::isa($actor, "Actor::Player")) {
			message TF("Found perfectly hidden %s\n", $actor->nameString());
			# message TF("Remove perfectly hidden %s\n", $actor->nameString());
			# $playersList->remove($actor);
			# Call the hook when a perfectly hidden player is detected
			# Plugins::callHook('perfect_hidden_player',undef);
			Plugins::callHook('perfect_hidden_player', {
				actor => $actor,
				changed => $changed
			});

		} elsif (UNIVERSAL::isa($actor, "Actor::Monster")) {
			message TF("Found perfectly hidden %s\n", $actor->nameString());
			# message TF("Remove perfectly hidden %s\n", $actor->nameString());
			# $monstersList->remove($actor);

		# NPCs do this on purpose (who knows why)
		} elsif (UNIVERSAL::isa($actor, "Actor::NPC")) {
			message TF("Found perfectly hidden %s\n", $actor->nameString());
			# message TF("Remove perfectly hidden %s\n", $actor->nameString());
			# $npcsList->remove($actor);
			Plugins::callHook('perfect_hidden_npc', {
				actor => $actor,
				changed => $changed
			});

		} elsif (UNIVERSAL::isa($actor, "Actor::Pet")) {
			message TF("Found perfectly hidden %s\n", $actor->nameString());
			# message TF("Remove perfectly hidden %s\n", $actor->nameString());
			# $petsList->remove($actor);
		}
		return 1;
	} else {
		return 0;
	}
}


# Increment counter for monster being casted on
sub countCastOn {
	my ($sourceID, $targetID, $skillID, $x, $y) = @_;
	return unless defined $targetID;

	my $source = Actor::get($sourceID);
	my $target = Actor::get($targetID);
	assertClass($source, 'Actor') if DEBUG;
	assertClass($target, 'Actor') if DEBUG;

	if ($targetID eq $accountID) {
		$source->{castOnToYou}++;
	} elsif ($target->isa('Actor::Player') || $target->isa('Actor::Slave')) {
		$source->{castOnToPlayer}{$targetID}++;
	} elsif ($target->isa('Actor::Monster')) {
		$source->{castOnToMonster}{$targetID}++;
	}
	if (isPartyAggroActorID($targetID, $target)) {
		$source->{castOnToParty}++;
	}

	if ($sourceID eq $accountID) {
		$target->{castOnByYou}++;
	} elsif ($source->isa('Actor::Player') || $source->isa('Actor::Slave')) {
		$target->{castOnByPlayer}{$sourceID}++;
	} elsif ($source->isa('Actor::Monster')) {
		$target->{castOnByMonster}{$sourceID}++;
	}
	if ($sourceID ne $accountID
	 && ($source->isa('Actor::Player') || $source->isa('Actor::Slave'))
	 && isPartyAggroActorID($sourceID, $source)
	) {
		$target->{castOnByParty}++;
	}
}

##
# boolean stripLanguageCode(String* msg)
# msg: a chat message, as sent by the RO server.
# Returns: whether the language code was stripped.
#
# Strip the language code character from a chat message.
sub stripLanguageCode {
	my $r_msg = shift;
	if ($masterServer->{chatLangCode}) {
		if ($$r_msg =~ /^\|..(.*)/) {
			$$r_msg = $1;
			return 1;
		} elsif ($$r_msg =~ /^(#main : \[.*\] )\|..(.*)/) {
			$$r_msg = $1.$2;
			return 1;
		}
		return 0;
	} else {
		return 0;
	}
}

##
# void switchConf(String filename)
# filename: a configuration file.
# Returns: 1 on success, 0 if $filename does not exist.
#
# Switch to another configuration file.
sub switchConfigFile {
	my $filename = shift;
	if (! -f $filename) {
		error TF("%s does not exist.\n", $filename);
		return 0;
	}

	Settings::setConfigFilename($filename);
	parseConfigFile($filename, \%config);
	return 1;
}

sub updateDamageTables {
	my ($sourceID, $targetID, $damage) = @_;
	if ($damage > 0 && (my $monster = $monstersList->getByID($targetID))) {
		$monster->{lastDamageFromSelfOrSlave} = $sourceID eq $accountID || isMySlaveID($sourceID) ? 1
			: $playersList->getByID($sourceID) || $slavesList->getByID($sourceID) || $monstersList->getByID($sourceID) ? 0
			: undef;
	}

	# Track deltaHp
	#
	# A player's "deltaHp" initially starts at 0.
	# When he takes damage, the damage is subtracted from his deltaHp.
	# When he is healed, this amount is added to the deltaHp.
	# If the deltaHp becomes positive, it is reset to 0.
	#
	# Someone with a lot of negative deltaHp is probably in need of healing.
	# This allows us to intelligently heal non-party members.
	if (my $target = Actor::get($targetID)) {
		$target->{deltaHp} -= $damage;
		$target->{deltaHp} = 0 if $target->{deltaHp} > 0;
	}

	if ($sourceID eq $accountID) {
		if ((my $monster = $monstersList->getByID($targetID))) {
			# You attack monster
			$monster->{dmgTo} += $damage;
			$monster->{dmgFromYou} += $damage;
			$monster->{numAtkFromYou}++;
			if ($damage <= ($config{missDamage} || 0)) {
				$monster->{missedFromYou}++;
				debug "Incremented missedFromYou count to $monster->{missedFromYou}\n", "attackMonMiss";
				$monster->{atkMiss}++;
			} else {
				if ($config{attackUpdateMonsterPos} && ($monster->{pos}{x} != $monster->{pos_to}{x} || $monster->{pos}{y} != $monster->{pos_to}{y})) {
					my $new_monster_pos = calcPosFromPathfinding($field, $monster);
					$monster->{pos} = $new_monster_pos;
					$monster->{pos_to} = $new_monster_pos;
					$monster->{time_move} = time;
					$monster->{time_move_calc} = 0;
					debug "Target monster $monster got hit by us during its movement, updating its position to $monster->{pos}{x} $monster->{pos}{y}.\n";
				}
				$monster->{atkMiss} = 0;
			}
			if ($config{teleportAuto_atkMiss} && $monster->{atkMiss} >= $config{teleportAuto_atkMiss}) {
				message T("Teleporting because of attack miss\n"), "teleport";
				ai_useTeleport(1);
			}
			if ($config{teleportAuto_atkCount} && $monster->{numAtkFromYou} >= $config{teleportAuto_atkCount}) {
				message TF("Teleporting after attacking a monster %d times\n", $config{teleportAuto_atkCount}), "teleport";
				ai_useTeleport(1);
			}

			if (AI::action() eq "attack" && mon_control($monster->{name},$monster->{nameID})->{attack_auto} == 3 && $damage) {
				# Mob-training, you only need to attack the monster once to provoke it
				message TF("%s (%s) has been provoked, searching another monster\n", $monster->{name}, $monster->{binID});
				$char->sendAttackStop;
				$char->dequeue;
			}


		}

	} elsif ((my $monster = $monstersList->getByID($sourceID))) {
		if (my $player = ($accountID eq $targetID && $char) || $playersList->getByID($targetID) || $slavesList->getByID($targetID)) {
			# Monster attacks player or slave
			$monster->{dmgFrom} += $damage;
			($accountID eq $targetID ? $monster->{dmgToYou} : $monster->{dmgToPlayer}{$targetID}) += $damage;
			$player->{dmgFromMonster}{$sourceID} += $damage;
			if ($damage == 0) {
				($accountID eq $targetID ? $monster->{missedYou} : $monster->{missedToPlayer}{$targetID}) += 1;
				$player->{missedFromMonster}{$sourceID}++;
			}
			$accountID eq $targetID && $monster->{attackedYou}++ unless (
					scalar(keys %{$monster->{dmgFromPlayer}}) ||
					scalar(keys %{$monster->{dmgToPlayer}}) ||
					$monster->{missedFromPlayer} ||
					$monster->{missedToPlayer}
				);
			if (existsInList($config{tankersList}, $player->{name}) ||
			    ($char->{slaves} && %{$char->{slaves}} && $char->{slaves}{$targetID} && %{$char->{slaves}{$targetID}}) ||
			    ($char->{party}{joined} && $char->{party}{users}{$targetID} && %{$char->{party}{users}{$targetID}})) {
				# Monster attacks party member or our slave
				$monster->{dmgToParty} += $damage;
				$monster->{missedToParty}++ if ($damage == 0);
			}
			$monster->{target} = $targetID;
			OpenKoreMod::updateDamageTables($monster) if (defined &OpenKoreMod::updateDamageTables);

			if (AI::state() == AI::AUTO() && ($accountID eq $targetID or $char->{slaves} && $char->{slaves}{$targetID})) {
				# object under our control
				my $teleport = 0;
				if (mon_control($monster->{name},$monster->{nameID})->{teleport_auto} == 2 && $damage){
					message TF("%s hit %s. Teleporting...\n",
						$monster, $player), "teleport";
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_deadly'} && $damage >= $player->{hp}
				      && !$player->statusActive('EFST_ILLUSION')) {
					message TF("%s can kill %s with the next %d dmg. Teleporting...\n",
						$monster, $player, $damage), "teleport";
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_maxDmg'} && $damage >= $config{$player->{configPrefix}.'teleportAuto_maxDmg'}
				      && !$player->statusActive('EFST_ILLUSION')
				      && !($config{$player->{configPrefix}.'teleportAuto_maxDmgInLock'} && $field->baseName eq $config{lockMap})) {
					message TF("%s hit %s for more than %d dmg. Teleporting...\n",
						$monster, $player, $config{$player->{configPrefix}.'teleportAuto_maxDmg'}), "teleport";
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_maxDmgInLock'} && $field->baseName eq $config{lockMap}
				      && $damage >= $config{$player->{configPrefix}.'teleportAuto_maxDmgInLock'}
				      && !$player->statusActive('EFST_ILLUSION')) {
					message TF("%s hit %s for more than %d dmg in lockMap. Teleporting...\n",
						$monster, $player, $config{$player->{configPrefix}.'teleportAuto_maxDmgInLock'}), "teleport";
					$teleport = 1;

				} elsif (($player->{sitting} || AI::inQueue("sitAuto"))
							&& $config{$player->{configPrefix}.'teleportAuto_attackedWhenSitting'}
							&& ($damage || $config{$player->{configPrefix}.'teleportAuto_attackedWhenSitting'} == 2)) {
					if ($damage) {
						message TF("%s hit %s while you are sitting. Teleporting...\n",
							$monster, $player), "teleport";
					} else {
						message TF("%s attacked %s while you are sitting. Teleporting...\n",
							$monster, $player), "teleport";
					}
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_totalDmg'}
				      && ($accountID eq $targetID ? $monster->{dmgToYou} : $monster->{dmgToPlayer}{$targetID}) >= $config{$player->{configPrefix}.'teleportAuto_totalDmg'}
				      && !$player->statusActive('EFST_ILLUSION')
				      && !($config{$player->{configPrefix}.'teleportAuto_totalDmgInLock'} && $field->baseName eq $config{lockMap})) {
					message TF("%s hit %s for a total of more than %d dmg. Teleporting...\n",
						$monster, $player, $config{$player->{configPrefix}.'teleportAuto_totalDmg'}), "teleport";
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_totalDmgInLock'} && $field->baseName eq $config{lockMap}
				      && ($accountID eq $targetID ? $monster->{dmgToYou} : $monster->{dmgToPlayer}{$targetID}) >= $config{$player->{configPrefix}.'teleportAuto_totalDmgInLock'}
				      && !$player->statusActive('EFST_ILLUSION')) {
					message TF("%s hit %s for a total of more than %d dmg in lockMap. Teleporting...\n",
						$monster, $player, $config{$player->{configPrefix}.'teleportAuto_totalDmgInLock'}), "teleport";
					$teleport = 1;

				} elsif ($config{$player->{configPrefix}.'teleportAuto_hp'} && percent_hp($player) <= $config{$player->{configPrefix}.'teleportAuto_hp'}) {
					message TF("%s hit %s when %s HP is under %d. Teleporting...\n",
						$monster, $player, $player->verb(T('your'), T('its')), $config{$player->{configPrefix}.'teleportAuto_hp'}), "teleport";
					$teleport = 1;

				} elsif ($accountID eq $targetID && $player->action eq "attack" && mon_control($monster->{name}, $monster->{nameID})->{attack_auto} == 3
					&& ($monster->{dmgToYou} || $monster->{missedYou} || $monster->{dmgFromYou})) {

					# Mob-training, stop attacking the monster if it has been attacking you
					message TF("%s has been provoked, searching another monster\n", $monster);
					$player->sendAttackStop;
					$player->dequeue;
				}
				ai_useTeleport(1, flee => 1) if ($teleport);
			}
		}

	} elsif ((my $player = $playersList->getByID($sourceID) || $slavesList->getByID($sourceID))) {
		if ((my $monster = $monstersList->getByID($targetID))) {
			# Player or Slave attacks monster
			$monster->{dmgTo} += $damage;
			$monster->{dmgFromPlayer}{$sourceID} += $damage;
			$monster->{lastAttackFrom} = $sourceID;
			$player->{dmgToMonster}{$targetID} += $damage;

			if ($damage == 0) {
				$monster->{missedFromPlayer}{$sourceID}++;
				$player->{missedToMonster}{$targetID}++;
			}

			if (existsInList($config{tankersList}, $player->{name}) || ($char->{slaves} && $char->{slaves}{$sourceID}) ||
			    ($char->{party}{joined} && $char->{party}{users}{$sourceID} && %{$char->{party}{users}{$sourceID}})) {
				$monster->{dmgFromParty} += $damage;

				if ($damage == 0) {
					$monster->{missedFromParty}++;
				}
			}
			OpenKoreMod::updateDamageTables($monster) if (defined &OpenKoreMod::updateDamageTables);
		}
	}
}

##
# updatePlayerNameCache(player)
# player: a player actor object.
sub updatePlayerNameCache {
	my ($player) = @_;

	return if (!$config{cachePlayerNames});

	# First, cleanup the cache. Remove entries that are too old.
	# Default life time: 15 minutes
	my $changed = 1;
	for (my $i = 0; $i < @playerNameCacheIDs; $i++) {
		my $ID = $playerNameCacheIDs[$i];
		if (timeOut($playerNameCache{$ID}{time}, $config{cachePlayerNames_duration})) {
			delete $playerNameCacheIDs[$i];
			delete $playerNameCache{$ID};
			$changed = 1;
		}
	}
	compactArray(\@playerNameCacheIDs) if ($changed);

	# Resize the cache if it's still too large.
	# Default cache size: 100
	while (@playerNameCacheIDs > $config{cachePlayerNames_maxSize}) {
		my $ID = shift @playerNameCacheIDs;
		delete $playerNameCache{$ID};
	}

	# Add this player name to the cache.
	my $ID = $player->{ID};
	if (!$playerNameCache{$ID}) {
		push @playerNameCacheIDs, $ID;
		my %entry = (
			name => $player->{name},
			guild => $player->{guild},
			time => time,
			lv => $player->{lv},
			jobID => $player->{jobID}
		);
		$playerNameCache{$ID} = \%entry;
	}
}

sub canUseTeleport {
	my ($use_lvl) = @_;

	# not in game
	return 0 if $net && $net->getState != Network::IN_GAME; # $net check is to not crash test

	my $current_map = $field ? $field->baseName : undef;
	my $randomTeleportBlocked = isRandomTeleportBlockedOnMap($current_map);
	my $teleportSkillBlocked = isTeleportSkillBlockedOnMap($current_map);
	my $returnTeleportBlocked = isReturnTeleportBlockedOnMap($current_map);
	my $teleportSkillSuppressed = _isTeleportSkillSuppressedByStatus();
	my $item;

	if ($use_lvl == 1) {
		return 0 if $randomTeleportBlocked;
	} elsif ($use_lvl == 2) {
		my $itemAvailable = 0;
		if (!$returnTeleportBlocked) {
			if ($config{teleportAuto_item2}) {
				$item = $char->inventory->getByName($config{teleportAuto_item2});
				$item = $char->inventory->getByNameID($config{teleportAuto_item2}) if (!($item) && $config{teleportAuto_item2} =~ /^\d{3,}$/);
			}
			$item = getButterflyWing() unless $item;
			if ($item) {
				my $cooldown = $char->{last_teleport_item_use}{$item->{nameID}};
				my $cooldownActive = (
					ref($cooldown) eq 'HASH'
					&& $cooldown->{timeout}
					&& !timeOut($cooldown->{time}, $cooldown->{timeout})
				);

				my $equipRequirementSatisfied = (
					!$item->equippable
					|| !$item->{type_equip}
					|| $item->{equipped}
					|| $item->{identified}
				);

				$itemAvailable = 1 if (!$cooldownActive && $equipRequirementSatisfied);
			}
		}
		return $itemAvailable if $char->{'muted'};

		my $chatAvailable = (!$returnTeleportBlocked && $config{saveMap_warpChatCommand}) ? 1 : 0;
		my $equipAvailable = (!$teleportSkillBlocked && !$teleportSkillSuppressed && Actor::Item::scanConfigAndCheck('teleportAuto_equip')) ? 1 : 0;
		my $skillAvailable = (!$teleportSkillBlocked && _canUseTeleportSkillAtLevel($use_lvl)) ? 1 : 0;

		return 1 if ($itemAvailable || $chatAvailable || $equipAvailable || $skillAvailable);
		return 0;
	}

	# 1 - check for usable items
	if($use_lvl == 1) {
		if ($config{teleportAuto_item1}) {
			$item = $char->inventory->getByName($config{teleportAuto_item1});
			$item = $char->inventory->getByNameID($config{teleportAuto_item1}) if (!($item) && $config{teleportAuto_item1} =~ /^\d{3,}$/);
		}
		$item = getFlyWing() unless $item;
	} else {
		if ($config{teleportAuto_item2}) {
			$item = $char->inventory->getByName($config{teleportAuto_item2});
			$item = $char->inventory->getByNameID($config{teleportAuto_item2}) if (!($item) && $config{teleportAuto_item2} =~ /^\d{3,}$/);
		}
		$item = getButterflyWing() unless $item;
	}

	if ($item) {
		my $cooldown = $char->{last_teleport_item_use}{$item->{nameID}};
		my $cooldownActive = (
			ref($cooldown) eq 'HASH'
			&& $cooldown->{timeout}
			&& !timeOut($cooldown->{time}, $cooldown->{timeout})
		);

		my $equipRequirementSatisfied = (
			!$item->equippable
			|| !$item->{type_equip}
			|| $item->{equipped}
			|| $item->{identified}
		);

		return 1 if (!$cooldownActive && $equipRequirementSatisfied);
	}
	
	# Mute prevents talking, usage of skills, and commands.
	return 0 if $char->{'muted'};

	# 2 - check for chat command
	return 1 if ($config{teleportAuto_useChatCommand} && $use_lvl == 1);
	return 1 if ($config{saveMap_warpChatCommand} && $use_lvl == 2);
	
	# 3 - check for equipments
	return 1 if(Actor::Item::scanConfigAndCheck('teleportAuto_equip'));

	# 4 - check for skill
	return 1 if _canUseTeleportSkillAtLevel($use_lvl);

	return 0;
}

sub _canUseTeleportSkillAtLevel {
	my ($use_lvl) = @_;
	return 0 unless $char;
	return 0 if _isTeleportSkillSuppressedByStatus();

	my $skill_level = ($char->{skills}{AL_TELEPORT}{lv}) ? $char->{skills}{AL_TELEPORT}{lv} : 0;
	return 0 if $skill_level < $use_lvl;

	my $skill = Skill->new(handle => 'AL_TELEPORT');
	my $sp_cost = $skill->getSP($use_lvl);
	return 1 unless defined $sp_cost;

	return ($char->{sp} // 0) >= $sp_cost;
}

sub _isTeleportSkillSuppressedByStatus {
	return 0 unless $char;
	return 1 if $char->{'muted'};
	return 1 if $char->statusActive('HEALTHSTATE_SILENCE, EFST_HEALTHSTATE_SILENCE');
	return 0;
}

sub getNoTeleportMapFlags {
	my ($map) = @_;
	return { noteleport => 0, noreturn => 0 } unless (defined $map && $map ne '');
	my ($base_map, undef) = Field::nameToBaseName(undef, $map);
	my $key = lc($base_map // $map);
	return $no_teleport_maps{$key} || { noteleport => 0, noreturn => 0 };
}

sub isRandomTeleportBlockedOnMap {
	my ($map) = @_;
	my $flags = getNoTeleportMapFlags($map);
	return $flags->{noteleport} ? 1 : 0;
}

sub isTeleportSkillBlockedOnMap {
	my ($map) = @_;
	my $flags = getNoTeleportMapFlags($map);
	return $flags->{noteleport} ? 1 : 0;
}

sub isReturnTeleportBlockedOnMap {
	my ($map) = @_;
	my $flags = getNoTeleportMapFlags($map);
	return $flags->{noreturn} ? 1 : 0;
}

##
# top10Listing(args)
# args: a 282 bytes packet representing 10 names followed by 10 ranks
#
# Returns a formatted list of [# ], Name and points
sub top10Listing {
	my ($args) = @_;

	my $msg = $args->{RAW_MSG};

	my @list;
	my @points;
	my $i;
	my $textList = "";
	for ($i = 0; $i < 10; $i++) {
		$list[$i] = unpack("Z24", substr($msg, 2 + (24*$i), 24));
	}
	for ($i = 0; $i < 10; $i++) {
		$points[$i] = unpack("V1", substr($msg, 242 + ($i*4), 4));
	}
	for ($i = 0; $i < 10; $i++) {
		$textList .= swrite("[@<] @<<<<<<<<<<<<<<<<<<<<<<<<    @>>>>>>>>>>",
			[$i+1, $list[$i], $points[$i]]);
	}

	return $textList;
}

##
# whenGroundStatus(target, statuses, mine)
# target: coordinates hash
# statuses: a comma-separated list of ground effects e.g. Safety Wall,Pneuma
# mine: if true, only consider ground effects that originated from me
#
# Returns 1 if $target has one of the ground effects specified by $statuses.
sub whenGroundStatus {
	my ($pos, $statuses, $mine) = @_;

	my ($x, $y) = ($pos->{x}, $pos->{y});
	for my $ID (@spellsID) {
		my $spell;
		next unless $spell = $spells{$ID};
		next if $mine && $spell->{sourceID} ne $accountID;
		if ($x == $spell->{pos}{x} &&
		    $y == $spell->{pos}{y}) {
			return 1 if existsInList($statuses, getSpellName($spell->{type}));
		}
	}
	return 0;
}

sub writeStorageLog {
	my ($show_error_on_fail) = @_;
	my $f;

	if (open($f, ">:utf8", $Settings::storage_log_file)) {
		print $f TF("---------- Storage %s -----------\n", getFormattedDate(int(time)));
		for my $item (@{$char->storage}) {

			my $display = sprintf "%2d [%6d] %s x %s", $item->{binID}, $item->{nameID}, $item->{name}, $item->{amount};
			# Translation Comment: Mark to show not identified items
			$display .= " -- " . T("Not Identified") if !$item->{identified};
			# Translation Comment: Mark to show broken items
			$display .= " -- " . T("Broken") if $item->{broken};
			print $f "$display\n";
		}
		# Translation Comment: Storage Capacity
		print $f TF("\nCapacity: %d/%d\n", $char->storage->items, $char->storage->items_max);
		print $f "-------------------------------\n";
		close $f;

		message T("Storage logged\n"), "success";

	} elsif ($show_error_on_fail) {
		error TF("Unable to write to %s\n", $Settings::storage_log_file);
	}
}

sub _targetWillLeaveClientSightSoon {
	my ($actor, $target) = @_;

	return unless ($timeout{ai_future_reachability_lookup}{timeout});

	return 0 unless ($field && $actor && $target);
	return 0 unless ($actor->{pos} && $actor->{pos_to} && $target->{pos} && $target->{pos_to});

	my $clientSight = $config{clientSight} || 17;

	my $delta = $timeout{ai_future_reachability_lookup}{timeout};

	my $futureActorPos = calcPosFromPathfinding($field, $actor, $delta);
	my $futureTargetPos = calcPosFromPathfinding($field, $target, $delta);
	my $futureDist = blockDistance($futureActorPos, $futureTargetPos);

	if ($futureDist >= $clientSight) {
		debug TF("[getBestTarget] Rejecting unstable edge target %s. Predicted dist in %.1fs %d.\n",
			$target, $delta, $futureDist), 'ai_attack';
		return 1;
	}

	return 0;
}

# TODO: Sometimes we had no LOS to attack mob and dropped it, but now it is following us and attacking us
# which means we now have LOS to is, it we should have a way to delete ai_attack_unfail and ai_attack_failedLOS
# timeouts in these cases.
sub _targetRecentlyFailedAttack {
	my ($actor, $target) = @_;

	return 0 unless ($actor && $target);

	my $failed_timeout_key = (
		exists $actor->{ai_attack_failed_timeout}
		&& defined $actor->{ai_attack_failed_timeout}
		&& $actor->{ai_attack_failed_timeout} ne ''
	)
		? $actor->{ai_attack_failed_timeout}
		: 'attack_failed';

	return 1 if (!timeOut($target->{attack_failedLOS}, $timeout{ai_attack_failedLOS}{timeout}));
	return 1 if (!timeOut($target->{$failed_timeout_key}, $timeout{ai_attack_unfail}{timeout}));

	return 0;
}

##
# getBestTarget(possibleTargets, attackCheckLOS, $attackCanSnipe, $actor, $configPrefix)
# possibleTargets: reference to an array of monsters' IDs
# attackCheckLOS: if set, non-LOS monsters are checked up
#
# Returns ID of the best target
sub getBestTarget {
	my ($possibleTargets, $attackCheckLOS, $attackCanSnipe, $actor, $configPrefix) = @_;
	if (!$possibleTargets) {
		return;
	}

	$actor ||= $char;
	$configPrefix ||= '';

	my $portalDist = $config{'attackMinPortalDistance'} || 4;
	my $playerDist = $config{'attackMinPlayerDistance'} || 1;

	my @noLOSMonsters;
	my @noLOSMonsters_pos;
	# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
	my $actorPos = calcPosFromPathfinding($field, $actor);

	my ($highestPri, $smallestDist, $bestTarget);

	# First of all we check monsters in LOS, then the rest of monsters
	
	my %plugin_args;
	$plugin_args{possibleTargets} = $possibleTargets;
	$plugin_args{attackCheckLOS} = $attackCheckLOS;
	$plugin_args{attackCanSnipe} = $attackCanSnipe;
	$plugin_args{actor} = $actor;
	$plugin_args{configPrefix} = $configPrefix;
	$plugin_args{return} = 0;
	Plugins::callHook('getBestTarget' => \%plugin_args);

	foreach (@{$possibleTargets}) {
		my $monster = $monsters{$_};
		next if _targetRecentlyFailedAttack($actor, $monster);

		# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
		my $targetPos = calcPosFromPathfinding($field, $monster);

		next if (positionNearPlayer($targetPos, $playerDist)
			|| positionNearPortal($targetPos, $portalDist)
		);

		my $control = mon_control($monster->{name},$monster->{nameID});
		if (defined $control) {
			next if ( ($control->{attack_auto} == -1)
				|| ($control->{attack_lvl} ne "" && $control->{attack_lvl} > $char->{lv})
				|| ($control->{attack_jlvl} ne "" && $control->{attack_jlvl} > $char->{lv_job})
				|| ($control->{attack_hp}  ne "" && $control->{attack_hp} > $char->{hp})
				|| ($control->{attack_sp}  ne "" && $control->{attack_sp} > $char->{sp})
				|| ($control->{attack_auto} == 3 && ($monster->{dmgToYou} || $monster->{missedYou} || $monster->{dmgFromYou}))
				|| ($control->{attack_auto} == 0 && !($monster->{dmgToYou} || $monster->{missedYou}))
			);
		}

		next if (_targetWillLeaveClientSightSoon($char, $monster));

		if (!$field->checkLOS($actorPos, $targetPos, $attackCanSnipe)) {
			push(@noLOSMonsters, $_);
			push(@noLOSMonsters_pos, $targetPos);
			next;
		}
		
		my $blockDist = blockDistance($actorPos, $targetPos);
		next if ($blockDist > $config{attackRouteMaxPathDistance});

		my $dist = adjustedBlockDistance($actorPos, $targetPos);
		my $priority = monsterPriority($monster->{name}, $monster->{nameID});

		if (!defined($bestTarget) || ($priority > $highestPri)) {
			$highestPri = $priority;
			$smallestDist = $dist;
			$bestTarget = $_;
		}
		if ((!defined($bestTarget) || $priority == $highestPri)
		  && (!defined($smallestDist) || $dist < $smallestDist)) {
			$highestPri = $priority;
			$smallestDist = $dist;
			$bestTarget = $_;
		}
	}
	if ($attackCheckLOS && !$bestTarget && scalar(@noLOSMonsters) > 0) {
		require Task::Route;
		my $solution;
		foreach my $index (0..$#noLOSMonsters) {
			
			# The most optimal solution is to include the path lenghts' comparison, however it will take
			# more time and CPU resources, so, we use rough solution with priority and distance comparison

			my $monster = $monsters{$noLOSMonsters[$index]};
			# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
			my $targetPos = $noLOSMonsters_pos[$index];

			# avoid get targets away from attackRouteMaxPathDistance
			next if(blockDistance($actorPos, $targetPos) >= $config{attackRouteMaxPathDistance});

			@{$solution} = ();
			unless (Task::Route->getRoute($solution, $field, $actorPos, $targetPos, $config{'route_avoidWalls'}, 0, 0, 1, 1)) {
				next;
			}

			if (scalar @{$solution} == 0) {
				next;
			}
			
			my $dist = scalar @{$solution};

			next if ($dist > $config{attackRouteMaxPathDistance});
			
			my $priority = monsterPriority($monster->{name}, $monster->{nameID});

			if (!defined($bestTarget) || ($priority > $highestPri)) {
				$highestPri = $priority;
				$smallestDist = $dist;
				$bestTarget = $noLOSMonsters[$index];
			}

			if ((!defined($bestTarget) || $priority == $highestPri)
			  && (!defined($smallestDist) || $dist < $smallestDist)) {
				$highestPri = $priority;
				$smallestDist = $dist;
				$bestTarget = $noLOSMonsters[$index];
			}
		}
	}
	return $bestTarget;
}

##
# boolean isSafe()
#
# Returns 1 if there is a player nearby (except party and homunculus) or 0 if not
sub isSafe {
	foreach (@playersID) {
		next if (!defined $_ || $_ eq '');
		if (!$char->{party}{users}{$_}) {
			return 0;
		}
	}
	return 1;
}

##
# boolean isSafeActorQuery(ID)
#
# Returns 1 if we are safe to query actor name by given actor ID.
sub isSafeActorQuery {
	my ($ID) = @_;
	foreach my $list ($playersList, $monstersList, $npcsList, $petsList, $slavesList) {
		my $actor = $list->getByID($ID);
		if ($actor) {
			# Do not AutoVivify here!
			if (defined $actor->{statuses} && %{$actor->{statuses}}) {
				if ( $actor->statusActive('EFFECTSTATE_SPECIALHIDING') || ($config{avoidHiddenActors} && ($actor->{type} == 111 || $actor->{type} == 139 || $actor->{type} == 2337)) ) { # HIDDEN_ACTOR TYPES
					return 0;
				}
			}
			return 0 if($actor->{avoid});
		}
	}
	return 1;
}

#######################################
#######################################
###CATEGORY: Actor's Actions Text
#######################################
#######################################

sub formatDamage {
	my ($damage) = @_;
	return $damage unless $sys{abbreviateDamage};
	return sprintf('%.1fM', $damage / 1_000_000) if abs($damage) >= 999_950;
	return sprintf('%.1fK', $damage / 1_000) if abs($damage) >= 1_000;
	return $damage;
}

##
# String attack_string(Actor source, Actor target, int damage, int delay)
#
# Generates a proper message string for when actor $source attacks actor $target.
sub attack_string {
	my ($source, $target, $damage, $delay) = @_;
	assertClass($source, 'Actor') if DEBUG;
	assertClass($target, 'Actor') if DEBUG;

	return TF("%s %s %s (Dmg: %s) (Delay: %sms)\n",
		$source->nameString,
		$source->verb(T('attack'), T('attacks')),
		$target->nameString($source),
		$damage, $delay);
}

sub skillCast_string {
	my ($source, $target, $x, $y, $skillName, $delay) = @_;
	assertClass($source, 'Actor') if DEBUG;
	assertClass($target, 'Actor') if DEBUG;

	return TF("%s %s %s on %s (Delay: %sms)\n",
		$source->nameString(),
		$source->verb(T('are casting'), T('is casting')),
		$skillName,
		($x != 0 || $y != 0) ? TF("location (%d, %d)", $x, $y) : $target->nameString($source),
		$delay);
}

sub skillUse_string {
	my ($source, $target, $skillName, $damage, $level, $delay) = @_;
	assertClass($source, 'Actor') if DEBUG;
	assertClass($target, 'Actor') if DEBUG;

	return sprintf("%s %s %s%s %s %s%s%s\n",
		$source->nameString(),
		$source->verb(T('use'), T('uses')),
		$skillName,
		($level != 65535 && $level != 4294967295) ? ' ' . TF("(Lv: %s)", $level) : '',
		T('on'),
		$target->nameString($source),
		($damage != -30000) ? ' ' . TF("(Dmg: %s)", formatDamage($damage) || T('Miss')) : '',
		($delay) ? ' ' . TF("(Delay: %sms)", $delay) : '');
}

sub skillUseLocation_string {
	my ($source, $skillName, $args) = @_;
	assertClass($source, 'Actor') if DEBUG;

	return sprintf("%s %s %s%s %s (%d, %d)\n",
		$source->nameString(),
		$source->verb(T('use'), T('uses')),
		$skillName,
		($args->{lv} != 65535 && $args->{lv} != 4294967295) ? ' ' . TF("(Lv: %s)", $args->{lv}) : '',
		T('on location'),
		$args->{x},
		$args->{y});
}

# TODO: maybe add other healing skill ID's?
sub skillUseNoDamage_string {
	my ($source, $target, $skillID, $skillName, $amount) = @_;
	assertClass($source, 'Actor') if DEBUG;
	assertClass($target, 'Actor') if DEBUG;

	return sprintf("%s %s %s %s %s%s\n",
		$source->nameString(),
		$source->verb(T('use'), T('uses')),
		$skillName,
		T('on'),
		$target->nameString($source),
		($skillID == 28) ? ' ' . TF("(Gained: %s hp)", $amount) : ($amount && $amount != 65535 && $amount != 4294967295) ? ' ' . TF("(Lv: %s)", $amount) : '');
}

our $statusMessages;

sub statusMessage {
	my ($actor, $handle, $mode, $seconds, $kind) = @_;
	my $domain = 'parseMsg_status' . ($kind || 'look');
	my $debug = !$kind && $actor->{ID} ne $accountID && !($char->{slaves} && $char->{slaves}{$actor->{ID}});
	my $level = $debug || ($kind && $actor->{ID} ne $accountID) ? 2 : 1;
	return if $debug && !Log::debugEnabled($domain, $level);
	return if existsInList($config{squelchStatuses}, $handle);
	return if $mode eq 'again' && ($handle =~ /^MAPTYPE_/ || existsInList($config{squelchStatusesAgain}, $handle));

	my $name = $statusName{$handle} // $handle;
	$name = "$kind: " . ($name || $handle) if $kind;
	my $log = $debug ? \&debug : \&message;
	unless ($statusMessages) {
		$log->(status_string($actor, $name, $mode, $seconds), $domain, $level);
		return;
	}

	my $id = refaddr($actor);
	my $subject = $actor->nameString;
	my $text = $name . _statusDuration($seconds);
	my $last = $statusMessages->[-1];
	if ($last && $last->{actor} == $id && $last->{subject} eq $subject && $last->{mode} eq $mode &&
			$last->{domain} eq $domain && $last->{log} == $log && $last->{level} == $level) {
		$last->{text} .= ", $text";
	} else {
		push @$statusMessages, {
			actor => $id, subject => $subject, mode => $mode, verb => _statusVerb($actor, $mode),
			text => $text, log => $log, domain => $domain, level => $level
		};
	}
}

sub Misc::StatusMessages::flush {
	my ($messages) = @_;
	local $statusMessages;
	for my $entry (splice @$messages) {
		my $msg = _formatStatus($entry->{subject}, $entry->{verb}, $entry->{text});
		$entry->{log}->($msg, $entry->{domain}, $entry->{level});
	}
}

sub Misc::StatusMessages::DESTROY {
	$_[0]->flush if @{$_[0]};
}

sub _statusDuration {
	my ($seconds) = @_;
	return $seconds ? ' ' . TF("(Duration: %ss)", $seconds) : '';
}

sub _statusVerb {
	my ($source, $mode) = @_;
	return $mode eq 'now' ? $source->verb(T('are now'), T('is now'))
		: $mode eq 'again' ? $source->verb(T('are again'), T('is again'))
		: $mode eq 'no longer' ? $source->verb(T('are no longer'), T('is no longer')) : $mode;
}

sub status_string {
	my ($source, $statusName, $mode, $seconds) = @_;
	assertClass($source, 'Actor') if DEBUG;
	return _formatStatus($source->nameString, _statusVerb($source, $mode), $statusName, _statusDuration($seconds));
}

sub _formatStatus {
	my ($subject, $verb, $name, $duration) = @_;

	# Translation Comment: "you/actor" "are/is now/again/nolonger" "status" "(duration)"
	return TF("%s %s: %s%s\n", $subject, $verb, $name, $duration // '');
}

#######################################
#######################################
###CATEGORY: AI Math
#######################################
#######################################

sub lineIntersection {
	my $r_pos1 = shift;
	my $r_pos2 = shift;
	my $r_pos3 = shift;
	my $r_pos4 = shift;
	my ($x1, $x2, $x3, $x4, $y1, $y2, $y3, $y4, $result, $result1, $result2);
	$x1 = $$r_pos1{'x'};
	$y1 = $$r_pos1{'y'};
	$x2 = $$r_pos2{'x'};
	$y2 = $$r_pos2{'y'};
	$x3 = $$r_pos3{'x'};
	$y3 = $$r_pos3{'y'};
	$x4 = $$r_pos4{'x'};
	$y4 = $$r_pos4{'y'};
	$result1 = ($x4 - $x3)*($y1 - $y3) - ($y4 - $y3)*($x1 - $x3);
	$result2 = ($y4 - $y3)*($x2 - $x1) - ($x4 - $x3)*($y2 - $y1);
	if ($result2 != 0) {
		$result = $result1 / $result2;
	}
	return $result;
}

sub percent_hp {
	my $r_hash = shift;
	if (!$$r_hash{'hp_max'}) {
		return undef;
	} else {
		return ($$r_hash{'hp'} / $$r_hash{'hp_max'} * 100);
	}
}

sub percent_sp {
	my $r_hash = shift;
	if (!$$r_hash{'sp_max'}) {
		return 0;
	} else {
		return ($$r_hash{'sp'} / $$r_hash{'sp_max'} * 100);
	}
}

sub percent_ap {
	my $r_hash = shift;
	if (!$$r_hash{'ap_max'}) {
		return 0;
	} else {
		return ($$r_hash{'ap'} / $$r_hash{'ap_max'} * 100);
	}
}

sub percent_weight {
	my $r_hash = shift;
	if (!$$r_hash{'weight_max'}) {
		return 0;
	} else {
		return ($$r_hash{'weight'} / $$r_hash{'weight_max'} * 100);
	}
}


#######################################
#######################################
###CATEGORY: Misc Functions
#######################################
#######################################

my $invalidGMNamePattern = '';

sub isGMName {
	my ($name) = @_;
	my $pattern = $config{avoidGM_namePattern};
	if ($pattern) {
		my $match = eval { scalar($name =~ /$pattern/) };
		return $match if defined $match;
		if ($invalidGMNamePattern ne $pattern) {
			$invalidGMNamePattern = $pattern;
			error TF("Invalid avoidGM_namePattern '%s', using the default pattern\n", $pattern);
		}
	}
	return $name =~ /^([a-z]?ro)?-?(Sub)?-?\[?GM\]?/i;
}

sub avoidGM_near {
	for my $player (@$playersList) {
		# skip this person if we dont know the name
		next if (!defined $player->{name});

		# Check whether this "GM" is on the ignore list in order to prevent false matches
		next if (existsInList($config{avoidGM_ignoreList}, $player->{name}));

		# check if this name matches the GM filter
		next unless isGMName($player->{name});

		my %args = (
			name => $player->{name},
			ID => $player->{nameID}
		);
		Plugins::callHook('avoidGM_near', \%args);
		return 1 if ($args{return});

		my $msg;
		if ($config{avoidGM_near} == 1) {
			# Mode 1: teleport & disconnect
			ai_useTeleport(1);
			$msg = TF("GM '%s' (%d) is nearby (%s), teleport & disconnect for %d seconds", $player->{name}, $player->{nameID}, $field->baseName, $config{avoidGM_reconnect});
			relog($config{avoidGM_reconnect}, 1);

		} elsif ($config{avoidGM_near} == 2) {
			# Mode 2: disconnect
			$msg = TF("GM '%s' (%d) is nearby (%s), disconnect for %s seconds", $player->{name}, $player->{nameID}, $field->baseName, $config{avoidGM_reconnect});
			relog($config{avoidGM_reconnect}, 1);

		} elsif ($config{avoidGM_near} == 3) {
			# Mode 3: teleport
			ai_useTeleport(1);
			$msg = TF("GM '%s' (%d) is nearby(%s), teleporting", $player->{name}, $player->{nameID}, $field->baseName);

		} elsif ($config{avoidGM_near} == 4) {
			# Mode 4: respawn
			ai_useTeleport(2);
			$msg = TF("GM '%s' (%d) is nearby (%s), respawning", $player->{name}, $player->{nameID}, $field->baseName);
		} elsif ($config{avoidGM_near} >= 5) {
			# Mode 5: respawn & disconnect
			ai_useTeleport(2);
			$msg = TF("GM '%s' (%d) is nearby (%s), respawning & disconnect for %d seconds", $player->{name}, $player->{nameID}, $field->baseName, $config{avoidGM_reconnect});
			relog($config{avoidGM_reconnect}, 1);
		}

		warning "$msg\n";
		chatLog("k", "*** $msg ***\n");

		return 1;
	}
	return 0;
}

sub avoidGM_talk {
	return 0 if ($net->clientAlive() || !$config{avoidGM_talk});
	my ($player_name, $nameID) = @_;

	# Check whether this "GM" is on the ignore list in order to prevent false matches
	return 0 if (existsInList($config{avoidGM_ignoreList}, $player_name));

	return 0 unless isGMName($player_name);

	my %args = (
		name => $player_name,
		ID => $nameID
	);
	Plugins::callHook('avoidGM_talk', \%args);
	return 1 if ($args{return});

	my $msg = TF("GM '%s' (%d) talked to you (%s), disconnect for %s seconds", $player_name, $nameID, $field->baseName, $config{avoidGM_reconnect});
	warning "$msg\n";
	chatLog("k", "*** $msg ***\n");
	relog($config{avoidGM_reconnect}, 1);
	return 1;
}

##
# avoidList_near()
# Returns: 1 if someone was detected, 0 if no one was detected.
#
# Checks if any of the surrounding players are on the avoid.txt avoid list.
# Disconnects / teleports if a player is detected.
sub avoidList_near {
	my $return = 0;
	if (defined $ai_v{avoidList_reconnect}) {
		return 1 if AI::inQueue('teleport');
		relog(delete $ai_v{avoidList_reconnect}, 1);
		return 1;
	}
	return if ($config{avoidList_inLockOnly} && $field->baseName ne $config{lockMap});

	for my $player (@$playersList) {
		# skip this person if we dont know the name
		next if (!defined $player->{name});
		# Check whether this Player is on the ignore list in order to prevent false matches
		next if (existsInList($config{avoidList_ignoreList}, $player->{name}));

		my $avoidPlayer = $avoid{Players}{lc($player->{name})};
		my $avoidID = $avoid{ID}{$player->{nameID}};
		my $avoidJob = $avoid{Jobs}{lc($jobs_lut{$player->{jobID}})};

		# next if the player is not on the avoid list
		next if (!$avoidPlayer and !$avoidID and !$avoidJob);

		my %args = (
			name => $player->{name},
			ID => $player->{nameID},
			jobID => $player->{jobID},
			Jobs => $jobs_lut{$player->{jobID}}
		);
		Plugins::callHook('avoidList_near', \%args);

		my $msg;
		if ( ($avoidPlayer && $avoidPlayer->{teleport_on_sight} == 1 && $avoidPlayer->{disconnect_on_sight} == 1)
			|| ($avoidID && $avoidID->{teleport_on_sight} == 1 && $avoidID->{disconnect_on_sight} == 1)
			|| ($avoidJob && $avoidJob->{teleport_on_sight} == 1 && $avoidJob->{disconnect_on_sight} == 1) ) {
			# like avoidGM_near Mode 1: teleport & disconnect
			ai_useTeleport(1);
			$msg = TF("Player %s (%d, %s) is nearby (%s), teleport & disconnect for %d seconds", $player->{name}, $player->{nameID}, $jobs_lut{$player->{jobID}}, $field->baseName, $config{avoidList_reconnect});
			$ai_v{avoidList_reconnect} = $config{avoidList_reconnect} || 5;
			$return = 1;

		} elsif ( ($avoidPlayer && $avoidPlayer->{teleport_on_sight} == 2 && $avoidPlayer->{disconnect_on_sight} == 1)
			|| ($avoidID && $avoidID->{teleport_on_sight} == 2 && $avoidID->{disconnect_on_sight} == 1)
			|| ($avoidJob && $avoidJob->{teleport_on_sight} == 2 && $avoidJob->{disconnect_on_sight} == 1) ) {
			# like avoidGM_near Mode 5: respawn & disconnect
			ai_useTeleport(2);
			$msg = TF("Player %s (%d, %s) is nearby (%s), respawning & disconnect for %d seconds", $player->{name}, $player->{nameID}, $jobs_lut{$player->{jobID}}, $field->baseName, $config{avoidList_reconnect});
			$ai_v{avoidList_reconnect} = $config{avoidList_reconnect} || 5;
			$return = 1;

		} elsif ( !$net->clientAlive() && ( ($avoidPlayer && $avoidPlayer->{disconnect_on_sight}) ||
			($avoidID && $avoidID->{disconnect_on_sight}) || ($avoidJob && $avoidJob->{disconnect_on_sight}) ) ) {
			# like avoidGM_near Mode 2: disconnect
			$msg = TF("Player %s (%d, %s) is nearby (%s), disconnect for %s seconds", $player->{name}, $player->{nameID}, $jobs_lut{$player->{jobID}}, $field->baseName, $config{avoidList_reconnect});
			relog($config{avoidList_reconnect}, 1);
			$return = 1;

		} elsif ( ($avoidPlayer && $avoidPlayer->{teleport_on_sight} == 1) || ($avoidID && $avoidID->{teleport_on_sight} == 1) || ($avoidJob && $avoidJob->{teleport_on_sight} == 1) ) {
			# like avoidGM_near Mode 3: teleport
			ai_useTeleport(1);
			$msg = TF("Player %s (%d, %s) is nearby (%s), teleporting", $player->{name}, $player->{nameID}, $jobs_lut{$player->{jobID}}, $field->baseName);
			$return = 1;

		} elsif ( ($avoidPlayer && $avoidPlayer->{teleport_on_sight} == 2) || ($avoidID && $avoidID->{teleport_on_sight} == 2) || ($avoidJob && $avoidJob->{teleport_on_sight} == 2) ) {
			# like avoidGM_near Mode 4: respawn
			ai_useTeleport(2);
			$msg = TF("Player %s (%d, %s) is nearby (%s), respawning", $player->{name}, $player->{nameID}, $jobs_lut{$player->{jobID}}, $field->baseName);
			$return = 1;
		}

		if ($msg) {
			warning "$msg\n";
			chatLog("k", "*** $msg ***\n");
		}
		return $return if defined $ai_v{avoidList_reconnect};

	}
	return $return;
}

sub avoidList_ID {
	return if defined $ai_v{avoidList_reconnect};
	return if (!($config{avoidList}) || ($config{avoidList_inLockOnly} && $field->baseName ne $config{lockMap}));

	my $avoidID = unpack("V", shift);
	if ($avoid{ID}{$avoidID} && $avoid{ID}{$avoidID}{disconnect_on_sight}) {
		my $msg = TF("Player with ID %s is nearby (%s), disconnect for %s seconds", $avoidID, $field->baseName, $config{avoidList_reconnect});
		warning "$msg\n";
		chatLog("k", "*** $msg ***\n");
		relog($config{avoidList_reconnect}, 1);
		return 1;
	}
	return 0;
}

sub avoidList_talk {
	return 0 if ($net->clientAlive() || !$config{avoidList});
	my ($player_name, $nameID) = @_;
	my $avoidPlayer = $avoid{Players}{lc($player_name)};
	my $avoidID = $avoid{ID}{$nameID};

	if ($avoidPlayer->{disconnect_on_chat} || $avoidID->{disconnect_on_chat}) {
		my $msg = TF("Player %s (%d) talked to you (%s), disconnect for %d seconds", $player_name, $nameID, $field->baseName, $config{avoidList_reconnect});
		warning "$msg\n";
		chatLog("k", "*** $msg ***\n");
		relog($config{avoidList_reconnect}, 1);
		return 1;
	}
	return 0;
}

sub compilePortals {
	my $checkOnly = shift;

	my %mapPortals;
	my %mapSpawns;
	my %missingMap;
	my $pathfinding;
	my @solution;
	my $field;

	# Collect portal source and destination coordinates per map
	foreach my $portal (keys %portals_lut) {
		$mapPortals{$portals_lut{$portal}{source}{map}}{$portal}{x} = $portals_lut{$portal}{source}{x};
		$mapPortals{$portals_lut{$portal}{source}{map}}{$portal}{y} = $portals_lut{$portal}{source}{y};
		foreach my $dest (keys %{$portals_lut{$portal}{dest}}) {
			next if $portals_lut{$portal}{dest}{$dest}{map} eq '';
			$mapSpawns{$portals_lut{$portal}{dest}{$dest}{map}}{$dest}{x} = $portals_lut{$portal}{dest}{$dest}{x};
			$mapSpawns{$portals_lut{$portal}{dest}{$dest}{map}}{$dest}{y} = $portals_lut{$portal}{dest}{$dest}{y};
		}
	}

	foreach my $portal (keys %portals_commands) {
		foreach my $dest (keys %{$portals_commands{$portal}{dest}}) {
			next if $portals_commands{$portal}{dest}{$dest}{map} eq '';
			$mapSpawns{$portals_commands{$portal}{dest}{$dest}{map}}{$dest}{x} = $portals_commands{$portal}{dest}{$dest}{x};
			$mapSpawns{$portals_commands{$portal}{dest}{$dest}{map}}{$dest}{y} = $portals_commands{$portal}{dest}{$dest}{y};
		}
	}

	foreach my $portal (keys %portals_spawns) {
		foreach my $dest (keys %{$portals_spawns{$portal}{dest}}) {
			next if $portals_spawns{$portal}{dest}{$dest}{map} eq '';
			$mapSpawns{$portals_spawns{$portal}{dest}{$dest}{map}}{$dest}{x} = $portals_spawns{$portal}{dest}{$dest}{x};
			$mapSpawns{$portals_spawns{$portal}{dest}{$dest}{map}}{$dest}{y} = $portals_spawns{$portal}{dest}{$dest}{y};
		}
	}

	foreach my $portal (keys %portals_airships) {
		$mapPortals{$portals_airships{$portal}{source}{map}}{$portal}{x} = $portals_airships{$portal}{source}{x};
		$mapPortals{$portals_airships{$portal}{source}{map}}{$portal}{y} = $portals_airships{$portal}{source}{y};
		foreach my $dest (keys %{$portals_airships{$portal}{dest}}) {
			next if $portals_airships{$portal}{dest}{$dest}{map} eq '';
			$mapSpawns{$portals_airships{$portal}{dest}{$dest}{map}}{$dest}{x} = $portals_airships{$portal}{dest}{$dest}{x};
			$mapSpawns{$portals_airships{$portal}{dest}{$dest}{map}}{$dest}{y} = $portals_airships{$portal}{dest}{$dest}{y};
		}
	}

	# teleport_items
	for my $entry (@{$teleport_items{list} || []}) {
		next unless $entry && ref($entry) eq 'HASH';
		next unless ($entry->{destMap} && defined $entry->{destX} && defined $entry->{destY});

		my $portal = join(' ', $entry->{destMap}, int($entry->{destX}), int($entry->{destY}));
		$mapSpawns{$entry->{destMap}}{$portal}{x} = $entry->{destX};
		$mapSpawns{$entry->{destMap}}{$portal}{y} = $entry->{destY};
	}

	$pathfinding = new PathFinding if (!$checkOnly);

	# Calculate LOS values from each spawn point per map to other portals on same map
	foreach my $map (sort keys %mapSpawns) {
		($map, undef) = Field::nameToBaseName(undef, $map); # Hack to clean up InstanceID
		foreach my $spawn (keys %{$mapSpawns{$map}}) {
			foreach my $portal (keys %{$mapPortals{$map}}) {
				next if $spawn eq $portal;
				next if $portals_los{$spawn}{$portal} ne '';
				return 1 if $checkOnly;
				if ((!$field || $field->baseName ne $map) && !$missingMap{$map}) {
					message TF("Processing map %s...\n", $map), "system";
					eval {
						$field = new Field(name => $map);
					};
					if ($@) {
						$missingMap{$map} = 1;
					}
				}
				if ($missingMap{$map}) {
					$portals_los{$spawn}{$portal} = 0;
					next;
				}

				my %start = %{$mapSpawns{$map}{$spawn}};
				my %dest = %{$mapPortals{$map}{$portal}};
				my $closest_start = $field->closestWalkableSpot(\%start, 1);
				my $closest_dest = $field->closestWalkableSpot(\%dest, 1);
				my $count;

				if (!defined $closest_start || !defined $closest_dest) {
					$count = 0;
				} else {
					$pathfinding->reset(
						start => $closest_start,
						dest  => $closest_dest,
						field => $field
						);
					$count = $pathfinding->runcount;
				}
				$portals_los{$spawn}{$portal} = ($count >= 0) ? $count : 0;
				debug "LOS in $map from $start{x},$start{y} to $dest{x},$dest{y}: $portals_los{$spawn}{$portal}\n";
			}
		}
	}
	return 0 if $checkOnly;

	# Write new portalsLOS.txt
	writePortalsLOS(Settings::getTableFilename("portalsLOS.txt"), \%portals_los);
	message TF("Wrote portals Line of Sight table to '%s'\n", Settings::getTableFilename("portalsLOS.txt")), "system";

	# Print warning for missing fields
	if (%missingMap) {
		warning T("----------------------------Error Summary----------------------------\n");
		warning TF("Missing: %s.fld2\n", $_) foreach (sort keys %missingMap);
		warning T("Note: LOS information for the above listed map(s) will be inaccurate;\n" .
			"      however it is safe to ignore if those map(s) are not used\n");
		warning "---------------------------------------------------------------------\n";
	}
}

sub compilePortals_check {
	return compilePortals(1);
}

sub suspendRouteSource {
	my ($nodeID, %args) = @_;
	return unless defined $nodeID && $nodeID ne '';

	my $dataset = $args{dataset} || 'portals_lut';
	my $routeSources = $dataset eq 'portals_airships' ? \%portals_airships : \%portals_lut;
	return unless exists $routeSources->{$nodeID};
	return if isRouteSourceRemoved($routeSources->{$nodeID});

	$routeSources->{$nodeID}{removed} = 1;

	my $entry = {
		time => time,
		name => $nodeID,
		dataset => $dataset,
	};

	push @portals_lut_missed, $entry;
	return $entry;
}

sub restoreSuspendedRouteSource {
	my ($entry) = @_;
	return unless $entry && ref($entry) eq 'HASH';
	return unless defined $entry->{name} && $entry->{name} ne '';

	my $dataset = $entry->{dataset} || 'portals_lut';
	my $routeSources = $dataset eq 'portals_airships' ? \%portals_airships : \%portals_lut;
	return unless exists $routeSources->{$entry->{name}};

	delete $routeSources->{$entry->{name}}{removed};
}

sub portalExists {
	my ($map, $r_pos) = @_;
	foreach (keys %portals_lut) {
		next if isRouteSourceRemoved($portals_lut{$_});
		if ($portals_lut{$_}{source}{map} eq $map
		    && $portals_lut{$_}{source}{x} == $r_pos->{x}
		    && $portals_lut{$_}{source}{y} == $r_pos->{y}) {
			return $_;
		}
	}
	return;
}

sub portalExists2 {
	my ($src, $src_pos, $dest, $dest_pos) = @_;
	my $srcx = $src_pos->{x};
	my $srcy = $src_pos->{y};
	my $destx = $dest_pos->{x};
	my $desty = $dest_pos->{y};
	my $destID = "$dest $destx $desty";

	foreach (keys %portals_lut) {
		my $entry = $portals_lut{$_};
		next if isRouteSourceRemoved($entry);
		if ($entry->{source}{map} eq $src
		 && $entry->{source}{x} == $srcx
		 && $entry->{source}{y} == $srcy
		 && $entry->{dest}{$destID}) {
			return $_;
		}
	}
	return;
}

sub portalExistsAirship {
	my ($map, $r_pos) = @_;
	foreach (keys %portals_airships) {
		next if isRouteSourceRemoved($portals_airships{$_});
		if ($portals_airships{$_}{source}{map} eq $map
		    && $portals_airships{$_}{source}{x} == $r_pos->{x}
		    && $portals_airships{$_}{source}{y} == $r_pos->{y}) {
			return $_;
		}
	}
	return;
}

sub redirectXKoreMessages {
	my ($type, $domain, $level, $globalVerbosity, $message, $user_data) = @_;

	return if ($config{'XKore_silent'} || $type eq "debug" || $level > 0 || $net->getState() != Network::IN_GAME || $XKore_dontRedirect);
	return if ($domain =~ /^(connection|startup|pm|publicchat|guildchat|guildnotice|selfchat|emotion|drop|inventory|deal|storage|input)$/);
	return if ($domain =~ /^(attack|skill|list|info|partychat|npc|route)/);

	$message =~ s/\n*$//s;
	$message =~ s/\n/\\n/g;
	sendMessage($messageSender, "k", $message);
}

sub countMonsterKill {
	my ($monster) = @_;
	return if $monster->{killCounted} || (defined $monster->{lastDamageFromSelfOrSlave} && !$monster->{lastDamageFromSelfOrSlave});
	$monster->{killCounted} = 1;
	my $i = 0;
	$i++ while $monsters_Killed[$i] && $monsters_Killed[$i]{nameID} ne $monster->{nameID};
	if ($monsters_Killed[$i]) {
		$monsters_Killed[$i]{count}++;
	} else {
		$monsters_Killed[$i] = {nameID => $monster->{nameID}, name => $monster->{name}, count => 1};
	}
	monsterLog($monsters_Killed[$i]{name});
}

sub monKilled {
	$monkilltime = time();
	# if someone kills it
	if (($monstarttime == 0) || ($monkilltime < $monstarttime)) {
		$monstarttime = 0;
		$monkilltime = 0;
	}
	$elasped = $monkilltime - $monstarttime;
	$totalelasped = $totalelasped + $elasped;
	if ($totalelasped == 0) {
		$dmgpsec = 0
	} else {
		$dmgpsec = $totaldmg / $totalelasped;
	}
}

# Resolves an actor ID into a name, getActorName returns nameString and this is also safer
# as it checks for ID definition
sub getActorNameSafe {
	my ($id) = @_;

	return unless (defined $id);

	my $actor = Actor::get($id);
	return unless ($actor);

	my $name = $actor->name;
	return unless ($name);

	return $name;
}

# Resolves a player or monster ID into a name
# Obsoleted by Actor module, don't use this!
sub getActorName {
	my $id = shift;

	if (!$id) {
		return T("Nothing");
	} else {
		my $hash = Actor::get($id);
		return $hash->nameString;
	}
}

# Resolves a pair of player/monster IDs into names
sub getActorNames {
	my ($sourceID, $targetID, $verb1, $verb2) = @_;

	my $source = getActorName($sourceID);
	my $verb = $source eq 'You' ? $verb1 : $verb2;
	my $target;

	if ($targetID eq $sourceID) {
		if ($targetID eq $accountID) {
			$target = 'yourself';
		} else {
			$target = 'self';
		}
	} else {
		$target = getActorName($targetID);
	}

	return ($source, $verb, $target);
}

# return ID based on name if party member is online
sub findPartyUserID {
	if ($char->{party}{joined}) {
		my $partyUserName = shift;
		for (my $j = 0; $j < @partyUsersID; $j++) {
	        	next if ($partyUsersID[$j] eq "");
			if ($partyUserName eq $char->{party}{users}{$partyUsersID[$j]}{name}
				&& $char->{party}{users}{$partyUsersID[$j]}{online}) {
				return $partyUsersID[$j];
			}
		}
	}

	return undef;
}

# fill in a hash of NPC information either based on location ("map x y")
sub getNPCInfo {
	my $id = shift;
	my $return_hash = shift;

	undef %{$return_hash};

	my ($map, $x, $y) = split(/ +/, $id, 3);

	$$return_hash{map} = $map;
	$$return_hash{pos}{x} = $x;
	$$return_hash{pos}{y} = $y;

	if (($$return_hash{map} ne "") && ($$return_hash{pos}{x} ne "") && ($$return_hash{pos}{y} ne "")) {
		$$return_hash{ok} = 1;
	} else {
		error TF("Invalid NPC information for autoBuy, autoSell or autoStorage! (%s)\n", $id);
	}
}

sub getEquippedItemSlot {
	my ($slot) = @_;
	return unless defined $slot;
	return unless $char && $char->{equipment};
	return $char->{equipment}{$slot};
}

sub skillOnCooldown {
	my ($skill) = @_;
	my $handle = $skill->getHandle or return 0;
	my $cooldown = $char->{statuses}{$handle . '_DELAY'};
	return 0 unless ($cooldown && $cooldown->{tick});
	return !($char->{permitSkill} && $char->{permitSkill}->getHandle eq $handle);
}

sub checkSelfCondition {
	my ($prefix, $ai_state) = @_;
	return 0 if (!$prefix);
	return 0 if ($config{$prefix . "_disabled"});
	$ai_state = AI::state() unless defined $ai_state;

	return 0 if ($config{$prefix."_whenIdle"} && !AI::isIdle());

	return 0 if ($config{$prefix."_whenNotIdle"} && AI::isIdle());

	my $realMyPos = calcPosFromPathfinding($field, $char);
	
	# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here in these checks?

	# *_manualAI 0 = auto only
	# *_manualAI 1 = manual only
	# *_manualAI 2 = auto or manual
	if ($config{$prefix . "_manualAI"} == 0 || !(defined $config{$prefix . "_manualAI"})) {
		return 0 unless $ai_state == AI::AUTO();
	} elsif ($config{$prefix . "_manualAI"} == 1){
		return 0 unless $ai_state == AI::MANUAL();
	} else {
		return 0 if $ai_state == AI::OFF();
	}

	if ($config{$prefix . "_hp"}) {
		if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->hp_percent, $1));
		} else {
			return 0 if (!inRange($char->{hp}, $config{$prefix."_hp"}));
		}
	}

	if ($config{$prefix."_sp"}) {
		if ($config{$prefix."_sp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->sp_percent, $1));
		} else {
			return 0 if (!inRange($char->{sp}, $config{$prefix."_sp"}));
		}
	}

	if ($config{$prefix . "_ap"}) {
		if ($config{$prefix."_ap"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->ap_percent, $1));
		} else {
			return 0 if (!inRange($char->{ap}, $config{$prefix."_ap"}));
		}
	}

	if ($config{$prefix."_weight"}) {
		if ($config{$prefix."_weight"} =~ /^(.*)\%$/) {
			return 0 if $char->{weight_max} && !inRange($char->weight_percent, $1);
		} else {
			return 0 if !inRange($char->{weight}, $config{$prefix."_weight"});
		}
	}

	my $has_homunculus = $char->has_homunculus;

	if ($config{$prefix."_homunculus"} =~ /\S/) {
		return 0 if (($config{$prefix."_homunculus"} && !$has_homunculus) || (!$config{$prefix."_homunculus"} && $has_homunculus));
	}

	if ($config{$prefix . "_homunculus_hp"}) {
		return 0 unless ($has_homunculus);
		if ($config{$prefix."_homunculus_hp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->{homunculus}->hp_percent, $1));
		} else {
			return 0 if (!inRange($char->{homunculus}{hp}, $config{$prefix."_homunculus_hp"}));
		}
	}

	if ($config{$prefix."_homunculus_sp"}) {
		return 0 unless ($has_homunculus);
		if ($config{$prefix."_homunculus_sp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->{homunculus}->sp_percent, $1));
		} else {
			return 0 if (!inRange($char->{homunculus}{sp}, $config{$prefix."_homunculus_sp"}));
		}
	}

	if ($config{$prefix."_homunculus_onAction"}) {
		return 0 unless ($has_homunculus);
		return 0 unless (existsInList($config{$prefix . "_homunculus_onAction"}, $char->{homunculus}->action()));
	}

	if ($config{$prefix."_homunculus_notOnAction"}) {
		return 0 unless ($has_homunculus);
		return 0 if (existsInList($config{$prefix . "_homunculus_notOnAction"}, $char->{homunculus}->action()));
	}

	if ($config{$prefix."_homunculus_whenIdle"}) {
		return 0 unless ($has_homunculus);
		return 0 unless ($char->{homunculus}->isIdle);
	}

	if ($config{$prefix."_homunculus_whenNotIdle"}) {
		return 0 unless ($has_homunculus);
		return 0 if ($char->{homunculus}->isIdle);
	}

	if ($config{$prefix."_homunculus_dead"} =~ /\S/) {
		return 0 if (exists $char->{homunculus_info} && $config{$prefix."_homunculus_dead"} && $char->{homunculus_info}{dead} == 0);
		return 0 if (exists $char->{homunculus_info} && !$config{$prefix."_homunculus_dead"} && $char->{homunculus_info}{dead} == 1);
	}

	if ($config{$prefix."_homunculus_resting"} =~ /\S/) {
		return 0 if (exists $char->{homunculus_info} && $config{$prefix."_homunculus_resting"} && $char->{homunculus_info}{vaporized} == 0);
		return 0 if (exists $char->{homunculus_info} && !$config{$prefix."_homunculus_resting"} && $char->{homunculus_info}{vaporized} == 1);
	}

	if ($config{$prefix."_homunculus_noinfo_dead"} =~ /\S/) {
		return 0 if ($config{$prefix."_homunculus_noinfo_dead"} && exists $char->{homunculus_info} && exists $char->{homunculus_info}{dead} && defined $char->{homunculus_info}{dead});
		return 0 if (!$config{$prefix."_homunculus_noinfo_dead"} && (!exists $char->{homunculus_info} || !exists $char->{homunculus_info}{dead} || !defined $char->{homunculus_info}{dead}));
	}

	if ($config{$prefix."_homunculus_noinfo_resting"} =~ /\S/) {
		return 0 if ($config{$prefix."_homunculus_noinfo_resting"} && exists $char->{homunculus_info} && exists $char->{homunculus_info}{vaporized} && defined $char->{homunculus_info}{vaporized});
		return 0 if (!$config{$prefix."_homunculus_noinfo_resting"} && (!exists $char->{homunculus_info} || !exists $char->{homunculus_info}{vaporized} || !defined $char->{homunculus_info}{vaporized}));
	}

	my $has_mercenary = $char->has_mercenary;

	if ($config{$prefix."_mercenary"} =~ /\S/) {
		return 0 if (($config{$prefix."_mercenary"} && !$has_mercenary) || (!$config{$prefix."_mercenary"} && $has_mercenary));
	}

	if ($config{$prefix . "_mercenary_hp"}) {
		return 0 unless ($has_mercenary);
		if ($config{$prefix."_mercenary_hp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->{mercenary}->hp_percent, $1));
		} else {
			return 0 if (!inRange($char->{mercenary}{hp}, $config{$prefix."_mercenary_hp"}));
		}
	}

	if ($config{$prefix."_mercenary_sp"}) {
		return 0 unless ($has_mercenary);
		if ($config{$prefix."_mercenary_sp"} =~ /^(.*)\%$/) {
			return 0 if (!inRange($char->{mercenary}->sp_percent, $1));
		} else {
			return 0 if (!inRange($char->{mercenary}{sp}, $config{$prefix."_mercenary_sp"}));
		}
	}

	if ($config{$prefix . "_mercenary_whenStatusActive"}) {
		return 0 unless ($has_mercenary);
		return 0 unless $char->{mercenary}->statusActive($config{$prefix . "_mercenary_whenStatusActive"});
	}
	if ($config{$prefix . "_mercenary_whenStatusInactive"}) {
		return 0 unless ($has_mercenary);
		return 0 if $char->{mercenary}->statusActive($config{$prefix . "_mercenary_whenStatusInactive"});
	}

	if ($config{$prefix."_mercenary_onAction"}) {
		return 0 unless ($has_mercenary);
		return 0 unless (existsInList($config{$prefix . "_mercenary_onAction"}, $char->{mercenary}->action()));
	}

	if ($config{$prefix."_mercenary_notOnAction"}) {
		return 0 unless ($has_mercenary);
		return 0 if (existsInList($config{$prefix . "_mercenary_notOnAction"}, $char->{mercenary}->action()));
	}

	if ($config{$prefix."_mercenary_whenIdle"}) {
		return 0 unless ($has_mercenary);
		return 0 unless ($char->{mercenary}->isIdle);
	}

	if ($config{$prefix."_mercenary_whenNotIdle"}) {
		return 0 unless ($has_mercenary);
		return 0 if ($char->{mercenary}->isIdle);
	}

	# check skill use SP if this is a 'use skill' condition
	if ($prefix =~ /skill|attackComboSlot/i) {
		my $skill = Skill->new(auto => $config{$prefix});
		return 0 if ($prefix !~ /^attackSkillSlot_/ && skillOnCooldown($skill));
		if ($char->checkSkillOwnership ($skill)) {
			return 0 unless ($char->getSkillLevel($skill)
							|| $config{$prefix."_equip_leftAccessory"}
							|| $config{$prefix."_equip_rightAccessory"}
							|| $config{$prefix."_equip_leftHand"}
							|| $config{$prefix."_equip_rightHand"}
							|| $config{$prefix."_equip_robe"}
							|| $config{$prefix."_equip_topHead"}
							|| $config{$prefix."_equip_midHead"}
							|| $config{$prefix."_equip_lowHead"}
							);
			my $level = $config{$prefix . "_lvl"} || $char->getSkillLevel($skill);
			$level = 1 if ($prefix =~ /^(?:useSelf_skill|partySkill)_\d+$/ && $config{useSelf_skill_smartHeal} && !$config{$prefix . "_noSmartHeal"} && $skill->getHandle eq 'AL_HEAL');
			return 0 unless ($char->{sp} >= $skill->getSP($level));
			
		} elsif ($has_homunculus && $char->{homunculus}->checkSkillOwnership($skill)) {
			return 0 unless ($char->{homunculus}->getSkillLevel($skill));
			
		} elsif ($has_mercenary && $char->{mercenary}->checkSkillOwnership($skill)) {
			return 0 unless ($char->{mercenary}->getSkillLevel($skill));
		}
	}

	if (defined $config{$prefix . "_skill"}) {
		foreach my $input (split / *, */, $config{$prefix."_skill"}) {
			my ($skillName, $reqLevel) = $input =~ /(.*?)(?:\s+([><]=? *\d+))?$/;
			$reqLevel = '>0' if $reqLevel eq '';
			my $skill = Skill->new(auto => $skillName);
			my $skillLevel = $char->getSkillLevel($skill);
 			return 0 if !inRange($skillLevel, $reqLevel);
		}
	}

	if (defined $config{$prefix . "_aggressives"}) {
		return 0 unless (inRange(scalar ai_getAggressives(), $config{$prefix . "_aggressives"}));
	}

	if (defined $config{$prefix . "_partyAggressives"}) {
		return 0 unless (inRange(scalar ai_getAggressives(undef, 1), $config{$prefix . "_partyAggressives"}));
	}

	if ($config{$prefix . "_stopWhenHit"} > 0) { return 0 if (scalar ai_getMonstersAttacking($accountID)); }

	if ($config{$prefix . "_whenFollowing"} && $config{follow}) {
		return 0 if (!checkFollowMode());
	}

	if ($config{$prefix . "_whenStatusActive"}) {
		return 0 unless $char->statusActive($config{$prefix . "_whenStatusActive"});
	}
	if ($config{$prefix . "_whenStatusInactive"}) {
		return 0 if $char->statusActive($config{$prefix . "_whenStatusInactive"});
	}


	if ($config{$prefix . "_inQueue"}) { return 0 unless AI::inQueue($config{$prefix . "_inQueue"}); }
	if ($config{$prefix . "_notInQueue"}) { return 0 if AI::inQueue($config{$prefix . "_notInQueue"}); }
	if ($config{$prefix . "_onAction"}) { return 0 unless (existsInList($config{$prefix . "_onAction"}, AI::action())); }
	if ($config{$prefix . "_notOnAction"}) { return 0 if (existsInList($config{$prefix . "_notOnAction"}, AI::action())); }
	if ($config{$prefix . "_spirit"}) {return 0 unless (inRange(defined $char->{spirits} ? $char->{spirits} : 0, $config{$prefix . "_spirit"})); }
	if ($config{$prefix . "_amuletType"}) {return 0 unless $config{$prefix . "_amuletType"} eq $char->{amuletType}; }

	if ($config{$prefix . "_timeout"}) { return 0 unless timeOut($ai_v{$prefix . "_time"}, $config{$prefix . "_timeout"}) }
	if ($config{$prefix . "_inLockOnly"} > 0) { return 0 unless ($field && $field->baseName eq $config{lockMap}); }
	if ($config{$prefix . "_notWhileSitting"} > 0) { return 0 if ($char->{sitting}); }
	if ($config{$prefix . "_notWhileCasting"} > 0) { return 0 if (exists $char->{casting}); }
	if ($config{$prefix . "_whileCasting"} > 0) { return 0 unless (exists $char->{casting}); }
	if ($config{$prefix . "_notWhileBeingCasted"}) { return 0 if actorIsBeingCastedOn($char, $config{$prefix . "_notWhileBeingCasted"}); }
	if ($config{$prefix . "_whileBeingCasted"}) { return 0 unless actorIsBeingCastedOn($char, $config{$prefix . "_whileBeingCasted"}); }
	if ($config{$prefix . "_whenNoNearPartyMemberCasting"}) { return 0 if nearPartyMemberIsCasting($config{$prefix . "_whenNoNearPartyMemberCasting"}); }
	if ($config{$prefix . "_whenNearPartyMemberCasting"}) { return 0 unless nearPartyMemberIsCasting($config{$prefix . "_whenNearPartyMemberCasting"}); }
	if ($config{$prefix . "_notInTown"} > 0) { return 0 if ($field && $field->isCity); }
	if ($config{$prefix . "_inTown"} > 0) { return 0 unless ($field && $field->isCity); }

	my $check_not_monsters = defined $config{$prefix . "_notMonsters"} && !($prefix =~ /skillSlot/i) && !($prefix =~ /ComboSlot/i);
	my $check_monsters = defined $config{$prefix . "_monsters"} && !($prefix =~ /skillSlot/i) && !($prefix =~ /ComboSlot/i);
	
	if ($check_monsters) {
		my $exists;
		foreach (ai_getAggressives()) {
			if (existsInList($config{$prefix . "_monsters"}, $monsters{$_}->name) ||
				existsInList($config{$prefix . "_monsters"}, $monsters{$_}->{nameID})) {
				$exists = 1;
				last;
			}
		}
		return 0 unless $exists;
	}

	if ($check_not_monsters) {
		my $exists;
		foreach (ai_getAggressives()) {
			if (existsInList($config{$prefix . "_notMonsters"}, $monsters{$_}->name) ||
				existsInList($config{$prefix . "_notMonsters"}, $monsters{$_}->{nameID})) {
				return 0;
			}
		}
	}
	
    if (defined $config{$prefix . "_monstersCount"}) {
		my $max_dist = defined $config{$prefix . "_monstersCountDist"} ? $config{$prefix . "_monstersCountDist"} : 0;

		my $found = 0;
		for my $monster (@$monstersList) {
			if ( $check_not_monsters && (existsInList($config{$prefix . "_notMonsters"}, $monster->{name}) || existsInList($config{$prefix . "_notMonsters"}, $monster->{nameID}))) {
				next;
			}
			if ( $check_monsters && !(existsInList($config{$prefix . "_monsters"}, $monster->{name}) || existsInList($config{$prefix . "_monsters"}, $monster->{nameID}))) {
				next;
			}
			if ($max_dist) {
				my $realMonsterPos = calcPosFromPathfinding($field, $monster);
				my $dist = blockDistance($realMyPos, $realMonsterPos);
				next if ($dist > $max_dist);
			}

			$found++;
		}
		return 0 unless (inRange($found, $config{$prefix . "_monstersCount"}));
	}

	if ($config{$prefix . "_defendMonsters"}) {
		my $exists;
		foreach (ai_getMonstersAttacking($accountID)) {
			if (existsInList($config{$prefix . "_defendMonsters"}, $monsters{$_}->name) ||
				existsInList($config{$prefix . "_defendMonsters"}, $monsters{$_}->{nameID})) {
				$exists = 1;
				last;
			}
		}
		return 0 unless $exists;
	}

	if ($config{$prefix."_inInventory"}) {
		return 0 if (!$char->inventory->isReady());
		foreach my $input (split / *, */, $config{$prefix."_inInventory"}) {
			my ($itemName, $count) = $input =~ /(.*?)(?:\s+([><]=? *\d+))?$/;
			$count = '>0' if $count eq '';
			return 0 if !inRange($char->inventory->sumByName($itemName), $count);
		}
	}

	if ($config{$prefix."_inInventoryID"}) {
		return 0 if (!$char->inventory->isReady());
		foreach my $input (split / *, */, $config{$prefix."_inInventoryID"}) {
			my ($itemName, $count) = $input =~ /^(.*?)(?:\s*([><]=? *\d+))?$/;
			$count = '>0' if $count eq '';
			return 0 if !inRange($char->inventory->sumByNameID($itemName), $count);
		}
	}

	if ($config{$prefix."_inCart"}) {
		return 0 if (!$char->cart->isReady());
		foreach my $input (split / *, */, $config{$prefix."_inCart"}) {
			my ($item,$count) = $input =~ /(.*?)(?:\s+([><]=? *\d+))?$/;
			$count = '>0' if $count eq '';
			my $item = $char->cart->getByName($item);
			return 0 if !inRange(!$item ? 0 : $item->{amount}, $count);
		}
	}

	if ($config{$prefix."_inCartID"}) {
		return 0 if (!$char->cart->isReady());
		foreach my $input (split / *, */, $config{$prefix."_inCartID"}) {
			my ($itemID,$count) = $input =~ /(.*?)(?:\s+([><]=? *\d+))?$/;
			$count = '>0' if $count eq '';
			my $item = $char->cart->getByNameID($itemID);
			return 0 if !inRange(!$item ? 0 : $item->{amount}, $count);
		}
	}

	if ($config{$prefix."_cartActive"}) {
		my $wanted = ($config{$prefix."_cartActive"} ? 1 : 0);
		my $is_active = ($char->cart->isReady()) ? 1 : 0;
		return 0 if ($wanted != $is_active);
	}

	if ($config{$prefix."_whenGround"}) {
		return 0 unless whenGroundStatus(calcPosition($char), $config{$prefix."_whenGround"});
	}

	if ($config{$prefix."_whenNotGround"}) {
		return 0 if whenGroundStatus(calcPosition($char), $config{$prefix."_whenNotGround"});
	}

	if ($config{$prefix."_whenPermitSkill"}) {
		return 0 unless $char->{permitSkill} &&
			$char->{permitSkill}->getIDN == Skill->new(auto => $config{$prefix."_whenPermitSkill"})->getIDN;
	}

	if ($config{$prefix."_whenNotPermitSkill"}) {
		return 0 if $char->{permitSkill} &&
			$char->{permitSkill}->getIDN == Skill->new(auto => $config{$prefix."_whenNotPermitSkill"})->getIDN;
	}

	if ($config{$prefix."_whenFlag"}) {
		return 0 unless $flags{$config{$prefix."_whenFlag"}};
	}
	if ($config{$prefix."_whenNotFlag"}) {
		return 0 unless !$flags{$config{$prefix."_whenNotFlag"}};
	}

	if ($config{$prefix."_onlyWhenSafe"}) {
		return 0 if !isSafe();
	}

	if (exists $config{$prefix."_nearPortal"} && defined $config{$prefix."_nearPortal"}) {
		my $is_portal_near = 0;
		my $pos = calcPosition($char);
		for my $portal (@$portalsList) {
			if (blockDistance($pos, $portal->{pos}) <= 2) {
				$is_portal_near = 1;
				last;
			}
		}
		if ($config{$prefix."_nearPortal"} == 0) {
			return 0 if ($is_portal_near);

		} elsif ($config{$prefix."_nearPortal"} == 1) {
			return 0 unless ($is_portal_near);
		}
	}

	if ($config{$prefix."_inMap"}) {
		return 0 unless ($field && existsInList($config{$prefix . "_inMap"}, $field->baseName));
	}

	if ($config{$prefix."_notInMap"}) {
		return 0 if ($field && existsInList($config{$prefix . "_notInMap"}, $field->baseName));
	}

	if ($config{$prefix."_whenEquipped"}) {
		my $item = Actor::Item::get($config{$prefix."_whenEquipped"});
		return 0 unless $item && $item->{equipped};
	}

	if ($config{$prefix."_whenNotEquipped"}) {
		my $item = Actor::Item::get($config{$prefix."_whenNotEquipped"});
		return 0 if $item && $item->{equipped};
	}

	if ($config{$prefix."_whenNotEquipped"}) {
		my $item = Actor::Item::get($config{$prefix."_whenNotEquipped"});
		return 0 if $item && $item->{equipped};
	}

	if (exists $config{$prefix.'_whenEquip_Right_Hand_Empty'} && defined $config{$prefix.'_whenEquip_Right_Hand_Empty'}) {
		my $wanted = $config{$prefix.'_whenEquip_Right_Hand_Empty'} ? 0 : 1;
		my $is_empty = getEquippedItemSlot('rightHand') ? 0 : 1;
		return 0 if $wanted != $is_empty;
	}

	if (exists $config{$prefix.'_whenEquip_Left_Hand_Empty'} && defined $config{$prefix.'_whenEquip_Left_Hand_Empty'}) {
		my $wanted = $config{$prefix.'_whenEquip_Left_Hand_Empty'} ? 0 : 1;
		my $is_empty = getEquippedItemSlot('leftHand') ? 0 : 1;
		return 0 if $wanted != $is_empty;
	}

	if (exists $config{$prefix.'_whenEquip_Right_Hand_Type'} && defined $config{$prefix.'_whenEquip_Right_Hand_Type'}) {
		my $item = getEquippedItemSlot('rightHand');
		my @array = split / *, */, $config{$prefix.'_whenEquip_Right_Hand_Type'};
		if (!defined $item) {
			my $matches_empty_fist = scalar grep { $_ eq 'Fist' } @array;
			return 0 unless $matches_empty_fist;
		} else {
			return 0 unless (exists $itemHandType_lut{$item->{nameID}} && defined $itemHandType_lut{$item->{nameID}});
			my $entry = $itemHandType_lut{$item->{nameID}};
			return 0 unless ($entry && exists $entry->{type} && defined $entry->{type});
			my $found = 0;
			foreach (@array) {
				if ($entry->{type} eq $_) {
					$found = 1;
					last;
				}
			}
			return 0 unless $found;
		}
	}

	if (exists $config{$prefix.'_whenEquip_Left_Hand_Type'} && defined $config{$prefix.'_whenEquip_Left_Hand_Type'}) {
		my $item = getEquippedItemSlot('leftHand');
		my @array = split / *, */, $config{$prefix.'_whenEquip_Left_Hand_Type'};
		if (!defined $item) {
			my $matches_empty_fist = scalar grep { $_ eq 'Fist' } @array;
			return 0 unless $matches_empty_fist;
		} else {
			return 0 unless (exists $itemHandType_lut{$item->{nameID}} && defined $itemHandType_lut{$item->{nameID}});
			my $entry = $itemHandType_lut{$item->{nameID}};
			return 0 unless ($entry && exists $entry->{type} && defined $entry->{type});
			my $found = 0;
			foreach (@array) {
				if ($entry->{type} eq $_) {
					$found = 1;
					last;
				}
			}
			return 0 unless $found;
		}
	}

	if ($config{$prefix."_zeny"}) {
		return 0 if (!inRange($char->{zeny}, $config{$prefix."_zeny"}));
	}

	if ($config{$prefix."_whenWater"}) {
		my $pos = calcPosition($char);
		return 0 unless ($field && $field->isWater($pos->{x}, $pos->{y}));
	}

	if ($config{$prefix.'_devotees'}) {
		return 0 unless inRange(scalar keys %{$devotionList->{$accountID}{targetIDs}}, $config{$prefix.'_devotees'});
	}

	if ($config{$prefix."_whenPartyMembersNear"}) {
		my $dist;
		my $amountInRange = 1; # account for self

		if ($config{$prefix."_whenPartyMembersNearDist"}) {
			$dist = $config{$prefix."_whenPartyMembersNearDist"};
		} else {
			$dist = "< ";
			$dist .= ($config{clientSight} || 15);
		}

		foreach my $player (@{$playersList}) {
			next unless ($char->{party}{joined} && $char->{party}{users}{$player->{ID}});
			next unless inRange(blockDistance(calcPosition($char), calcPosition($player)), $dist);

			++$amountInRange;
		}

		return 0 unless inRange($amountInRange, $config{$prefix."_whenPartyMembersNear"});
	}

	if ($config{$prefix . "_inParty"}) {
		return 0 unless $char->{party}{joined};
	}

	if ($config{$prefix . "_notInParty"}) {
		return 0 if $char->{party}{joined};
	}

	return 0 if ($config{$prefix . "_maxBase"} =~ /^\d{1,}$/ && $char->{lv} > $config{$prefix . "_maxBase"});
	return 0 if ($config{$prefix . "_minBase"} =~ /^\d{1,}$/ && $char->{lv} < $config{$prefix . "_minBase"});

	my %hookArgs;
	$hookArgs{prefix} = $prefix;
	$hookArgs{return} = 1;
	Plugins::callHook('checkSelfCondition', \%hookArgs);
	return 0 if (!$hookArgs{return});

	return 1;
}

sub checkPlayerCondition {
	my ($prefix, $id) = @_;
	return 0 if (!$id);

	my $player = Actor::get($id);
	return 0 unless (
		   UNIVERSAL::isa($player, 'Actor::You')
		|| UNIVERSAL::isa($player, 'Actor::Player')
		|| UNIVERSAL::isa($player, 'Actor::Slave')
	);
	# my $player = $playersList->getByID($id) || $slavesList->getByID($id);

	if ($config{$prefix . "_timeout"}) { return 0 unless timeOut($ai_v{$prefix . "_time"}{$id}, $config{$prefix . "_timeout"}) }
	if ($config{$prefix . "_whenStatusActive"}) {
		return 0 unless $player->statusActive($config{$prefix . "_whenStatusActive"});
	}
	if ($config{$prefix . "_whenStatusInactive"}) {
		return 0 if $player->statusActive($config{$prefix . "_whenStatusInactive"});
	}
	if ($config{$prefix . "_notWhileSitting"} > 0) { return 0 if ($player->{sitting}); }
	if ($config{$prefix . "_notWhileBeingCasted"}) { return 0 if actorIsBeingCastedOn($player, $config{$prefix . "_notWhileBeingCasted"}); }
	if ($config{$prefix . "_whileBeingCasted"}) { return 0 unless actorIsBeingCastedOn($player, $config{$prefix . "_whileBeingCasted"}); }

	# TODO: Optimize this
	if ($config{$prefix . "_hp"}) {
		# Target is Actor::You
		if ($char->{ID} eq $id) {
			if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
				return 0 if (!inRange($char->hp_percent, $1));
			} else {
				return 0 if (!inRange($char->{hp}, $config{$prefix."_hp"}));
			}
		# Target is Actor::Player in our Party
		} elsif ($char->{party}{joined} && $char->{party}{users}{$id}) {
			# Fix Heal when Target HP is not set yet.
			# return 0 if (!defined($player->{hp}) || $player->{hp} == 0);
			return 0 if ($char->{party}{users}{$id}{hp} == 0);
			if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
				# return 0 if (!inRange(percent_hp($player), $1));
				return 0 if (!inRange(percent_hp($char->{party}{users}{$id}), $1));
			} else {
				# return 0 if (!inRange($player->{hp}, $config{$prefix . "_hp"}));
				return 0 if (!inRange($char->{party}{users}{$id}{hp}, $config{$prefix . "_hp"}));
			}
		# Target is Actor::Slave 'Homunculus' type
		} elsif ($char->{homunculus} && $char->{homunculus}{ID} eq $id) {
			if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
				return 0 if (!inRange(percent_hp($char->{homunculus}), $1));
			} else {
				return 0 if (!inRange($char->{homunculus}{hp}, $config{$prefix . "_hp"}));
			}
		# Target is Actor::Slave 'Mercenary' type
		} elsif ($char->{mercenary} && $char->{mercenary}{ID} eq $id) {
			if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
				return 0 if (!inRange(percent_hp($char->{mercenary}), $1));
			} else {
				return 0 if (!inRange($char->{mercenary}{hp}, $config{$prefix . "_hp"}));
			}
		} else {
			return 0 unless defined $player->{hp};
			if ($config{$prefix."_hp"} =~ /^(.*)\%$/) {
				return 0 if (!inRange(percent_hp($player), $1));
			} else {
				return 0 if (!inRange($player->{hp}, $config{$prefix . "_hp"}));
			}
		}
	}

	if ($config{$prefix."_deltaHp"}){
		return 0 unless inRange($player->{deltaHp}, $config{$prefix."_deltaHp"});
	}

	# check player job class
	if ($config{$prefix . "_isJob"}) { return 0 unless (existsInList($config{$prefix . "_isJob"}, $jobs_lut{$player->{jobID}})); }
	if ($config{$prefix . "_isNotJob"}) { return 0 if (existsInList($config{$prefix . "_isNotJob"}, $jobs_lut{$player->{jobID}})); }

	if ($config{$prefix . "_aggressives"}) {
		return 0 unless (inRange(scalar ai_getPlayerAggressives($id), $config{$prefix . "_aggressives"}));
	}

	if ($config{$prefix . "_defendMonsters"}) {
		my $exists;
		foreach (ai_getMonstersAttacking($id)) {
			if (existsInList($config{$prefix . "_defendMonsters"}, $monsters{$_}{name}) ||
				existsInList($config{$prefix . "_defendMonsters"}, $monsters{$_}{nameID})) {
				$exists = 1;
				last;
			}
		}
		return 0 unless $exists;
	}

	if ($config{$prefix . "_monsters"}) {
		my $exists;
		foreach (ai_getPlayerAggressives($id)) {
			if (existsInList($config{$prefix . "_monsters"}, $monsters{$_}{name}) ||
				existsInList($config{$prefix . "_monsters"}, $monsters{$_}{nameID})) {
				$exists = 1;
				last;
			}
		}
		return 0 unless $exists;
	}

	if ($config{$prefix."_whenGround"}) {
		return 0 unless whenGroundStatus(calcPosition($player), $config{$prefix."_whenGround"});
	}
	if ($config{$prefix."_whenNotGround"}) {
		return 0 if whenGroundStatus(calcPosition($player), $config{$prefix."_whenNotGround"});
	}
	if ($config{$prefix."_dead"}) {
		return 0 if !$player->{dead};
	} else {
		return 0 if $player->{dead};
	}

	# Note: This will always fail for Actor::Slave
	if ($config{$prefix."_whenWeaponEquipped"}) {
		return 0 unless $player->{weapon};
	}

	# Note: This will always fail for Actor::Slave
	if ($config{$prefix."_whenShieldEquipped"}) {
		return 0 unless $player->{shield};
	}

	# Note: This will always fail for Actor::Slave
	if ($config{$prefix."_isGuild"}) {
		return 0 unless ($player->{guild} && existsInList($config{$prefix . "_isGuild"}, $player->{guild}{name}));
	}

	# Note: This will always be true for Actor::Slave
	#       This will always be true for character that is not in any guild
	if ($config{$prefix."_isNotGuild"}) {
		return 0 if ($player->{guild} && existsInList($config{$prefix . "_isNotGuild"}, $player->{guild}{name}));
	}

	if ($config{$prefix."_dist"}) {
		return 0 unless inRange(blockDistance(calcPosition($char), calcPosition($player)), $config{$prefix."_dist"});
	}

	if ($config{$prefix."_isNotMyDevotee"}) {
		return 0 if (defined $devotionList->{$accountID}->{targetIDs}->{$id});
	}

	if ($config{$prefix."_spirit"}) {
		return 0 unless inRange(defined $player->{spirits} ? $player->{spirits} : 0, $config{$prefix . "_spirit"});
	}

	my %args = (
		player => $player,
		prefix => $prefix,
		return => 1
	);

	Plugins::callHook('checkPlayerCondition', \%args);

	return $args{return};
}

sub checkMonsterCondition {
	my ($prefix, $monster) = @_;

	my $realMyPos = calcPosFromPathfinding($field, $char);
	
	if ($config{$prefix . "_hp"}) {
		if($config{$prefix . "_hp"} =~ /(\d+)%$/) {
			if($monster->{hp} && $monster->{hp_max}) {
				return 0 unless (inRange(($monster->{hp} * 100 / $monster->{hp_max}), $config{$prefix . "_hp"}));
			} elsif($monster->{hp_percent}) {
				return 0 unless (inRange($monster->{hp_percent}, $config{$prefix . "_hp"}));
			} else {
				return 0;
			}
		} elsif($config{$prefix . "_hp"} =~ /(\d+)$/) {
			if($monster->{hp} && $monster->{hp_max}) {
				return 0 unless (inRange($monster->{hp}, $config{$prefix . "_hp"}));
			} else {
				return 0;
			}
		} else {
			return 0;
		}
	}

	if ($config{$prefix . "_timeout"}) { return 0 unless timeOut($ai_v{$prefix . "_time"}{$monster->{ID}}, $config{$prefix . "_timeout"}) }

	if (my $misses = $config{$prefix . "_misses"}) {
		return 0 unless inRange($monster->{atkMiss}, $misses);
	}

	if (my $misses = $config{$prefix . "_totalMisses"}) {
		return 0 unless inRange($monster->{missedFromYou}, $misses);
	}

	if ($config{$prefix . "_whenStatusActive"}) {
		return 0 unless $monster->statusActive($config{$prefix . "_whenStatusActive"});
	}
	if ($config{$prefix . "_whenStatusInactive"}) {
		return 0 if $monster->statusActive($config{$prefix . "_whenStatusInactive"});
	}
	if ($config{$prefix . "_notWhileBeingCasted"}) {
		return 0 if actorIsBeingCastedOn($monster, $config{$prefix . "_notWhileBeingCasted"});
	}
	if ($config{$prefix . "_whileBeingCasted"}) {
		return 0 unless actorIsBeingCastedOn($monster, $config{$prefix . "_whileBeingCasted"});
	}

	my $realMonsterPos = calcPosFromPathfinding($field, $monster);

	if ($config{$prefix."_whenGround"}) {
		return 0 unless whenGroundStatus($realMonsterPos, $config{$prefix."_whenGround"});
	}
	if ($config{$prefix."_whenNotGround"}) {
		return 0 if whenGroundStatus($realMonsterPos, $config{$prefix."_whenNotGround"});
	}

	if ($config{$prefix."_dist"}) {
		return 0 unless inRange(blockDistance($realMyPos, $realMonsterPos), $config{$prefix."_dist"});
	}

	if ($config{$prefix."_deltaHp"}){
		return 0 unless inRange($monster->{deltaHp}, $config{$prefix."_deltaHp"});
	}

	# This is only supposed to make sense for players,
	# but it has to be here for attackSkillSlot PVP to work
	if ($config{$prefix."_whenWeaponEquipped"}) {
		return 0 unless $monster->{weapon};
	}
	if ($config{$prefix."_whenShieldEquipped"}) {
		return 0 unless $monster->{shield};
	}

	if (exists $config{$prefix."_is_aggressive"} && defined $config{$prefix."_is_aggressive"}) {
		my $expected = $config{$prefix."_is_aggressive"} ? 1 : 0;
		my $is_aggressive = is_aggressive($monster, undef, 0, 0) ? 1 : 0;
		return 0 unless $expected == $is_aggressive;
	}

	if (exists $config{$prefix."_is_aggressive_party"} && defined $config{$prefix."_is_aggressive_party"}) {
		my $expected = $config{$prefix."_is_aggressive_party"} ? 1 : 0;
		my $is_aggressive = is_aggressive($monster, undef, 0, 1) ? 1 : 0;
		return 0 unless $expected == $is_aggressive;
	}

	my %args = (
		monster => $monster,
		prefix => $prefix,
		return => 1
	);

	Plugins::callHook('checkMonsterCondition', \%args);
	return $args{return};
}

##
# makeShop()
#
# Returns an array of items to sell. The array can be no larger than the
# maximum number of items that the character can vend. Each item is a hash
# reference containing the keys "index", "amount" and "price".
#
# If there is a problem with opening a shop, an error message will be printed
# and nothing will be returned.
sub makeShop {
	if ($shopstarted) {
		error T("A shop has already been opened.\n");
		return;
	}

	return unless $char;

	if (!$char->{skills}{MC_VENDING}{lv}) {
		error T("You don't have the Vending skill.\n");
		return;
	}

	if (!$char->cartActive) {
		error T("You need this with a cart in order to create a shop!\n");
		return;
	}

	if (!$shop{title_line}) {
		error T("Your shop does not have a title.\n");
		return;
	}

	my @items = ();
	my $max_items = $char->{skills}{MC_VENDING}{lv} + 2;

	# Iterate through items to be sold
	shuffleArray(\@{$shop{items}}) if ($config{'shop_random'} eq "2");
	my %used_items;
	for my $sale (@{$shop{items}}) {
		my $cart_item;
		for my $item (@{$char->cart}) {
			next unless $item->{name} eq $sale->{name};
			next if $used_items{$item->{binID}};
			$cart_item = $used_items{$item->{binID}} = $item;
			last;
		}
		next unless ($cart_item);

		# Found item to vend
		my $amount = $cart_item->{amount};

		my %item;
		$item{name} = $cart_item->{name};
		$item{ID} = $cart_item->{ID};
			if ($sale->{priceMax}) {
				$item{price} = int(rand($sale->{priceMax} - $sale->{price})) + $sale->{price};
			} else {
				$item{price} = $sale->{price};
			}
		$item{amount} =
			$sale->{amount} && $sale->{amount} < $amount ?
			$sale->{amount} : $amount;
		push(@items, \%item);

		# We can't vend anymore items
		last if @items >= $max_items;
	}

	if (!@items) {
		error T("There are no items to sell.\n");
		return;
	}
	shuffleArray(\@items) if ($config{'shop_random'} eq "1");
	return @items;
}

sub openShop {
	my @items = makeShop();
	my @shopnames;
	return unless @items;
	@shopnames = split(/;;/, $shop{title_line});
	$shop{title} = $shopnames[int rand($#shopnames + 1)];
	$shop{title} = ($config{shopTitleOversize}) ? $shop{title} : substr($shop{title},0,36);
	message T("Trying to set up shop...\n"), "vending";
	$messageSender->sendOpenShop($shop{title}, \@items);
	$shopstarted = 1;
	Plugins::callHook('open_shop', {
		title => $shop{title},
		items => \@items
	});
}

sub closeShop {
	if (!$shopstarted) {
		error T("A shop has not been opened.\n");
		return;
	}

	$messageSender->sendCloseShop();

	$shopstarted = 0;
	$articles = 0;
	$timeout{'ai_shop'}{'time'} = time;
	Plugins::callHook('shop_closed');
	message T("Shop closed.\n");
}

sub makeBuyerShop {
	if ($buyershopstarted) {
		error T("A shop has already been opened.\n");
		return;
	}

	return unless $char;

	my $max_items = 2;
	my @items = ();

	if($char->inventory->getByNameID(6377)) {
		$max_items = 5;
	}

	# Iterate through items to be sold
	shuffleArray(\@{$buyer_shop{items}}) if ($config{'buyerShop_random'} eq "2");
	my %used_items;
	for my $sale (@{$buyer_shop{items}}) {
		my $inventory_item;
		for my $item (@{$char->inventory}) {
			next unless $item->{name} eq $sale->{name};
			next if $used_items{$item->{binID}};
			$inventory_item = $used_items{$item->{binID}} = $item;
			last;
		}
		next unless ($inventory_item);

		my %item;
		$item{name} = $inventory_item->{name};
		$item{nameID} = $inventory_item->{nameID};
			if ($sale->{priceMax}) {
				$item{price} = int(rand($sale->{priceMax} - $sale->{price})) + $sale->{price};
			} else {
				$item{price} = $sale->{price};
			}
		$item{amount} = $sale->{amount};
		push(@items, \%item);

		# We can't buy anymore items
		last if @items >= $max_items;
	}

	if (!@items) {
		error T("There are no items to sell.\n");
		return;
	}

	shuffleArray(\@items) if ($config{'buyerShop_random'} eq "1");

	if (!$char->{skills}{ALL_BUYING_STORE}{lv}) { # don't have skill but have the necessary item
		my $item = $char->inventory->getByNameID(12548);
		if(!$item) {
			error T("You don't have the Buying Store skill or Black Market Bulk Buyer Shop License.\n");
			return;
		} else {
			$item->use;
		}
	} elsif(!$char->inventory->getByNameID(6377)) { # have skill but don't have the necessary item
		error T("You don't have Bulk Buyer Shop License.\n");
		return;
	} else { # have skill and item
		my $skill = new Skill(auto => "ALL_BUYING_STORE");
		$messageSender->sendSkillUse($skill->getIDN(), $skill->getLevel(), $char->{ID});
	}

	if (!$buyer_shop{title_line}) {
		error T("Your buyer shop does not have a title.\n");
		return;
	}

	return @items;
}

sub openBuyerShop {
	my @items = makeBuyerShop();
	my @buyershopnames;
	my $limitZeny = 0;
	return unless @items;
	@buyershopnames = split(/;;/, $buyer_shop{title_line});
	$buyer_shop{title} = $buyershopnames[int rand($#buyershopnames + 1)];
	$buyer_shop{title} = ($config{buyerShopTitleOversize}) ? $buyer_shop{title} : substr($buyer_shop{title},0,36);

	foreach my $item (@items) {
		$limitZeny += ($item->{amount} * $item->{price});
	}

	if($limitZeny > $char->{zeny}) {
		$limitZeny = $char->{zeny};
	}

	Plugins::callHook ('buyer_open_shop', {
		title => $buyer_shop{title},
		limitZeny=> $limitZeny,
		items => \@items
	});
	$messageSender->sendBuyBulkOpenShop($limitZeny, 1, $buyer_shop{title}, \@items);

	message T("Trying to set up buyer shop...\n"), "vending";
	$buyershopstarted = 1;
}

sub closeBuyerShop {
	if (!$buyershopstarted) {
		error T("A Buyer Shop has not been opened.\n");
		return;
	}

	$messageSender->sendCloseBuyShop();

	$buyershopstarted = 0;
	$timeout{'ai_shop'}{'time'} = time;
	Plugins::callHook('buyer_shop_closed');
	message T("Buyer Shop closed.\n");
}

##
# inLockMap()
#
# Returns 1 (true) if character is located in its lockmap.
# Returns 0 (false) if character is not located in lockmap.
sub inLockMap {
	if ($field && $field->baseName eq $config{'lockMap'}) {
		return 1;
	} else {
		return 0;
	}
}

##
# int|undef _normalizeAttackAutoMode(value)
# value: raw config value to normalize.
#
# Normalizes an attackAuto-style value into the supported range.
# This helper is intended for internal use by the attack-mode selectors.
#
# Returns:
#  undef if the value is undefined or blank.
#  -1 if the value is below -1.
#  0, 1 or 2 if the value is inside the supported range.
#  2 if the value is above 2.
sub _normalizeAttackAutoMode {
	my ($value) = @_;

	return undef if !defined $value || $value eq '';
	$value = int($value);
	$value = -1 if $value < -1;
	$value = 2 if $value > 2;

	return $value;
}

##
# int|undef _normalizeAttackOnRoute(value)
# value: raw route attack mode to normalize.
#
# Normalizes an attackOnRoute-style value into the supported range.
# Unlike attackAuto, route attack values are clamped to 0..2.
#
# Returns:
#  undef if the value is undefined or blank.
#  0, 1 or 2 if the value is inside the supported range.
#  0 if the value is below 0.
#  2 if the value is above 2.
sub _normalizeAttackOnRoute {
	my ($value) = @_;

	return undef if !defined $value || $value eq '';
	$value = int($value);
	$value = 0 if $value < 0;
	$value = 2 if $value > 2;

	return $value;
}

##
# int|undef getAttackAutoModeForContext(context, [prefix])
# context: logical attack context name. Supported values are
#          'routeToLock' and 'outOfLock'.
# prefix: optional config prefix, such as 'mercenary_' or 'homunculus_'.
#
# Resolves the configured attackAuto mode for a specific context.
# The function prefers the new context-specific keys first, then falls back
# to legacy behavior based on attackAuto_inLockOnly, and finally to the
# base attackAuto setting.
#
# Returns:
#  undef if the resolved config value is blank or undefined.
#  -1, 0, 1 or 2 for the resolved attack mode.
#  The base attackAuto mode immediately if no lockMap is configured.
#  For 'routeToLock':
#    attackAuto_routeToLock when present;
#    otherwise 1 if attackAuto_inLockOnly == 1;
#    otherwise 0 if attackAuto_inLockOnly > 1;
#    otherwise the base attackAuto mode.
#  For 'outOfLock':
#    attackAuto_outOfLock when present;
#    otherwise 0 if attackAuto_inLockOnly > 1;
#    otherwise the base attackAuto mode.
sub getAttackAutoModeForContext {
	my ($context, $prefix) = @_;

	$prefix ||= '';
	my $defaultMode = _normalizeAttackAutoMode($config{$prefix . 'attackAuto'});
	return $defaultMode if !$config{'lockMap'};

	if ($context eq 'routeToLock') {
		my $mode = _normalizeAttackAutoMode($config{$prefix . 'attackAuto_routeToLock'});
		return $mode if defined $mode;

		return 1 if defined $config{$prefix . 'attackAuto_inLockOnly'} && $config{$prefix . 'attackAuto_inLockOnly'} == 1;
		return 0 if defined $config{$prefix . 'attackAuto_inLockOnly'} && $config{$prefix . 'attackAuto_inLockOnly'} > 1;
	} elsif ($context eq 'outOfLock') {
		my $mode = _normalizeAttackAutoMode($config{$prefix . 'attackAuto_outOfLock'});
		return $mode if defined $mode;

		return 0 if defined $config{$prefix . 'attackAuto_inLockOnly'} && $config{$prefix . 'attackAuto_inLockOnly'} > 1;
	}

	return $defaultMode;
}

##
# int|undef getAttackAutoMode([prefix], [routeArgs])
# prefix: optional config prefix, such as 'mercenary_' or 'homunculus_'.
# routeArgs: optional current route task args hash.
#
# Resolves the effective attackAuto mode for the actor's current situation.
# If the actor is in lockMap, or no lockMap is configured, this returns the
# base attackAuto setting. Outside lockMap it determines whether the actor
# is currently routing to lockMap and delegates to getAttackAutoModeForContext().
#
# If routeArgs is omitted, the function inspects the current player route or
# mapRoute task to determine whether isToLockMap is active.
#
# Returns:
#  undef if the resolved config value is blank or undefined.
#  -1, 0, 1 or 2 for the effective attack mode.
#  The base attackAuto mode when there is no lockMap or when already in lockMap.
#  The 'routeToLock' context mode when outside lockMap and routing to it.
#  The 'outOfLock' context mode when outside lockMap and not routing to it.
sub getAttackAutoMode {
	my ($prefix, $routeArgs) = @_;

	$prefix ||= '';
	return _normalizeAttackAutoMode($config{$prefix . 'attackAuto'}) if !$config{'lockMap'} || inLockMap();

	if (!$routeArgs) {
		my $routeIndex = AI::findAction("route");
		$routeIndex = AI::findAction("mapRoute") if !defined $routeIndex;
		$routeArgs = AI::args($routeIndex) if defined $routeIndex;
	}

	my $context = ($routeArgs && $routeArgs->{isToLockMap}) ? 'routeToLock' : 'outOfLock';
	return getAttackAutoModeForContext($context, $prefix);
}

##
# int getEffectiveAttackOnRoute([routeArgs], [prefix])
# routeArgs: optional route or mapRoute args hash. The function reads the
#            attackOnRoute key from it when available.
# prefix: optional config prefix, such as 'mercenary_' or 'homunculus_'.
#
# Computes the effective auto-attack mode after combining:
#  1. the current context-sensitive attackAuto mode, and
#  2. the route task's attackOnRoute permission.
#
# attackAuto modes use the semantic scale:
#  -1 = never attack
#   0 = retaliate only when attacked by the monster itself
#   1 = assist self/master/party/slaves
#   2 = aggressive auto-attack
#
# attackOnRoute permissions use the routing scale:
#   0 = never stop routing to attack
#   1 = allow reactive/assist attacks while routing
#   2 = allow aggressive attacks while routing
#
# Returns:
#  -1 if the resolved attackAuto mode is undefined or below 0.
#  -1 if routeArgs explicitly disables route attacks with attackOnRoute <= 0.
#  0, 1 or 2 otherwise, using the lower of the attackAuto mode and the
#  route permission.
#  If routeArgs is omitted or lacks attackOnRoute, the route side defaults to 2.
sub getEffectiveAttackOnRoute {
	my ($routeArgs, $prefix) = @_;

	$prefix ||= '';
	my $attackOnRoute = defined $routeArgs
		? _normalizeAttackOnRoute($routeArgs->{attackOnRoute})
		: 2;
	$attackOnRoute = 2 if !defined $attackOnRoute;

	my $attackAuto = getAttackAutoMode($prefix, $routeArgs);
	return -1 if !defined $attackAuto || $attackAuto < 0;
	return -1 if $attackOnRoute <= 0;

	return $attackOnRoute > $attackAuto ? $attackAuto : $attackOnRoute;
}

sub parseReload {
	my ($args) = @_;
	eval {
		my $progressHandler = sub {
			my ($filename) = @_;
			message TF("Loading %s...\n", $filename);
		};
		if ($args eq 'all') {
			Settings::loadAll($progressHandler);
		} else {
			Settings::loadByRegexp(qr/$args/, $progressHandler);
		}
		Log::initLogFiles();
		message T("All files were loaded\n"), "reload";
	};
	if (my $e = caught('UTF8MalformedException')) {
		error TF(
			"The file %s must be valid UTF-8 encoded, which it is \n" .
			"currently not. To solve this prolem, please use Notepad\n" .
			"to save that file as valid UTF-8.",
			$e->textfile);
	} elsif ($@) {
		die $@;
	}
}

sub MODINIT {
	OpenKoreMod::initMisc() if (defined(&OpenKoreMod::initMisc));
}

# There are 2 types of clients that receive deletion timestamp 'deleteDate'
# 0: As when char can be deleted
# 1: As remaining time
#    -> kRO 2013 clients
#    -> idRO since 2016-04-06
sub setCharDeleteDate {
	my ($slot, $deleteDate) = @_;

	return if (!$deleteDate);

	if (!defined $chars[$slot]) {
		error TF("Invalid char in specified slot %d\n", $slot);
		return;
	}

	if ($masterServer->{charDeleteDateType} == 1) { # New clients receive deleteTime as 'time remaining'
		$deleteDate = int(time) + unpack('l', pack('L', $deleteDate));
	}

	$chars[$slot]{deleteDate} = getFormattedDate($deleteDate);
	$chars[$slot]{deleteDateTimestamp} = $deleteDate;
}

sub cancelNpcBuySell {
	undef %talk;
	delete $ai_v{'npc_talk'} if (exists $ai_v{'npc_talk'});

	if ($in_market) {
		$messageSender->sendMarketClose;
		$messageSender->sendMarketClose;
		undef $in_market;
	} elsif ($messageSender->{send_sell_buy_complete}) {
		$messageSender->sendSellBuyComplete;
	}
}

sub completeNpcSell {
	my $items = shift;

	if (@{$items}) {
		$messageSender->sendSellBulk($items);
	}

	undef %talk;
	delete $ai_v{'npc_talk'} if (exists $ai_v{'npc_talk'});

	if ($messageSender->{send_sell_buy_complete}) {
		$messageSender->sendSellBuyComplete;
		$messageSender->sendSellBuyComplete;
	}
}

sub completeNpcBuy {
	my $items = shift;

	if (@{$items}) {
		if ($in_market) {
			$messageSender->sendBuyBulkMarket($items);
		} else {
			$messageSender->sendBuyBulk($items);
		}
	}

	undef %talk;
	delete $ai_v{'npc_talk'} if (exists $ai_v{'npc_talk'});

	if ($in_market) {
		$messageSender->sendMarketClose;
		$messageSender->sendMarketClose;
		undef $in_market;
	} elsif ($messageSender->{send_sell_buy_complete}) {
		$messageSender->sendSellBuyComplete;
		$messageSender->sendSellBuyComplete;
	}
}

sub CharacterLogin {
	if (charSelectScreen(1) == 1) {
		$firstLoginMap = 1;
		$startingzeny = $chars[$config{'char'}]{'zeny'} unless defined $startingzeny;
		$sentWelcomeMessage = 1;
	}
}

sub searchStoreInfo {
	my ($page) = @_;

	my $msg =  center(T(" Search Store Result "), 79, '-') ."\n";
	$msg .= TF("Page: %d/%d\n", $page + 1, scalar(@{$universalCatalog{list}}));
	$msg .= swrite("@<< @<<<<<<<<<<<<<<<<<<< @<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<< @<<<<<< @>>>>>>>>>>",
			["#", T("Shop Name"), T("Item"), T("Amount"), T("Price")]);

	for (my $i = 0; $i < scalar(@{${$universalCatalog{list}}[$page]}); ++$i) {
		$msg .= swrite("@<< @<<<<<<<<<<<<<<<<<<< @<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<< @<<<<<< @>>>>>>>>>>",
				[$i, ${$universalCatalog{list}}[$page][$i]{shopName},
				itemName({
					nameID => ${$universalCatalog{list}}[$page][$i]{nameID},
					cards => ${$universalCatalog{list}}[$page][$i]{cards_nameID},
					upgrade => ${$universalCatalog{list}}[$page][$i]{refine}
				}), ${$universalCatalog{list}}[$page][$i]{amount}, formatNumber(${$universalCatalog{list}}[$page][$i]{price})]);
	}
	$msg .= ('-'x79) . "\n";
	message $msg, "list";
}

my @base62_dictionary = qw(0 1 2 3 4 5 6 7 8 9 a b c d e f g h i j k l m n o p q r s t u v w x y z A B C D E F G H I J K L M N O P Q R S T U V W X Y Z);
my %base62_map = map { $base62_dictionary[$_] => $_ } 0..$#base62_dictionary;

# Convert number to Base62 string
# [lututui]
sub toBase62 {
    my ($k) = @_;
    my @result;

    return "0" if ($k == 0);

    while ($k != 0) {
        use integer;
        unshift (@result, $base62_dictionary[$k % 62]);
        $k /= 62;
    }

    return join "", @result;
}

# Convert Base62 string to number
# [lututui]
sub fromBase62 {
    my ($k) = @_;

    my @arr = split "", $k;
    my $base10 = 0;

    for (my $i = 0; $i < scalar @arr; ++$i) {
        $base10 += $base62_map{$arr[$i]} * (62**(scalar(@arr) - $i - 1));
    }

    return $base10;
}

sub solveMSG {
	my $msg = shift;
	my $id;

	if ($msg =~ /<MSG>(\d+)<\/MSG>/) {
		$id = $1 + 1;
		if ($msgTable[$id]) { # show message from msgstringtable.txt
			debug "Replace the original message with: '$msgTable[$id]'\n";
			$msg = $msgTable[$id];
		}
	} elsif ($msg =~ /<MSG>(\d+),(\d+)<\/MSG>/) {
		$id = $1 + 1;
		if ($msgTable[$id]) {
			debug "Replace the original message with: '$msgTable[$id]'\n";
			$msg = sprintf ($msgTable[$id], $2);
		}
	}
	warning TF("Unknown msgid: %d. Need to update the file msgstringtable.txt (from data.grf)\n", --$id) if !$msgTable[$id];
	Plugins::callHook('solveMSG', { msg => \$msg });
	return $msg;
}

# Solve each <ITEML>.*</ITEML> to kore-style item name
sub solveItemLink {
	my ($itemlstr) = @_;

	# Item ID as minimum requirement
	if (!($itemlstr =~ /^([\d\w]+)(.*)/)) {
		return $itemlstr;
	}

	my ($itemstr, $infostr) = ($1, $2);
	$infostr =~ tr/)+,\-/(*+,/ if $packetParser && exists $packetParser->{oldItemLink} && !$packetParser->{oldItemLink} && $infostr !~ /[(*]/;
	my ($loc, $showslots, $id) = $itemstr =~ /([\d\w]{5})(\d)([\d\w]+)/;
	my ($refine) = $infostr =~ /%([\d\w]+)/;
	my ($itemtype) = $infostr =~ /&([\d\w]+)/;
	my $item_info = {
		nameID => fromBase62($id),
		upgrade => fromBase62($refine),
	};

	foreach my $card (map { $_ } $infostr =~ /\(([\d\w]+)/g) {
		$item_info->{cards} .= pack($masterServer->{itemListType} ? 'V' : 'v', fromBase62($card));
	}

	foreach my $opt (map { $_ } $infostr =~ /\*([\d\w\+,]+)/g) {
		# The Random Option's order from client is type-param-value, itemName needs type-value-param
		my ($type, $param, $value) = $opt =~ /([a-zA-Z0-9]+)\+([a-zA-Z0-9]+),([a-zA-Z0-9]+)/;
		$item_info->{options} .= pack 'vvC', ( fromBase62($type), fromBase62($value), fromBase62($param) );
	}

	return "<".itemName($item_info).">";
}

# Solve plain message string that contains client's special functions
sub solveMessage {
	my ($msg) = @_;

	# Example:
	# <ITEML>.*</ITEML> to readable item name
	# Sell<ITEML>0000y1kk&0g)00)00)00)00+05,00-01+0B,00-0m</ITEML>500k
	# S><ITEML>0000y1nC&05)00)00+0h,00-0C+0F,00-0h</ITEML><ITEML>000021jM&01)00)00+0h,00-0N+0B,00-0g</ITEML><ITEML>000021jM&01)00)00+0f,00-02+0B,00-0e</ITEML>
	if ($msg =~ /<ITEML>([a-zA-Z0-9%&'(),+\-*]*)<\/ITEML>/) {
		$msg =~ s/<ITEML>([a-zA-Z0-9%&'(),+\-*]*)<\/ITEML>/solveItemLink($1)/eg;
	}
	Plugins::callHook('solveMessage', { msg => \$msg });
	return $msg;
}

sub absunit {
	my ($x) = @_;
	if ($x == 0) {
		return 0;
	} elsif ($x > 0) {
		return 1;
	} else {
		return -1;
	}
}

sub autoNpcTalk {
	my ($ID, $nameID) = @_;

	return if (defined AI::findAction("NPC"));

	my $routeIndex = AI::findAction("route");
	return if (defined $routeIndex && AI::args($routeIndex)->getSubtask && UNIVERSAL::isa(AI::args($routeIndex)->getSubtask, 'Task::TalkNPC'));

	my $routeIndex = AI::findAction("route", 1);
	return if (defined $routeIndex && AI::args($routeIndex)->getSubtask && UNIVERSAL::isa(AI::args($routeIndex)->getSubtask, 'Task::TalkNPC'));

	debug "An unexpected npc conversation has started, auto-creating a TalkNPC Task\n";
	my $task = Task::TalkNPC->new(type => 'autotalk', nameID => $nameID, ID => $ID);
	AI::queue("NPC", $task);
	# TODO: The following npc_talk hook is only added on activation.
	# Make the task module or AI listen to the hook instead
	# and wrap up all the logic.
	$task->activate;
	Plugins::callHook('npc_autotalk', {
		task => $task
	});
}

sub isTeleportItemEquipRequirementSatisfied {
	my ($entry) = @_;
	return 1 unless ($entry->{requiredEquipSlot} && defined $entry->{requiredEquipItemID});

	my ($required_slot, $required_item) = _getTeleportItemEquipRequirementContext($entry);
	return 0 unless ($required_item && $required_item->{equipped});
	return $required_item->equippedInSlot($required_slot);
}

sub canTeleportItemEquipRequirementBeSatisfied {
	my ($entry) = @_;
	return 1 unless ($entry->{requiredEquipSlot} && defined $entry->{requiredEquipItemID});

	my ($required_slot, $required_item) = _getTeleportItemEquipRequirementContext($entry);
	return 0 unless $required_item;
	return 1 if $required_item->{equipped} && $required_item->equippedInSlot($required_slot);
	return $required_item->equippable();
}

sub tryEquipTeleportItemRequirement {
	my ($entry) = @_;
	return 1 if isTeleportItemEquipRequirementSatisfied($entry);
	return 0 unless canTeleportItemEquipRequirementBeSatisfied($entry);

	my ($required_slot, $required_item) = _getTeleportItemEquipRequirementContext($entry);
	return 0 unless $required_item;
	$required_item->equipInSlot($required_slot);
	return 0;
}

sub _getTeleportItemEquipRequirementContext {
	my ($entry) = @_;
	return unless ($entry->{requiredEquipSlot} && defined $entry->{requiredEquipItemID});

	my $required_slot = _normalizeEquipSlotName($entry->{requiredEquipSlot});
	return unless (exists $equipSlot_rlut{$required_slot} && defined $equipSlot_rlut{$required_slot});
	my $required_item = $char->inventory->getByNameID($entry->{requiredEquipItemID});
	return ($required_slot, $required_item);
}

sub _normalizeEquipSlotName {
	my ($slot) = @_;
	return $slot unless defined $slot;
	return $slot if (exists $equipSlot_rlut{$slot} && defined $equipSlot_rlut{$slot});

	for my $known_slot (keys %equipSlot_rlut) {
		next unless defined $known_slot;
		return $known_slot if $known_slot =~ /^\Q$slot\E$/i;
	}
	return $slot;
}

sub registerTeleportItemPendingUse {
	my ($itemID) = @_;
	return unless $char && defined $itemID;
	$char->{pending_teleport_item_use} = {
		itemID => int($itemID),
		time => time,
	};
}

sub clearTeleportItemPendingUse {
	my ($itemID) = @_;
	return unless $char && $char->{pending_teleport_item_use};
	if (!defined $itemID || $char->{pending_teleport_item_use}{itemID} == $itemID) {
		delete $char->{pending_teleport_item_use};
	}
}

sub _getTeleportItemTimeoutSec {
	my ($itemID) = @_;
	return 0 unless ($teleport_items{list} && @{$teleport_items{list}});

	my $timeout = 0;
	for my $entry (@{$teleport_items{list}}) {
		next unless defined $entry->{itemID} && $entry->{itemID} == $itemID;
		next unless $entry->{timeoutSec};
		$timeout = $entry->{timeoutSec} if $entry->{timeoutSec} > $timeout;
	}
	return $timeout;
}

sub getTeleportItemCooldownTimeoutSec {
	my ($itemID) = @_;
	return 0 unless ($char && defined $itemID);

	my $entry = $char->{last_teleport_item_use}{$itemID};
	if (ref($entry) eq 'HASH' && $entry->{timeout}) {
		return $entry->{timeout};
	}
	return _getTeleportItemTimeoutSec($itemID);
}

sub setTeleportItemCooldownEntry {
	my ($itemID, $usedAt, $timeout) = @_;
	return unless ($char && defined $itemID);
	return unless ($timeout && $timeout > 0);
	$usedAt = time unless defined $usedAt;

	$char->{last_teleport_item_use}{$itemID} = {
		time => $usedAt,
		timeout => $timeout,
	};
}

sub markTeleportItemUsed {
	my ($itemID, $usedAt) = @_;
	return unless ($char && defined $itemID);
	$usedAt = time unless defined $usedAt;

	my $timeout = _getTeleportItemTimeoutSec($itemID);
	setTeleportItemCooldownEntry($itemID, $usedAt, $timeout);
	clearTeleportItemPendingUse($itemID);
}

sub setTeleportItemCooldownFromRemainingSeconds {
	my ($remainingSec, $itemID) = @_;
	return unless ($char && defined $remainingSec && $remainingSec > 0);

	if (!defined $itemID && $char->{pending_teleport_item_use}) {
		$itemID = $char->{pending_teleport_item_use}{itemID};
	}
	return unless defined $itemID;

	my $timeout = _getTeleportItemTimeoutSec($itemID);
	if ($timeout > 0) {
		my $lastUse = time - $timeout + $remainingSec;
		$lastUse = time if $lastUse > time;
		setTeleportItemCooldownEntry($itemID, $lastUse, $timeout);
	}
	clearTeleportItemPendingUse($itemID);
}

sub getTeleportItemCooldownRemainingSec {
	my ($entry, $now) = @_;
	return 0 unless ($entry && $entry->{timeoutSec} && defined $entry->{itemID});
	return 0 unless ($char && $char->{last_teleport_item_use} && $char->{last_teleport_item_use}{$entry->{itemID}});
	return 0 unless ref($char->{last_teleport_item_use}{$entry->{itemID}}) eq 'HASH';

	$now = time unless defined $now;
	my $elapsed = $now - $char->{last_teleport_item_use}{$entry->{itemID}}{time};
	my $remaining = int($entry->{timeoutSec} - $elapsed);
	return 0 if $remaining <= 0;
	return $remaining;
}

sub isTeleportItemEntryWithinLevelRange {
	my ($entry, $level) = @_;
	return 0 unless $entry;

	$level = $char->{lv} if !defined $level && $char;
	return 0 unless defined $level;
	return 0 if ($entry->{minLevel} && $level < $entry->{minLevel});
	return 0 if ($entry->{maxLevel} && $level > $entry->{maxLevel});
	return 1;
}

sub getTeleportItemFromTable {
	my ($mode, %args) = @_;
	return unless $char && $char->inventory && $char->inventory->isReady();
	return unless ($teleport_items{list} && @{$teleport_items{list}});
	return if ($field && $mode eq 'random'  && isRandomTeleportBlockedOnMap($field->baseName));
	return if ($field && $mode eq 'respawn' && isReturnTeleportBlockedOnMap($field->baseName));

	my $target_map = defined $args{destMap} ? lc $args{destMap} : '';

	for my $entry (@{$teleport_items{list}}) {
		next unless ($entry);
		next if ($entry->{mode} ne 'any' && $entry->{mode} ne $mode);
		next unless isTeleportItemEntryWithinLevelRange($entry, $char->{lv});

		my $entry_map = lc($entry->{destMap} || '');
		if ($target_map ne '' && $entry_map ne '' && $entry_map ne '*' && $entry_map ne 'any' && $entry_map ne 'save') {
			next if $entry_map ne $target_map;
		}

		my $item = $char->inventory->getByNameID($entry->{itemID});
		next unless $item;
		next unless isTeleportItemEquipRequirementSatisfied($entry);

		next if getTeleportItemCooldownRemainingSec($entry) > 0;

		return ($item, $entry);
	}

	return;
}

sub getFlyWing {
	return undef if ($field && isRandomTeleportBlockedOnMap($field->baseName));
	# 12887 - Unlimited Fly Wing
	# 23280 - Mosquito Wings (only if lv < 99)
	# 23338 - [Event] Fly Wing
	# 12323 - Novice Fly Wing
	# 601   - Fly Wing
	for my $id (12887, 23280, 23338, 12323, 601) {
        next if $id == 23280 && $char->{lv} >= 99;
        my $item = $char->inventory->getByNameID($id);
        return $item if $item;
    }
    return undef;
}

sub getButterflyWing {
	return undef if ($field && isReturnTeleportBlockedOnMap($field->baseName));
	# 12324 - Novice Butterfly Wing
	# 602   - Butterfly Wing
	for my $id (12324, 602) {
        my $item = $char->inventory->getByNameID($id);
        return $item if $item;
    }
    return undef;
}

sub getEdenGroupMark {
	# 22508 - Eden Group Mark
	return $char->inventory->getByNameID(22508);
}

sub print_callers {
	message "[print_callers] Printing start\n";
    my @callers;
    my $level = 1;
    while (my @info = caller($level)) {
        my $sub_name = $info[3] ? $info[3] : "TOP in $info[0]";
        push @callers, {
            package  => $info[0],
            file     => $info[1],
            line     => $info[2],
            sub_name => $sub_name,
        };
        last if @callers >= 15;
        $level++;
    }
    
    message "Last " . scalar(@callers) . " callers:\n";
    for my $i (0 .. $#callers) {
        message TF("#%d: %s at %s line %d\n",
            $i + 1,
            $callers[$i]{sub_name},
            $callers[$i]{file},
            $callers[$i]{line});
    }
	message "[print_callers] Printing end\n";
}

sub get_lockMap_cell {
	my $lockField = shift;
	$lockField = $field if (!defined $lockField);

	my $cell;

	my $i = 500;
	my $width = $lockField->width;
	my $height = $lockField->height;

	my $max_x = $width -1;
	my $max_y = $height -1;

	my %dropDestinationCells;
	my %plugin_args = ( cells => \%dropDestinationCells, field => $lockField, caller => 'get_lockMap_cell' );
	Plugins::callHook('add_dropDestinationCells' => \%plugin_args);

	do {
		if ($config{'lockMap_x'} ne '') {
			$cell->{x} = $config{'lockMap_x'};
			$cell->{x} += (int(rand(2*$config{'lockMap_randX'})) - $config{'lockMap_randX'}) if ($config{'lockMap_randX'} > 0);
		} else {
			$cell->{x} = int(rand($width));
		}
		if ($config{'lockMap_y'} ne '') {
			$cell->{y} = $config{'lockMap_y'};
			$cell->{y} += (int(rand(2*$config{'lockMap_randY'})) - $config{'lockMap_randY'}) if ($config{'lockMap_randY'} > 0);
		} else {
			$cell->{y} = int(rand($height));
		}
	} while (--$i && (!$lockField->isWalkable($cell->{x}, $cell->{y}) || $cell->{x} <= 0 || $cell->{y} <= 0 || $cell->{x} >= $max_x || $cell->{y} >= $max_y || (exists $dropDestinationCells{$cell->{x}} && exists $dropDestinationCells{$cell->{x}}{$cell->{y}})));

	return undef if (!$i);
	return $cell;
}

return 1;

