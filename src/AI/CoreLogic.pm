#########################################################################
#  OpenKore - AI
#  Copyright (c) OpenKore Team
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#
#  $Revision: 4286 $
#  $Id: Commands.pm 4286 2006-04-17 14:02:27Z illusion_kore $
#
#########################################################################
#
# This module contains the core AI logic.

package AI::CoreLogic;
use strict;
use Time::HiRes qw(time);
use Carp::Assert;
use IO::Socket;
use Text::ParseWords;
use Scalar::Util qw(refaddr);
use utf8;

use Globals;
use Log qw(message warning error debug);
use Misc;
use Network::Send ();
use Settings;
use AI;
use AI::SlaveManager;
use ChatQueue;
use Utils;
use Commands;
use Network;
use FileParsers;
use Translation;
use Field;
use Task::TalkNPC;
use Task::UseSkill;
use Task::ErrorReport;
use Utils::Exceptions;
use Utils::Benchmark;

# This is the main function from which the rest of the AI
# will be invoked.
sub iterate {
	Benchmark::begin("ai_prepare") if DEBUG;
	Benchmark::begin("ai_prepare_wipe") if DEBUG;
	processWipeOldActors();
	Benchmark::end("ai_prepare_wipe") if DEBUG;
	Benchmark::begin("ai_prepare_avoid") if DEBUG;
	processActorAvoid();
	Benchmark::end("ai_prepare_avoid") if DEBUG;
	Benchmark::begin("ai_prepare_playerInfo") if DEBUG;
	processGetPlayerInfo();
	Benchmark::end("ai_prepare_playerInfo") if DEBUG;
	Benchmark::begin("ai_prepare_misc") if DEBUG;
	processMisc();
	Benchmark::end("ai_prepare_misc") if DEBUG;
	Benchmark::begin("ai_prepare_portals") if DEBUG;
	processReAddMissingPortals();
	processPortalRecording();
	Benchmark::end("ai_prepare_portals") if DEBUG;
	Benchmark::end("ai_prepare") if DEBUG;

	Benchmark::begin("ai_hook_start") if DEBUG;
	Plugins::callHook('AI_start', {state => AI::state()});
	Benchmark::end("ai_hook_start") if DEBUG;

	return if AI::state() == AI::OFF();
	if ($net->clientAlive() && !$sentWelcomeMessage && timeOut($timeout{welcomeText})) {
		$messageSender->injectAdminMessage($Settings::welcomeText) if ($config{'verbose'} && !$config{'XKore_silent'});
		$sentWelcomeMessage = 1;
	}


	##### MANUAL AI STARTS HERE #####

	Benchmark::begin("ai_hook_premanual") if DEBUG;
	Plugins::callHook('AI_pre/manual');
	Benchmark::end("ai_hook_premanual") if DEBUG;
	Benchmark::begin("AI (part 1)") if DEBUG;
	if (processClientSuspend()) {
		Benchmark::end("AI (part 1)") if DEBUG;
		return;
	}
	Benchmark::begin("AI (part 1.1)") if DEBUG;
	Benchmark::begin("AI (part 1.1 look)") if DEBUG;
	processLook();
	$char->processTask('NPC');
	Benchmark::end("AI (part 1.1 look)") if DEBUG;
	Benchmark::begin("AI (part 1.1 items)") if DEBUG;
	processEquip();
	processDrop();
	processEscapeUnknownMaps();
	Benchmark::end("AI (part 1.1 items)") if DEBUG;
	Benchmark::end("AI (part 1.1)") if DEBUG;
	Benchmark::begin("AI (part 1.2)") if DEBUG;
	Benchmark::begin("AI (part 1.2 tasks)") if DEBUG;
	$char->processTask("sitting");
	$char->processTask("standing");
	$char->processTask("teleport");
	Benchmark::end("AI (part 1.2 tasks)") if DEBUG;
	AI::Attack::process();
	Benchmark::end("AI (part 1.2)") if DEBUG;
	Benchmark::begin("AI (part 1.3)") if DEBUG;
	Benchmark::begin("AI (part 1.3 skill)") if DEBUG;
	processSkillUse();
	processAutoCommandUse();
	processSitAuto() if AI::state() == AI::AUTO() && $field;
	processAutoAttack() if AI::state() == AI::AUTO();
	Benchmark::end("AI (part 1.3 skill)") if DEBUG;
	Benchmark::begin("AI (part 1.3 move)") if DEBUG;
	$char->processTask("route", onError => sub {
		my ($task, $error) = @_;
		AI::Attack::note_approach_route_failure($task, $error);
		$ai_v{lockMap_routeFailed} = { time => time, map => $field->baseName, lockMap => $config{lockMap} }
			if $task->{isToLockMap} && $task->isa('Task::MapRoute') && $error->{code} == Task::MapRoute::CANNOT_CALCULATE_ROUTE();
		if (!($task->isa('Task::MapRoute') && $error->{code} == Task::MapRoute::TOO_MUCH_TIME())
		 && !($task->isa('Task::Route') && $error->{code} == Task::Route::TOO_MUCH_TIME())) {
			error("$error->{message}\n");
		}
	});
	processTake();
	$char->processTask('move');
	Benchmark::end("AI (part 1.3 move)") if DEBUG;
	Benchmark::end("AI (part 1.3)") if DEBUG;

	Benchmark::begin("AI (part 1.4)") if DEBUG;
	Benchmark::begin("ai_autoItemUse") if DEBUG;
	processAutoItemUse();
	Benchmark::end("ai_autoItemUse") if DEBUG;
	Benchmark::begin("ai_autoSkillUse") if DEBUG;
	processAutoSkillUse();
	Benchmark::end("ai_autoSkillUse") if DEBUG;
	Benchmark::begin("ai_feed") if DEBUG;
	processFeed();
	Benchmark::end("ai_feed") if DEBUG;
	Benchmark::end("AI (part 1.4)") if DEBUG;

	Benchmark::end("AI (part 1)") if DEBUG;



	Misc::checkValidity("AI part 1");
	return unless AI::state() == AI::AUTO();
	return unless $field;


	##### AUTOMATIC AI STARTS HERE #####

	Benchmark::begin("ai_hook_pre") if DEBUG;
	Plugins::callHook('AI_pre', {state => AI::state()});
	Benchmark::end("ai_hook_pre") if DEBUG;
	Benchmark::begin("AI (part 2)") if DEBUG;
	Benchmark::begin("AI (part 2.1)") if DEBUG;

	ChatQueue::processFirst;

	processDcOnPlayer();
	processDeal();
	processDealAuto();
	processPartyAuto();
	processPartyShareAuto();
	processGuildAutoDeny();

	Misc::checkValidity("AI part 1.1");
	Benchmark::end("AI (part 2.1)") if DEBUG;
	Benchmark::begin("AI (part 2.2)") if DEBUG;
	#processAutoBreakTime(); moved to a plugin
	processDead();
	processTransferItems();
	processCartAdd();
	processCartGet();
	processAutoMakeArrow();
	Benchmark::end("AI (part 2.2)") if DEBUG;
	Benchmark::end("AI (part 2)") if DEBUG;
	Misc::checkValidity("AI part 2");


	Benchmark::begin("AI (part 3)") if DEBUG;
	Benchmark::begin("AI (part 3.1)") if DEBUG;
	processStartAutoStorageBuySell();
	processAutoStorage();
	Misc::checkValidity("AI (autostorage)");
	processAutoSell();
	Misc::checkValidity("AI (autosell)");
	processAutoBuy();
	Misc::checkValidity("AI (autobuy)");
	processAutoCart();
	Misc::checkValidity("AI (autocart)");
	Benchmark::end("AI (part 3.1)") if DEBUG;

	Benchmark::begin("ai_hook_middle") if DEBUG;
	Plugins::callHook('AI_middle', {state => AI::state()});
	Benchmark::end("ai_hook_middle") if DEBUG;

	Benchmark::begin("AI (part 3.2)") if DEBUG;
	processLockMap();
	processRescueSlave();
	processRandomWalk_stopDuringSlaveAttack();
	processMoveNearSlave();
	processRandomWalk();
	processFollow();
	Benchmark::end("AI (part 3.2)") if DEBUG;

	Benchmark::begin("AI (part 3.3)") if DEBUG;
	processSitAutoIdle();
	processSitAuto();


	Benchmark::end("AI (part 3.3)") if DEBUG;
	Benchmark::end("AI (part 3)") if DEBUG;

	Benchmark::begin("AI (part 4)") if DEBUG;
	Benchmark::begin("AI (part 4.1)") if DEBUG;
	processPartySkillUse();
	processMonsterSkillUse();
	Benchmark::end("AI (part 4.1)") if DEBUG;

	Misc::checkValidity("AI part 3");
	Benchmark::begin("AI (part 4.2)") if DEBUG;
	processAutoEquip();
	processAutoAttack();
	Benchmark::end("AI (part 4.2)") if DEBUG;
	Benchmark::begin("AI (part 4.3)") if DEBUG;
	processItemsTake();
	processItemsAutoGather();
	processItemsGather();
	Benchmark::end("AI (part 4.3)") if DEBUG;
	Benchmark::begin("AI (part 4.4)") if DEBUG;
	processAutoTeleport();
	processAllowedMaps();
	processAutoResponse();
	processAvoid();
	processSendEmotion();
	processAutoShopOpen();
	processAutoBuyerShopOpen();
	processRepairAuto();
	processSendIgnoreAll();
	Benchmark::end("AI (part 4.4)") if DEBUG;
	Benchmark::end("AI (part 4)") if DEBUG;


	##########

	Benchmark::begin("AI (part 5)") if DEBUG;
	# DEBUG CODE
	if (timeOut($ai_v{time}, 2) && $config{'debug'} >= 2) {
		my $len = @ai_seq_args;
		debug "AI: @ai_seq | $len\n", "ai", 2;
		$ai_v{time} = time;
	}
	$ai_v{'AI_last_finished'} = time;

	if ($cmdQueue && timeOut($cmdQueueStartTime,$cmdQueueTime)) {
		my $execCommand = '';
		if (@cmdQueueList) {
			$execCommand = join (";;", @cmdQueueList);
		} else {
			$execCommand = $cmdQueueList[0];
		}
		@cmdQueueList = ();
		$cmdQueue = 0;
		$cmdQueueTime = 0;
		debug "Executing queued command: $execCommand\n", "ai";
		Commands::run($execCommand);
	}
	Benchmark::end("AI (part 5)") if DEBUG;


	Benchmark::begin("ai_hook_post") if DEBUG;
	Plugins::callHook('AI_post', {state => AI::state()});
	Benchmark::end("ai_hook_post") if DEBUG;
}


#############################################################


# Wipe old entries in the %actor_old hashes.
sub processWipeOldActors {
	if (timeOut($timeout{ai_wipe_check})) {
		my $timeout = $timeout{ai_wipe_old}{timeout};

		foreach (keys %players_old) {
			if (timeOut($players_old{$_}{'gone_time'}, $timeout)) {
				delete $players_old{$_};
				binRemove(\@playersID_old, $_);
			}
		}
		foreach (keys %monsters_old) {
			if (timeOut($monsters_old{$_}{'gone_time'}, $timeout)) {
				delete $monsters_old{$_};
				binRemove(\@monstersID_old, $_);
			}
		}
		foreach (keys %npcs_old) {
			delete $npcs_old{$_} if (time - $npcs_old{$_}{'gone_time'} >= $timeout{'ai_wipe_old'}{'timeout'});
		}
		foreach (keys %items_old) {
			delete $items_old{$_} if (time - $items_old{$_}{'gone_time'} >= $timeout{'ai_wipe_old'}{'timeout'});
		}
		foreach (keys %portals_old) {
			if (timeOut($portals_old{$_}{gone_time}, $timeout)) {
				delete $portals_old{$_};
				binRemove(\@portalsID_old, $_);
			}
		}

		# Remove players that are too far away; sometimes they don't get
		# removed from the list for some reason
		#foreach (keys %players) {
		#	if (distance($char->{pos_to}, $players{$_}{pos_to}) > 35) {
		#		$playersList->remove($players{$_});
		#		last;
		#	}
		#}

		$timeout{'ai_wipe_check'}{'time'} = time;
		debug "Wiped old\n", "ai", 2;
	}
}

sub processActorAvoid {
	my $realMyPos = calcPosFromPathfinding($field, $char);
	my $max_dist = $config{clientSight} + 1;
	my $max_to_delete = $max_dist*2;

	my $avoid_distant_actors_timeout = $timeout{'avoidDistantActors'}{'timeout'} || 1;
	if (timeOut($timeout{'avoidDistantActors'}{'time'}, $avoid_distant_actors_timeout)) {
		$timeout{'avoidDistantActors'}{'time'} = time;
		foreach my $list ($playersList, $monstersList, $npcsList, $petsList, $portalsList, $slavesList, $elementalsList) {
			for my $actor (@$list) {
				my $realActorPos = calcPosition($actor);
				my $realActorDist = blockDistance($realMyPos, $realActorPos);

				if ($realActorDist > $max_to_delete) {
					warning TF("Removing way out of sight actor %s at (%d, %d) (distance: %d > max %d)\n", $actor, $actor->{pos_to}{x}, $actor->{pos_to}{y}, $realActorDist, $max_to_delete);
					Plugins::callHook('actor_avoid_removal', {actor => $actor});
					$list->remove($actor);

				} elsif ($realActorDist > $max_dist) {
					if ($actor->{avoid} == 0) {
						warning TF("Avoiding out of sight actor %s at (%d, %d) (distance: %d > max %d)\n", $actor, $actor->{pos_to}{x}, $actor->{pos_to}{y}, $realActorDist, $max_dist);
					}
					$actor->{avoid} = 1;

				} else {
					if ($actor->{avoid} == 1) {
						warning TF("Stopped avoiding now in bounds actor %s at (%d, %d) (distance: %d <= max %d)\n", $actor, $actor->{pos_to}{x}, $actor->{pos_to}{y}, $realActorDist, $max_dist);
					}
					$actor->{avoid} = 0;
				}
			}
		}
	}
}

sub processGetPlayerInfo {
	if (timeOut($timeout{ai_getInfo})) {
		processNameRequestQueue(\@unknownPlayers, [$playersList, $slavesList]);
		processNameRequestQueue(\@unknownNPCs, [$npcsList]);

		foreach (keys %monsters) {
			last if (isSafeActorQuery($_) != 1); # Do not Query GM hidden Monster names
			if ($monsters{$_}{'name'} =~ /Unknown/) {
				$messageSender->sendGetPlayerInfo($_);
				last;
			}
			if ($monsters{$_}{'name_given'} =~ /Unknown/) {
				$messageSender->sendGetPlayerInfo($_);
				last;
			}
		}
		foreach (keys %pets) {
			if ($pets{$_}{'name_given'} =~ /Unknown/) {
				last if (isSafeActorQuery($_) != 1); # Do not Query GM hidden Pet names
				$messageSender->sendGetPlayerInfo($_);
				last;
			}
		}
		$timeout{ai_getInfo}{time} = time;
	}
}

sub processMisc {
	if (timeOut($timeout{ai_sync})) {
		$timeout{ai_sync}{time} = time;
		$messageSender->sendSync();
	}

	if (timeOut($char->{muted}, $char->{mute_period})) {
		delete $char->{muted};
		delete $char->{mute_period};

		if ($char->statusActive('EFST_MUTED')) {
			$char->setStatus('EFST_MUTED', 0);
		}
	}
}

##### CLIENT SUSPEND #####
# The clientSuspend AI sequence is used to freeze all other AI activity
# for a certain period of time.
sub processClientSuspend {
	my $result = 0;
	if (AI::action() eq 'clientSuspend' && timeOut(AI::args())) {
		debug "AI suspend by clientSuspend dequeued\n";
		AI::dequeue();
	} elsif (AI::action() eq "clientSuspend" && $net->clientAlive()) {
		# When XKore mode is turned on, clientSuspend will increase it's timeout
		# every time the user tries to do something manually.
		my $args = AI::args();

		if ($args->{'type'} eq "0089") {
			# Player's manually attacking
			if ($args->{'args'}[0] == 2) {
				if ($chars[$config{'char'}]{'sitting'}) {
					$args->{'time'} = time;
				}
			} elsif ($args->{'args'}[0] == 3) {
				$args->{'timeout'} = 6;
			} else {
				my $ID = $args->{args}[1];
				my $monster = $monstersList->getByID($ID);

				if (!$args->{'forceGiveup'}{'timeout'}) {
					$args->{'forceGiveup'}{'timeout'} = 6;
					$args->{'forceGiveup'}{'time'} = time;
				}
				if ($monster) {
					$args->{time} = time;
					$args->{dmgFromYou_last} = $monster->{dmgFromYou};
					$args->{missedFromYou_last} = $monster->{missedFromYou};
					if ($args->{dmgFromYou_last} != $monster->{dmgFromYou}) {
						$args->{forceGiveup}{time} = time;
					}
				} else {
					$args->{time} -= $args->{'timeout'};
				}
				if (timeOut($args->{forceGiveup})) {
					$args->{time} -= $args->{timeout};
				}
			}

		} elsif ($args->{'type'} eq "009F") {
			# Player's manually picking up an item
			if (!$args->{'forceGiveup'}{'timeout'}) {
				$args->{'forceGiveup'}{'timeout'} = 4;
				$args->{'forceGiveup'}{'time'} = time;
			}
			if ($items{$args->{'args'}[0]}) {
				$args->{'time'} = time;
			} else {
				$args->{'time'} -= $args->{'timeout'};
			}
			if (timeOut($args->{'forceGiveup'})) {
				$args->{'time'} -= $args->{'timeout'};
			}
		}

		# Client suspended, do not continue with AI
		$result = 1;
	} elsif (AI::action() eq "clientSuspend") { # Should be called only if AI Suspend itself. (this mode used in AI::CoreLogic::processItemsTake and AI::CoreLogic::processAllowedMaps)
		# Client suspended, do not continue with AI
		$result = 1;
	}
	return $result;
}

sub processLook {
	if ($ai_v{sitAuto_scheduledLook} && time >= $ai_v{sitAuto_scheduledLook}{due}) {
		my $scheduledLook = delete $ai_v{sitAuto_scheduledLook};
		Misc::look($scheduledLook->{body}, $scheduledLook->{head});
	}
	
	if (AI::action() eq "look" && timeOut($timeout{'ai_look'})) {
		$timeout{'ai_look'}{'time'} = time;
		$messageSender->sendLook(AI::args()->{'look_body'}, AI::args()->{'look_head'});
		AI::dequeue();
	}
}

=pod
##### TALK WITH NPC ######
sub processNPCTalk {
	return if (AI::action() ne "NPC");
	my $args = AI::args();
	my $task = $args->{task};
	if (!$task) {
		$task = new Task::TalkNPC(x => $args->{pos}{x},
					y => $args->{pos}{y},
					sequence => $args->{sequence});
		$task->activate();
		$args->{task} = $task;
	} else {
		$task->iterate();
		if ($task->getStatus() == Task::DONE) {
			AI::dequeue();
			my $error = $task->getError();
			if ($error) {
				error("$error->{message}\n", "ai_npcTalk");
			} else {
				message TF("Done talking with %s.\n", $task->target()->name), "ai_npcTalk";
			}
		}
	}
}
=cut

##### DROPPING #####
# Drop one or more items from inventory.
sub processDrop {
	if (AI::action() eq "drop" && timeOut(AI::args())) {
		my $item = AI::args()->{'items'}[0];
		my $amount = AI::args()->{max};

		my $selectedItems = AI::args()->{selectedItems};
		my $current = $selectedItems && $selectedItems->[0] && $char->inventory->get($item);
		drop($item, $amount) if !$selectedItems || ($current && refaddr($current) == refaddr($selectedItems->[0]));
		shift @{$selectedItems} if $selectedItems;
		shift @{AI::args()->{items}};
		AI::args()->{time} = time;
		AI::dequeue() if (@{AI::args()->{'items'}} <= 0);
	}
}

##### PORTALREADD #####
# Automatically restores the last temporarily removed route source.
sub processReAddMissingPortals {
	return unless ($config{route_reAddMissingPortals});
	return unless (@portals_lut_missed);
	return unless (timeOut($portals_lut_missed[0]{time}, $timeout{ai_portal_re_add_missed}{timeout}));
	my $portal = shift(@portals_lut_missed);
	Misc::restoreSuspendedRouteSource($portal);
	debug "Re adding route source '".$portal->{name}."' to portals list.\n", "portalReAdd";
}

##### PORTALRECORD #####
# Automatically record new unknown portals
sub processPortalRecording {
	return unless ($config{portalRecord} || $config{portalUpdatePosition});
	return unless $ai_v{portalTrace_mapChanged} && timeOut($ai_v{portalTrace_mapChanged}, 0.5);
	delete $ai_v{portalTrace_mapChanged};
	my $portal_update_candidate = delete $ai_v{portalUpdatePosition_candidate};

	debug "[processPortalRecording] Checking for new portals...\n", "portalRecord";
	my $first = 1;
	my ($foundID, $smallDist, $dist);

	if (!$field || !$field->baseName) {
		debug "[processPortalRecording] Field name not known - abort\n", "portalRecord";
		return;
	}


	# Find the nearest portal or the only portal on the map
	# you came from (source portal)
	foreach (@portalsID_old) {
		next if (!$_);
		$dist = distance($char->{old_pos_to}, $portals_old{$_}{pos});
		if ($dist <= 7 && ($first || $dist < $smallDist)) {
			$smallDist = $dist;
			$foundID = $_;
			undef $first;
		}
	}

	my ($sourceMap, $sourceID, %sourcePos, $sourceIndex);
	if (defined $foundID) {
		$sourceMap = $portals_old{$foundID}{source}{map};
		$sourceID = $portals_old{$foundID}{nameID};
		%sourcePos = %{$portals_old{$foundID}{pos}};
		$sourceIndex = $foundID;
		debug "[processPortalRecording] Source portal: $sourceMap ($sourcePos{x}, $sourcePos{y})\n", "portalRecord";
	} else {
		debug "[processPortalRecording] No source portal found.\n", "portalRecord";
		return;
	}

	#if (defined portalExists($sourceMap, \%sourcePos)) {
	#	debug "[processPortalRecording] Source portal is already in portals.txt - abort\n", "portalRecord";
	#	return;
	#}


	# Find the nearest portal or only portal on the
	# current map (destination portal)
	$first = 1;
	undef $foundID;
	undef $smallDist;

	foreach (@portalsID) {
		next if (!$_);
		$dist = distance($chars[$config{'char'}]{pos_to}, $portals{$_}{pos});
		if ($first || $dist < $smallDist) {
			$smallDist = $dist;
			$foundID = $_;
			undef $first;
		}
	}

	# Sanity checks
	if (!defined $foundID) {
		debug "[processPortalRecording] No destination portal found.\n", "portalRecord";
		return;
	}

	my $destMap = $field->baseName;
	my %arrivalPos = %{$char->{pos_to}};
	if ($config{portalUpdatePosition}
		&& _tryUpdateKnownPortalPositions($portal_update_candidate, $sourceMap, \%sourcePos, $destMap, \%arrivalPos)) {
		return;
	}

	#if (defined portalExists($field->baseName, $portals{$foundID}{pos})) {
	#	debug "Destination portal is already in portals.txt\n", "portalRecord";
	#	last PORTALRECORD;
	#}
	if (defined portalExists2($sourceMap, \%sourcePos, $field->baseName, $portals{$foundID}{pos})) {
		debug "[processPortalRecording] This portal is already in portals.txt\n", "portalRecord";
		return;
	}

	if (defined portalExistsAirship($sourceMap, \%sourcePos)) {
		debug "[processPortalRecording] This portal is already in portals_airships.txt\n", "portalRecord";
		return;
	}


	# And finally, record the portal information
	my ($destID, %destPos);
	$destID = $portals{$foundID}{nameID};
	%destPos = %{$portals{$foundID}{pos}};
	debug "[processPortalRecording] Destination portal: $destMap ($destPos{x}, $destPos{y})\n", "portalRecord";

	$portals{$foundID}{name} = "$destMap -> $sourceMap";
	$portals_old{$sourceIndex}{name} = "$sourceMap -> $destMap";

	my ($ID, $destName);
	my $recorded = 0;

	# Record information about destination portal
	if ($config{portalRecord} > 1 &&
	    !defined portalExists($destMap, $portals{$foundID}{pos})) {
		if ($config{portalUpdatePosition}
			&& _tryUpdateNearbyPortalRecordSibling($destMap, \%destPos, $sourceMap, \%sourcePos)) {
			$recorded = 1;
		} else {
			$ID = "$destMap $destPos{x} $destPos{y}";
			$portals_lut{$ID}{source}{map} = $destMap;
			$portals_lut{$ID}{source}{x} = $destPos{x};
			$portals_lut{$ID}{source}{y} = $destPos{y};
			$destName = "$sourceMap $sourcePos{x} $sourcePos{y}";
			$portals_lut{$ID}{dest}{$destName}{map} = $sourceMap;
			$portals_lut{$ID}{dest}{$destName}{x} = $sourcePos{x};
			$portals_lut{$ID}{dest}{$destName}{y} = $sourcePos{y};

			my $updated = updatePortalLUT(Settings::getTableFilename("portals.txt"),
				$destMap, $destPos{x}, $destPos{y},
				$sourceMap, $sourcePos{x}, $sourcePos{y});

			if ($updated == 1) {
				message TF("[processPortalRecording] Recorded new portal (destination): %s (%s, %s) -> %s (%s, %s)\n", $destMap, $destPos{x}, $destPos{y}, $sourceMap, $sourcePos{x}, $sourcePos{y}), "portalRecord";
				Plugins::callHook('portal_exist2', {
					srcMap => $destMap,
					srcx => $destPos{x},
					srcy => $destPos{y},
					dstMap => $sourceMap,
					dstx => $sourcePos{x},
					dsty => $sourcePos{y}
				});
				$recorded = 1;
			} elsif ($updated == 2) {
				debug "[processPortalRecording] Destination portal already canonical in portals.txt\n", "portalRecord";
			}
		}
	}

	# Record information about the source portal
	if (!defined portalExists($sourceMap, \%sourcePos)) {
		if ($config{portalUpdatePosition}
			&& _tryUpdateNearbyPortalRecordSibling($sourceMap, \%sourcePos, $destMap, $char->{pos})) {
			$recorded = 1;
		} else {
			$ID = "$sourceMap $sourcePos{x} $sourcePos{y}";
			$portals_lut{$ID}{source}{map} = $sourceMap;
			$portals_lut{$ID}{source}{x} = $sourcePos{x};
			$portals_lut{$ID}{source}{y} = $sourcePos{y};
			$destName = "$destMap $destPos{x} $destPos{y}";
			$portals_lut{$ID}{dest}{$destName}{map} = $destMap;
			$portals_lut{$ID}{dest}{$destName}{x} = $destPos{x};
			$portals_lut{$ID}{dest}{$destName}{y} = $destPos{y};

			my $updated = updatePortalLUT(Settings::getTableFilename("portals.txt"),
				$sourceMap, $sourcePos{x}, $sourcePos{y},
				$destMap, $char->{pos}{x}, $char->{pos}{y});

			if ($updated == 1) {
				message TF("[processPortalRecording] Recorded new portal (source): %s (%s, %s) -> %s (%s, %s)\n", $sourceMap, $sourcePos{x}, $sourcePos{y}, $destMap, $char->{pos}{x}, $char->{pos}{y}), "portalRecord";
				Plugins::callHook('portal_exist2', {
					srcMap => $sourceMap,
					srcx => $sourcePos{x},
					srcy => $sourcePos{y},
					dstMap => $destMap,
					dstx => $char->{pos}{x},
					dsty => $char->{pos}{y}
				});
				$recorded = 1;
			} elsif ($updated == 2) {
				debug "[processPortalRecording] Source portal already canonical in portals.txt\n", "portalRecord";
			}
		}
	}

	if ($recorded && $config{portalRecord_recompileAfter}) {
		recompilePortals();
	}
}

sub _tryUpdateKnownPortalPositions {
	my ($candidate, $sourceMap, $sourcePos, $destMap, $destPos) = @_;
	return 0 unless $candidate;
	return 0 unless ($candidate->{oldSourceMap} eq $sourceMap && $candidate->{oldDestMap} eq $destMap);
	return 1 if ($candidate->{oldSourceX} == $sourcePos->{x}
		&& $candidate->{oldSourceY} == $sourcePos->{y}
		&& $candidate->{oldDestX} == $destPos->{x}
		&& $candidate->{oldDestY} == $destPos->{y});

	my $updated = FileParsers::replacePortalLUT(
		Settings::getTableFilename("portals.txt"),
		$candidate->{oldSourceMap}, $candidate->{oldSourceX}, $candidate->{oldSourceY},
		$candidate->{oldDestMap}, $candidate->{oldDestX}, $candidate->{oldDestY},
		"$sourceMap $sourcePos->{x} $sourcePos->{y} $destMap $destPos->{x} $destPos->{y}",
	);
	return 0 unless $updated;
	return 1 if $updated == 2;

	warning TF("[processPortalRecording] Updated portal coordinates in portals.txt: %s (%s,%s) -> %s (%s,%s) became %s (%s,%s) -> %s (%s,%s)\n",
		$candidate->{oldSourceMap}, $candidate->{oldSourceX}, $candidate->{oldSourceY},
		$candidate->{oldDestMap}, $candidate->{oldDestX}, $candidate->{oldDestY},
		$sourceMap, $sourcePos->{x}, $sourcePos->{y},
		$destMap, $destPos->{x}, $destPos->{y}), "portalRecord";

	recompilePortals();
	return 1;
}

sub _tryUpdateNearbyPortalRecordSibling {
	my ($sourceMap, $sourcePos, $destMap, $destPos) = @_;

	my ($siblingSource, $siblingDest) = _findNearbyPortalRecordSibling($sourceMap, $sourcePos, $destMap, $destPos);
	return 0 unless ($siblingSource && $siblingDest);

	my $updated = FileParsers::replacePortalLUT(
		Settings::getTableFilename("portals.txt"),
		$siblingSource->{map}, $siblingSource->{x}, $siblingSource->{y},
		$siblingDest->{map}, $siblingDest->{x}, $siblingDest->{y},
		"$sourceMap $sourcePos->{x} $sourcePos->{y} $destMap $destPos->{x} $destPos->{y}",
	);
	return 0 unless $updated;
	return 1 if $updated == 2;

	warning TF("[processPortalRecording] Updated nearby portal sibling in portals.txt: %s (%s,%s) -> %s (%s,%s) became %s (%s,%s) -> %s (%s,%s)\n",
		$siblingSource->{map}, $siblingSource->{x}, $siblingSource->{y},
		$siblingDest->{map}, $siblingDest->{x}, $siblingDest->{y},
		$sourceMap, $sourcePos->{x}, $sourcePos->{y},
		$destMap, $destPos->{x}, $destPos->{y}), "portalRecord";

	recompilePortals();
	return 1;
}

sub _findNearbyPortalRecordSibling {
	my ($sourceMap, $sourcePos, $destMap, $destPos) = @_;

	my $bestSource;
	my $bestDest;
	my $bestScore;
	my $maxSourceDrift = 2;
	my $maxDestDrift = 6;

	foreach my $portalID (keys %portals_lut) {
		my $entry = $portals_lut{$portalID};
		next if Misc::isRouteSourceRemoved($entry);
		next unless ($entry->{source}{map} eq $sourceMap && $entry->{dest});

		my $sourceDist = blockDistance($entry->{source}, $sourcePos);
		next if $sourceDist > $maxSourceDrift;

		foreach my $destID (keys %{$entry->{dest}}) {
			my $destEntry = $entry->{dest}{$destID};
			next unless ($destEntry->{map} eq $destMap);

			my $destDist = blockDistance($destEntry, $destPos);
			next if $destDist > $maxDestDrift;

			my $score = $sourceDist + $destDist;
			next if defined $bestScore && $score >= $bestScore;

			$bestSource = $entry->{source};
			$bestDest = $destEntry;
			$bestScore = $score;
		}
	}

	return ($bestSource, $bestDest);
}

sub recompilePortals {
	Settings::loadByRegexp(qr/portals/);
	Misc::compilePortals() if Misc::compilePortals_check();
}

##### ESCAPE UNKNOWN MAPS #####
sub processEscapeUnknownMaps {
	# escape from unknown maps. Happens when kore accidentally teleports onto an
	# portal. With this, kore should automaticly go into the portal on the other side
	# Todo: Make kore do a random walk searching for portal if there's no portal arround.

	if (AI::action() eq "escape" && AI::state() == AI::AUTO()) {
		my $skip = 0;
		if (timeOut($timeout{ai_route_escape}) && $timeout{ai_route_escape}{time}){
			AI::dequeue();
			if ($portalsID[0]) {
				message T("Escaping to into nearest portal.\n");
				main::ai_route(
					$field->baseName, $portals{$portalsID[0]}{'pos'}{'x'},
					$portals{$portalsID[0]}{'pos'}{'y'},
					attackOnRoute => 1,
					noSitAuto => 1,
					isEscape => 1
				);
				$skip = 1;

			} elsif ($spellsID[0]){   #get into the first portal you see
			     my $spell = $spells{$spellsID[0]};
				if (getSpellName($spell->{type}) eq "Warp Portal" ){
					message T("Found warp portal escaping into warp portal.\n");
					main::ai_route(
						$field->baseName,
						$spell->{pos}{x},
						$spell->{pos}{y},
						attackOnRoute => 1,
						noSitAuto => 1,
						isEscape => 1
					);
					$skip = 1;
				}else{
					error T("Escape failed no portal found.\n");;
				}

			} else {
				error T("Escape failed no portal found.\n");
			}
		}
		if ($config{route_escape_randomWalk} && !$skip) { #randomly search for portals...
			my ($randX, $randY);
			my $i = 500;
			# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
			my $pos = calcPosition($char);
			do {
				if ((rand(2)+1)%2) {
					$randX = $pos->{x} + int(rand(9) + 1);
				} else {
					$randX = $pos->{x} - int(rand(9) + 1);
				}
				if ((rand(2)+1)%2) {
					$randY = $pos->{y} + int(rand(9) + 1);
				} else {
					$randY = $pos->{y} - int(rand(9) + 1);
				}
			} while (--$i && !$field->isWalkable($randX, $randY));
			if (!$i) {
				error T("Invalid coordinates specified for randomWalk\n Retrying...");
			} else {
				message TF("Calculating random route to: %s: %s, %s\n", $field->descString(), $randX, $randY), "route";
				ai_route(
					$field->baseName, $randX, $randY,
					maxRouteTime => $config{route_randomWalk_maxRouteTime},
					attackOnRoute => 2,
					noMapRoute => ($config{route_randomWalk} == 2 ? 1 : 0),
					isRandomWalk => 1,
					isEscape => 1
				);
			}
		}
	}
}

##### DELAYED-TELEPORT #####
sub processDelayedTeleport {
	if (AI::action() eq 'teleport') {
		if ($char->{last_skill_used_is_continuous}) {
			$messageSender->sendStopSkillUse($char->{last_continuous_skill_used});
		}
		if ($timeout{ai_teleport_delay}{time} && timeOut($timeout{ai_teleport_delay})) {
			# We have already successfully used the Teleport skill,
			# and the ai_teleport_delay timeout has elapsed
			$messageSender->sendWarpTele(26, AI::args()->{lv} == 2 ? "$config{saveMap}.gat" : "Random");
			$ai_v{temp}{clear_aiQueue} = 1;
		} elsif (!$timeout{ai_teleport_delay}{time} && timeOut($timeout{ai_teleport_retry})) {
			# We are still trying to use the Teleport skill
			$messageSender->sendSkillUse(26, $char->{skills}{AL_TELEPORT}{lv}, $accountID);
			$timeout{ai_teleport_retry}{time} = time;
		}
	}
}

##### SKILL USE #####
sub processSkillUse {
	#FIXME: need to move closer before using skill on player,
	#there might be line of sight problem too
	#or the player disappers from the area

	if (AI::action() eq "skill_use" && AI::args()->{suspended}) {
		AI::args()->{giveup}{time} += time - AI::args()->{suspended};
		AI::args()->{minCastTime}{time} += time - AI::args()->{suspended};
		AI::args()->{maxCastTime}{time} += time - AI::args()->{suspended};
		delete AI::args()->{suspended};
	}

	SKILL_USE: {
		last SKILL_USE if (AI::action() ne "skill_use");
		my $args = AI::args();

		if ($args->{monsterID} && $skillsArea{$args->{skillHandle}} == 2) {
			delete $args->{monsterID};
		}

		if (exists $args->{ai_equipAuto_skilluse_giveup} && binFind(\@skillsID, $args->{skillHandle}) eq "" && timeOut($args->{ai_equipAuto_skilluse_giveup})) {
			warning T("Timeout equiping for skill\n");
			AI::dequeue();
			${$args->{ret}} = 'equip timeout' if ($args->{ret});
		} elsif (Actor::Item::scanConfigAndCheck("$args->{prefix}_equip")) {
			#check if item needs to be equipped
			Actor::Item::scanConfigAndEquip("$args->{prefix}_equip");
		} elsif (timeOut($args->{waitBeforeUse})) {
			if (defined $args->{monsterID} && !defined $monsters{$args->{monsterID}}) {
				# This skill is supposed to be used for attacking a monster, but that monster has died
				AI::dequeue();
				${$args->{ret}} = 'target gone' if ($args->{ret});

			} elsif ($char->{sitting} && !$char->{statuses}->{EFST_TENSIONRELAX}) {
				AI::suspend();
				stand();

			# Use skill if we haven't done so yet
			} elsif (!$args->{skill_used}) {
				if (!($char->{permitSkill} && $char->{permitSkill}->getHandle() eq $args->{skillHandle})
				  && grep { $char->{statuses}{$_} && $char->{statuses}{$_}{tick} } 'EFST_POSTDELAY', "$args->{skillHandle}_DELAY") {
					if (timeOut($args->{giveup})) {
						AI::dequeue();
						${$args->{ret}} = 'timeout' if ($args->{ret});
					}
					last SKILL_USE;
				}
				if ($char->{last_skill_used_is_continuous}) {
					message T("Stoping rolling\n");
					$messageSender->sendStopSkillUse($char->{last_continuous_skill_used});
				} elsif(($char->{last_skill_used} == 2027 || $char->{last_skill_used} == 147) && !$char->{selected_craft}) {
					message T("No use skill due to not select the craft / poison\n");
					last SKILL_USE;
				}
				my $handle = $args->{skillHandle};
				if (!defined $args->{skillID}) {
					my $skill = new Skill(handle => $handle);
					$args->{skillID} = $skill->getIDN();
				}
				my $skillID = $args->{skillID};

				$args->{skill_used} = 1;
				$args->{giveup}{time} = time;

				# Stop attacking, otherwise skill use might fail
				my $attackIndex = AI::findAction("attack");
				if (defined($attackIndex) && AI::args($attackIndex)->{attackMethod}{type} eq "weapon") {
					# 2005-01-24 pmak: Commenting this out since it may
					# be causing bot to attack slowly when a buff runs
					# out.
					#$char->stopAttack();
				}

				# Give an error if we don't actually possess this skill
				my $skill = new Skill(handle => $handle);
				my $owner = $skill->getOwner();
				my $lvl = $owner->getSkillLevel($skill);

				if ($lvl <= 0 && (!$char->{permitSkill} || $char->{permitSkill}->getHandle() ne $handle)) {
					debug "Attempted to use skill (".$skill->getName().") which you do not have.\n";
				}

				$args->{maxCastTime}{time} = time;
				if ($skillsArea{$handle} == 2) {
					$messageSender->sendSkillUse($skillID, $args->{lv}, $accountID);
				} elsif ($args->{x} ne "") {
					$messageSender->sendSkillUseLoc($skillID, $args->{lv}, $args->{x}, $args->{y});
				} elsif ($args->{isStartSkill}) {
					$messageSender->sendStartSkillUse($skillID, $args->{lv}, $args->{target});
				} else {
					$messageSender->sendSkillUse($skillID, $args->{lv}, $args->{target});
				}
				undef $char->{permitSkill};
				$args->{skill_use_last} = $char->{skills}{$handle}{time_used};

				delete $char->{cast_cancelled};

			} elsif (timeOut($args->{minCastTime})) {
				if ($args->{skill_use_last} != $char->{skills}{$args->{skillHandle}}{time_used}) {
					AI::dequeue();
					my $monster = defined $args->{usesMonsterID} && $monstersList->getByID($args->{usesMonsterID});
					$monster->{skillUses}{$args->{skillHandle}}++ if $monster;
					${$args->{ret}} = 'ok' if ($args->{ret});

				} elsif ($char->{cast_cancelled} > $char->{time_cast}) {
					AI::dequeue();
					${$args->{ret}} = 'cancelled' if ($args->{ret});

				} elsif (timeOut($char->{time_cast}, $char->{time_cast_wait} + 0.5)
				  && ( (timeOut($args->{giveup}) && (!$char->{time_cast} || !$args->{maxCastTime}{timeout}) )
				      || ( $args->{maxCastTime}{timeout} && timeOut($args->{maxCastTime})) )
				) {
					AI::dequeue();
					${$args->{ret}} = 'timeout' if ($args->{ret});
				}
			}
		}
	}
}

sub processTake {
	##### TAKE #####

	if (AI::action() eq "take" && AI::args()->{suspended}) {
		AI::args()->{ai_take_giveup}{time} += time - AI::args()->{suspended};
		delete AI::args()->{suspended};
	}

	if (AI::action() eq "take" && !(my $item = $items{AI::args()->{ID}})) {
		AI::dequeue();

	} elsif (AI::action() eq "take") {
		my $myPos = calcPosFromPathfinding($field, $char);
		my $dist = blockDistance($item->{pos}, $myPos);

		if (timeOut(AI::args()->{ai_take_giveup})) {
			message TF("Failed to take %s (%s) from (%s, %s) to (%s, %s) - dist %s\n", $item->{name}, $item->{binID}, $myPos->{x}, $myPos->{y}, $item->{pos}{x}, $item->{pos}{y}, $dist);
			$item->{take_failed}++;
			AI::dequeue();

		} else {
			debug "Planning to take $item->{name} ($item->{binID}) at ($item->{pos}{x}, $item->{pos}{y}), distance $dist from us at ($myPos->{x}, $myPos->{y})\n", "drop";

			if ($char->{sitting}) {
				stand();

			} elsif ($dist <= 2 && $config{'itemsTakeGreed'} && $char->{skills}{BS_GREED}{lv} >= 1 && !$char->{muted}) {
				my $skill = new Skill(handle => 'BS_GREED');
				ai_skillUse2($skill, $char->{skills}{BS_GREED}{lv}, 1, 0, $char, "BS_GREED");

			} elsif ($dist > 1 && timeOut(AI::args()->{time_route}, $timeout{ai_take_giveup}{timeout})) {
				my $pos = $item->{pos};
				AI::args()->{time_route} = time;
				ai_route(
					$field->baseName,
					$pos->{x},
					$pos->{y},
					noSitAuto => 1,
					distFromGoal => 1,
					attackOnRoute => 0,
					isItemTake => 1
				);
				# Walking to the drop is not a failed loot attempt; pause the
				# give-up timer until the route finishes and take() becomes active again.
				AI::suspend(1);
			} else {
				return unless (timeOut($timeout{ai_take}));
				return unless (actorFinishedMovement($char, $field, 0.1, 1));
				my %vec;
				my $direction;
				getVector(\%vec, $item->{pos}, $myPos);
				$direction = int(sprintf("%.0f", (360 - vectorToDegree(\%vec)) / 45)) % 8;
				$messageSender->sendLook($direction, 0) if ($direction != $char->{look}{body});
				$messageSender->sendTake($item->{ID});
				$timeout{ai_take}{time} = time;
			}
		}
	}
}

sub processEquip {
	if (AI::action() eq "equip") {
		# Just wait until everything is equipped or timedOut
		if (!$ai_v{temp}{waitForEquip} || timeOut($timeout{ai_equip_giveup})) {
			AI::dequeue();
			delete $ai_v{temp}{waitForEquip};
		}
	}
}

sub processDeal {
	if (AI::action() ne "deal" && %currentDeal) {
		my %plugin_args = ( return => 0 );
		Plugins::callHook('deal_queue' => \%plugin_args);
		return if ($plugin_args{return});
		
		AI::queue('deal');
	} elsif (AI::action() eq "deal") {
		if (%currentDeal) {
			if (!$currentDeal{you_finalize} && timeOut($timeout{ai_dealAuto}) &&
				(!$config{dealAuto_names} || existsInList($config{dealAuto_names}, $currentDeal{name})) &&
			    ($config{dealAuto} == 2 ||
				 $config{dealAuto} == 3 && $currentDeal{other_finalize})) {
				$messageSender->sendDealAddItem(pack('v', 0), $currentDeal{'you_zeny'});
				$messageSender->sendDealFinalize();
				$timeout{ai_dealAuto}{time} = time;
			} elsif ($currentDeal{other_finalize} && $currentDeal{you_finalize} &&timeOut($timeout{ai_dealAuto}) && $config{dealAuto} >= 2 &&
				(!$config{dealAuto_names} || existsInList($config{dealAuto_names}, $currentDeal{name}))) {
				$messageSender->sendDealTrade();
				$timeout{ai_dealAuto}{time} = time;
			}
		} else {
			AI::dequeue();
		}
	}
}

sub processDealAuto {
	# dealAuto 1=refuse 2,3=accept
	if ($config{'dealAuto'} && %incomingDeal) {
		my %plugin_args = ( return => 0 );
		Plugins::callHook('deal_incoming' => \%plugin_args);
		return if ($plugin_args{return});
		
		if ($config{'dealAuto'} == 1 && timeOut($timeout{ai_dealAutoCancel})) {
			$messageSender->sendDealReply(4);
			$timeout{'ai_dealAutoCancel'}{'time'} = time;
		} elsif ($config{'dealAuto'} >= 2 &&
			(!$config{dealAuto_names} || existsInList($config{dealAuto_names}, $incomingDeal{name})) &&
			timeOut($timeout{ai_dealAuto})) {
			$messageSender->sendDealReply(3);
			$timeout{'ai_dealAuto'}{'time'} = time;
		}
	}
}

sub processPartyAuto {
	# partyAuto 1=refuse 2=accept
	if ($config{'partyAuto'} && %incomingParty && timeOut($timeout{'ai_partyAuto'})) {
		# Do not React on other settings, then 1 or 2
		if ($config{partyAuto} == 1) {
			message T("Auto-denying party request\n");
			# JOIN_REFUSE
			Commands::run('party join 0');
		} elsif ($config{partyAuto} == 2) {
			message T("Auto-accepting party request\n");
			# JOIN_ACCEPT
			Commands::run('party join 1');		}
		$timeout{'ai_partyAuto'}{'time'} = time;
	}
}

sub processGuildAutoDeny {
	if ($config{'guildAutoDeny'} && %incomingGuild && timeOut($timeout{'ai_guildAutoDeny'})) {
		$messageSender->sendGuildJoin($incomingGuild{'ID'}, 0) if ($incomingGuild{'Type'} == 1);
		$messageSender->sendGuildAlly($incomingGuild{'ID'}, 0) if ($incomingGuild{'Type'} == 2);
		$timeout{'ai_guildAutoDeny'}{'time'} = time;
		undef %incomingGuild;
	}
}

=pod moved to a plugin
##### AUTOBREAKTIME #####
# Break time: automatically disconnect at certain times of the day
sub processAutoBreakTime {
	if (timeOut($AI::Timeouts::autoBreakTime, 30)) {
		my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime;
		my $hormin = sprintf("%02d:%02d", $hour, $min);
		my @wdays = ('sun','mon','tue','wed','thu','fri','sat');
		debug "autoBreakTime: hormin = $hormin, weekday = $wdays[$wday]\n", "autoBreakTime", 2;
		for (my $i = 0; exists $config{"autoBreakTime_$i"}; $i++) {
			next if (!$config{"autoBreakTime_$i"});

			if  ( ($wdays[$wday] eq lc($config{"autoBreakTime_$i"})) || (lc($config{"autoBreakTime_$i"}) eq "all") ) {
				if ($config{"autoBreakTime_${i}_startTime"} eq $hormin) {
					my ($hr1, $min1) = split /:/, $config{"autoBreakTime_${i}_startTime"};
					my ($hr2, $min2) = split /:/, $config{"autoBreakTime_${i}_stopTime"};
					my $time1 = $hr1 * 60 * 60 + $min1 * 60;
					my $time2 = $hr2 * 60 * 60 + $min2 * 60;
					my $diff = ($time2 - $time1) % (60 * 60 * 24);

					message TF("\nDisconnecting due to break time: %s to %s\n\n", $config{"autoBreakTime_$i"."_startTime"}, $config{"autoBreakTime_$i"."_stopTime"}), "system";
					chatLog("k", TF("*** Disconnected due to Break Time: %s to %s ***\n", $config{"autoBreakTime_$i"."_startTime"}, $config{"autoBreakTime_$i"."_stopTime"}));

					$timeout_ex{'master'}{'timeout'} = $diff;
					$timeout_ex{'master'}{'time'} = time;
					$KoreStartTime = time;
					$net->serverDisconnect();
					AI::clear();
					undef %ai_v;
					$net->setState(Network::NOT_CONNECTED);
					undef $conState_tries;
					last;
				}
			}
		}
		$AI::Timeouts::autoBreakTime = time;
	}
}
=cut

##### DEAD #####
sub processDead {
	if (AI::action() eq "dead" && !$char->{dead}) {
		message T("[processDead] Clearing Dead status and dead AI queue sequence.\n");
		AI::dequeue();
		$char->setStatus('Dead', 0);

		if ($char->{resurrected}) {
			# We've been resurrected
			$char->{resurrected} = 0;

		} else {
			# Force storage after death
			if ($config{storageAuto} && !$config{storageAuto_notAfterDeath} && ai_storageAutoCheck()) {
				message T("Auto-storaging due to death\n");
				AI::queue("storageAuto");
				Plugins::callHook('AI_storage_auto_queued');
			}

			if ($config{autoMoveOnDeath} && $config{autoMoveOnDeath_map}) {
				if ($config{autoMoveOnDeath_x} && $config{autoMoveOnDeath_y}) {
					message TF("Moving to %s - %d,%d\n", $config{autoMoveOnDeath_map}, $config{autoMoveOnDeath_x}, $config{autoMoveOnDeath_y});
				} else {
					message TF("Moving to %s\n", $config{autoMoveOnDeath_map});
				}
				AI::queue("sitAuto");
				ai_route($config{autoMoveOnDeath_map}, $config{autoMoveOnDeath_x}, $config{autoMoveOnDeath_y}, isDeath => 1);
			}
		}

	} elsif (AI::action() ne "dead" && !$char->{dead} && ($char->{resurrected} || $char->statusActive('Dead'))) {
		my $current_action = AI::action();
		$current_action = defined $current_action && $current_action ne '' ? $current_action : 'none';
		debug "[processDead] Cleared stale death state while current AI action was '$current_action'.\n";
		AI::clear('dead');
		$char->setStatus('Dead', 0);
		$char->{resurrected} = 0 if $char->{resurrected};

	} elsif (AI::action() ne "dead" && AI::action() ne "deal" && $char->{'dead'}) {
		message T("[processDead] You died, clearing AI queue, queueing dead and setting status Dead.\n");
		AI::clear();
		AI::queue("dead");
		$char->setStatus('Dead', 1);

		my $dt = getFormattedDate(int(time));
		push @deadTime, $dt;
		if ($config{logDead}) {
			deadLog($dt);
		}
	}

	if (AI::action() eq "dead" && $config{dcOnDeath} != -1 && time - $char->{dead_time} >= $timeout{ai_dead_respawn}{timeout}) {
		message T("[processDead] Sending respawn.\n");
		$messageSender->sendRestart(0);
		$char->{'dead_time'} = time;
	}

	if (AI::action() eq "dead" && $config{dcOnDeath} && $config{dcOnDeath} != -1) {
		error T("Auto disconnecting on death!\n");
		chatLog("k", T("*** You died, auto disconnect! ***\n"));
		$messageSender->sendQuit();
		quit();
	}
}

##### TRANSFER ITEMS #####
# Transfer one or more items from one location (inventory/cart/storage) to another.
# AI::args() should look like:
#   {
#     items => [ # list of items to transfer
#       { source => 'inventory', target => 'cart',    item => Actor::Item, amount => 10 },
#       { source => 'inventory', target => 'storage', item => Actor::Item },
#     ],
#     timeout => 0.5, # 0.5 seconds between transfers
#   }
sub processTransferItems {
	return if AI::action() ne 'transferItems';
	return if !timeOut( AI::args() );

	TRANSFER: {
		my $row = shift @{ AI::args()->{items} };
		last if !$row;
		redo if !$row->{source} || !$row->{target} || !$row->{item};

		# Skip if we're transferring from and to the same location.
		redo if $row->{source} eq $row->{target};

		# Skip if we don't know how to handle the source and/or target.
		redo if $row->{source} !~ /^(inventory|storage|cart)$/o;
		redo if $row->{target} !~ /^(inventory|storage|cart)$/o;

		# Figure out where the item came from and what packet we need to use to transfer it.
		my ( $source, $target, $method );
		if ( $row->{source} eq 'inventory' ) {
			( $source, $target, $method ) = ( $char->inventory => $char->storage, 'sendStorageAdd' ) if $row->{target} eq 'storage';
			( $source, $target, $method ) = ( $char->inventory => $char->cart,    'sendCartAdd' )    if $row->{target} eq 'cart';
		} elsif ( $row->{source} eq 'storage' ) {
			( $source, $target, $method ) = ( $char->storage => $char->inventory, 'sendStorageGet' )       if $row->{target} eq 'inventory';
			( $source, $target, $method ) = ( $char->storage => $char->cart,      'sendStorageGetToCart' ) if $row->{target} eq 'cart';
		} elsif ( $row->{source} eq 'cart' ) {
			( $source, $target, $method ) = ( $char->cart => $char->inventory, 'sendCartGet' )            if $row->{target} eq 'inventory';
			( $source, $target, $method ) = ( $char->cart => $char->storage,   'sendStorageAddFromCart' ) if $row->{target} eq 'storage';
		}

		# Make sure source and target are available.
		foreach ( [ $row->{source}, $source ], [ $row->{target}, $target ] ) {
			my ( $name, $list ) = @$_;
			next if $list->isReady;
			#name can be storage, inventory or cart
			error TF( "Your %s is not available. Unable to transfer item '%s'.\n", $name, $row->{item} );
			redo TRANSFER;
		}

		# Verify that the item is still in the source list and has not changed.
		my $item = $source->get( $row->{item}->{binID} );

		if ( !$item || $item->nameString ne $row->{item}->nameString ) {
			error TF( "%s item '%s' disappeared!\n", $row->{source}, $row->{item} );
			redo;
		}

		my $amount = min( $item->{amount}, $row->{amount} || $item->{amount} );
		#verify if we can carry the amount of item
		#if you're sending to storage, doesn't need to check weight
		#if there is no information about weight, there's no point in check
		if ($row->{target} ne 'storage' && $config{itemsCheckWeight} && (my $itemWeight = $item->weight())) {
			my $carrier = $row->{target} eq 'inventory' ? $char : $target;
			if ($carrier->{weight_max} && defined $carrier->{weight}) {
				my $freeWeight = int($carrier->{weight_max} - $carrier->{weight});
				if ($amount * ($itemWeight / 10) > $freeWeight) {
					$amount = max(0, int($freeWeight / ($itemWeight / 10)));
					warning TF("Amount of %s is more than you can carry, getting the maximum possible (%d)\n", $row->{item}, $amount);
					redo unless $amount;
				}
			}
		}

		if ( $row->{source} eq 'inventory' && $item->{equipped} ) {
			error TF( "Inventory item '%s' is equipped.\n", $item->{name} );
			redo;
		}

		my $target_item = $target->getByName( $row->{item}->{name} );
		my $stack_limit = $target->item_max_stack( $row->{item}->{nameID} );

		$amount = min($stack_limit, $amount);
		if ( $stack_limit - $amount < 0 || $target_item->{amount} - $stack_limit == 0) {
			error TF("Unable to add %s to %s. You can't stack over %s of this item\n", $item->name, $row->{target}, $stack_limit);
			redo;

		} elsif ( $target_item->{amount} + $amount > $stack_limit ) {
			warning TF("Amount of %s will surpass the maximum %s capacity (%d), transfering maximum possible (%d)\n",
			$row->{item}->name, $row->{target}, $stack_limit, $stack_limit - $target_item->{amount} );

			$amount = $stack_limit - $target_item->{amount};

		}
		# Transfer the item!
		$messageSender->$method( $item->{ID}, $amount );
	}

	AI::args()->{time} = time;
	AI::dequeue() if !@{ AI::args()->{items} };
}

#### CART ADD ####
# Put one or more items in cart.
# TODO: check for cart weight & number of items
sub processCartAdd {
	if (AI::action() eq "cartAdd" && timeOut(AI::args())) {
		my $item = AI::args()->{items}[0];
		my $invItem = $char->inventory->get($item->{index});
		my $selectedItems = AI::args()->{selectedItems};
		if ($invItem && (!$selectedItems || ($selectedItems->[0] && refaddr($invItem) == refaddr($selectedItems->[0])))) {
			$messageSender->sendCartAdd($invItem->{ID}, min($invItem->{amount}, $item->{amount} || $invItem->{amount}));
		}
		shift @{$selectedItems} if $selectedItems;
		shift @{AI::args()->{items}};
		AI::args()->{time} = time;
		AI::dequeue() if (@{AI::args()->{items}} <= 0);
	}
}

#### CART Get ####
# Get one or more items from cart.
sub processCartGet {
	if (AI::action() eq "cartGet" && timeOut(AI::args())) {
		my $item = AI::args()->{items}[0];
		my $amount = $item->{amount};
		my $cartItem = $char->cart->get($item->{index});
		my $selectedItems = AI::args()->{selectedItems};
		if ($cartItem && (!$selectedItems || ($selectedItems->[0] && refaddr($cartItem) == refaddr($selectedItems->[0])))) {
			$messageSender->sendCartGet($cartItem->{ID}, min($cartItem->{amount}, $item->{amount} || $cartItem->{amount}));
		}
		shift @{$selectedItems} if $selectedItems;
		shift @{AI::args()->{items}};
		AI::args()->{time} = time;
		AI::dequeue() if (@{AI::args()->{items}} <= 0);
	}
}

sub processAutoMakeArrow {
	return if ($char->{muted});
	####### AUTO MAKE ARROW #######
	if ((AI::isIdle() || AI::is(qw/route move autoBuy storageAuto follow sitAuto items_take items_gather/))
	 && timeOut($AI::Timeouts::autoArrow, 0.2) && $config{autoMakeArrows} && defined binFind(\@skillsID, 'AC_MAKINGARROW') ) {
		my $max = @arrowCraftID;
		my $nMake = 0;
		for (my $i = 0; $i < $max; $i++) {
			my $item = $char->inventory->get($arrowCraftID[$i]);
			next if (!$item);
			if ($arrowcraft_items{lc($item->{name})}) {
				$messageSender->sendArrowCraft($item->{nameID});
				$char->{selected_craft} = 1;
				debug "Making item\n", "ai_makeItem";
				$nMake++;
				last;
			}
		}
		$messageSender->sendArrowCraft(-1) if ($nMake == 0 && $max > 0);
		undef @arrowCraftID;
		if ($nMake == 0 && !$useArrowCraft){
			for my $item (@{$char->inventory}) {
				if ($arrowcraft_items{lc($item->{name})}) {
					$useArrowCraft = 1;
					last;
				}
			}
		}
		$AI::Timeouts::autoArrow = time;
	}

	if ($config{autoMakeArrows} && $useArrowCraft) {
		if (defined binFind(\@skillsID, 'AC_MAKINGARROW')) {
			ai_skillUse('AC_MAKINGARROW', 1, 0, 0, $accountID);
		}
		undef $useArrowCraft;
	}
}

sub processStartAutoStorageBuySell {
	return if ($shopstarted || $buyershopstarted);
	return if ($ai_v{sitAuto_forcedBySitCommand} || !$char->inventory->isReady());
	return unless (ai_canStartStorageSellBuy());

	return if (shouldStartAutoStorage());
	return if (shouldStartAutoSell());
	return if (shouldStartAutoBuy());

	my %plugin_args = ( return => 0 );
	Plugins::callHook('processStartAutoStorageBuySell_end' => \%plugin_args);
	return if ($plugin_args{return});
}

##### AUTO STORAGE #####
sub processAutoStorage {
	# storageAuto - chobit aska 20030128
	if (AI::action() eq "storageAuto" && AI::args()->{done}) {
		undef $timeout{ai_storageAuto_wait_before_action}{time};
		# Autostorage finished; trigger sellAuto unless autostorage was already triggered by it
		
		message T("Auto-storage sequence completed.\n"), "success";
		
		my $forcedBySell = AI::args()->{forcedBySell};
		my $forcedByBuy = AI::args()->{forcedByBuy};
		AI::dequeue();

		my %plugin_args = ( return => 0, forcedBySell => $forcedBySell, forcedByBuy => $forcedByBuy );
		Plugins::callHook('AI_storage_auto_completed' => \%plugin_args);
		return if ($plugin_args{return});

		if ($config{sellAuto} && ai_sellAutoCheck()) {
			if ($forcedByBuy) {
				AI::queue("sellAuto", {forcedByBuy => 1});
				Plugins::callHook('AI_sell_auto_queued');

			} elsif (!$forcedBySell) {
				AI::queue("sellAuto", {forcedByStorage => 1});
				Plugins::callHook('AI_sell_auto_queued');
			}
		}

	} elsif (AI::action() eq "storageAuto" && timeOut($timeout{'ai_storageAuto'})) {
		# Main autostorage block
		my $args = AI::args();

		my $do_route;

		if (!$config{storageAuto_useChatCommand} && !$config{storageAuto_useItem}) {

			if (!exists $args->{npc} || !exists $args->{npc}{ok}) {
				# Check if NPC info is provided in args
				if (exists $args->{npc}) {
					debug "[storageAuto] Using npc information from arguments.\n";
					if (exists $args->{npc}{map} && $args->{npc}{map} ne "" && exists $args->{npc}{pos} && exists $args->{npc}{pos}{x} && $args->{npc}{pos}{x} ne "" && exists $args->{npc}{pos}{y} && $args->{npc}{pos}{y} ne "") {
						$args->{npc}{ok} = 1;
					}
				# If not, get from config
				} else {
					debug "[storageAuto] Using npc information from config.\n";
					$args->{npc} = {};
					getNPCInfo($config{storageAuto_standpoint} || $config{'storageAuto_npc'}, $args->{npc});
				}
				if (!defined($args->{npc}{ok})) {
					error "[storageAuto] Invalid npc information given.\n";
					$args->{done} = 1;
					return;
				}
			}

			if (!AI::args()->{distance}) {
				if ($config{storageAuto_standpoint}) {
					AI::args()->{distance} = 1;
				} elsif ($config{'storageAuto_maxDistance'} && $config{'storageAuto_distance'}) {	# Calculate variable or fixed (old) distance
					AI::args()->{distance} = $config{'storageAuto_distance'} + round(rand($config{'storageAuto_maxDistance'} - $config{'storageAuto_distance'}));
				} else {
					AI::args()->{distance} = $config{'storageAuto_distance'} || 3;
				}
			}

			# Determine whether we have to move to the NPC
			if ($field->baseName ne $args->{npc}{map}) {
				$do_route = 1;
			} else {
				my $distance_from_char = blockDistance($args->{npc}{pos}, $char->{pos_to});
				if (($distance_from_char > AI::args()->{distance}) && !defined($args->{sentStore}) && !$char->storage->isReady()) {
					$do_route = 1;
				}
			}

			if ($do_route) {
				if ($args->{warpedToSave} && !$args->{mapChanged} && !timeOut($args->{warpStart}, 8)) {
					undef $args->{warpedToSave};
				}

				# If warpToBuyOrSell is set, warp to saveMap if we haven't done so
				if (shouldUseWarpToSaveMapForBuyOrSell($args)) {
					if ($char->{sitting}) {
						message T("Standing up to auto-storage\n"), "teleport";
						ai_setSuspend(0);
						stand();
					} else {
						$args->{warpedToSave} = 1;
						# If we still haven't warped after a certain amount of time, fallback to walking
						$args->{warpStart} = time unless $args->{warpStart};
						message T("Teleporting to auto-storage\n"), "teleport";
						ai_useTeleport(2);
					}
					$timeout{'ai_storageAuto'}{'time'} = time;
				} else {
					# warpToBuyOrSell is not set, or we've already warped, or timed out. Walk to the NPC
					message TF("Calculating auto-storage route to: %s(%s): %s, %s\n", $maps_lut{$args->{npc}{map}.'.rsw'}, $args->{npc}{map}, $args->{npc}{pos}{x}, $args->{npc}{pos}{y}), "route";
					ai_route($args->{npc}{map}, $args->{npc}{pos}{x}, $args->{npc}{pos}{y},
						 attackOnRoute => 1,
						 distFromGoal => AI::args()->{distance});
				}
			}
		}
		if (!$do_route) {
			# Talk to NPC if we haven't done so
			if (!defined($args->{sentStore})) {
				if ($config{storageAuto_useChatCommand}) {
					$messageSender->sendChat($config{storageAuto_useChatCommand});
				} elsif ($config{storageAuto_useItem}) {
					my $itemToOpenStorageWith = Actor::Item::get($config{storageAuto_useItem_item});

					if (!$itemToOpenStorageWith) {
						error TF("Cannot find item %s to open storage\n", $config{storageAuto_useItem_item});

						if ($config{storageAuto_npc}) {
							warning TF("Falling back to regular npc at %s, disabling storageAuto_useItem\n", $config{storageAuto_npc});
							configModify("storageAuto_useItem", 0);
						} else {
							warning T("No fallback npc specified, disabling storageAuto\n");
							configModify("storageAuto", 0);
							AI::dequeue() if (AI::action() eq "storageAuto");
						}
						return;
					}

					if (timeOut($timeout{ai_storageAuto_useItem})) {
						debug TF("Consuming item %s to open storage\n", $config{storageAuto_useItem});

						$itemToOpenStorageWith->use;
						$timeout{ai_storageAuto_useItem}{time} = time;
					}
				} else {
					if (!ai_canOpenStorage()) {
						warning TF("Cannot open storage, giving up\n");
						AI::args()->{done} = 1;
						return;
					}

					my $steps;
					# Determine steps based on args or config
					if ($args->{npc} && $args->{npc}{sequence}) {
						$steps = $args->{npc}{sequence};
					} else {
						# Use config steps based on storageAuto_npc_type
						if ($config{'storageAuto_npc_type'} eq "" || $config{'storageAuto_npc_type'} eq "1") {
							warning T("Warning storageAuto has changed. Please read News.txt\n") if ($config{'storageAuto_npc_type'} eq "");
							if (grep { $masterServer->{serverType} eq $_ } qw(ROla) && $config{'storageAuto_npc'} =~ /prontera|payon/i) {
    							$steps = "c r2";
								debug "Using standard ROla npc storage steps.\n", "npc";
							} else {
								$steps = "c r1";
								debug "Using standard iRO npc storage steps.\n", "npc";
							}
						} elsif ($config{'storageAuto_npc_type'} eq "2") {
							$steps = "c c r1";
							debug "Using iRO comodo (location) npc storage steps.\n", "npc";
						} elsif ($config{'storageAuto_npc_type'} eq "3") {
							message T("Using storage steps defined in config.\n"), "info";
							$steps = $config{'storageAuto_npc_steps'};
						} elsif ($config{'storageAuto_npc_type'} ne "" && $config{'storageAuto_npc_type'} ne "1" && $config{'storageAuto_npc_type'} ne "2" && $config{'storageAuto_npc_type'} ne "3") {
							error T("Something is wrong with storageAuto_npc_type in your config.\n");
							$steps = $config{'storageAuto_npc_steps'} || "c r1"; # default
						}
					}

					my $x = $args->{npc}{pos}{x};
					my $y = $args->{npc}{pos}{y};
					ai_talkNPC($x, $y, $steps);
					AI::args()->{'is_storageAuto'} = 1;
				}

				#delete $ai_v{temp}{storage_opened};
				$args->{sentStore} = 1;

				# NPC talk retry
				$AI::Timeouts::storageOpening = time;
				$timeout{'ai_storageAuto'}{'time'} = time;
				return;
			}

			if (!$char->storage->isReady()) {
				# NPC talk retry
				if (timeOut($AI::Timeouts::storageOpening, 40)) {
					undef $args->{sentStore};
					debug "Retry talking to autostorage NPC.\n", "npc";
				}

				# Storage not yet opened; stop and wait until it's open
				return;
			}

			my %pluginArgs;
			Plugins::callHook('AI_storage_open', \%pluginArgs); # we can hook here to perform actions BEFORE any storage function
			return if ($pluginArgs{return});

			if (!$timeout{ai_storageAuto_wait_before_action}{time}) {
				$timeout{ai_storageAuto_wait_before_action}{time} = time;
				return;
			} elsif (!timeOut($timeout{ai_storageAuto_wait_before_action})) {
				return;
			}

			if (!$args->{getStart}) {
				$args->{done} = 1;

				# if storage is full disconnect if it says so in conf
				if ($char->storage->wasOpenedThisSession() && $char->storage->isFull()) {
					Plugins::callHook('AI_storage_full', \%pluginArgs);
					if ($config{'dcOnStorageFull'}) {
						$messageSender->sendQuit();
						error T("Auto disconnecting on StorageFull!\n");
						chatLog("k", T("*** Your storage is full , disconnect! ***\n"));
						quit();
					}
				}

				# inventory to storage
				$args->{nextItem} = 0 unless $args->{nextItem};
				for (my $i = $args->{nextItem}; $i < $char->inventory->size; $i++) {
					my $item = $char->inventory->[$i];
					next if $item->{equipped};
					next if ($item->{broken} && $item->{type} == 7); # dont store pet egg in use

					if (defined($args->{lastInventoryCount}) &&  defined($args->{lastNameID}) && defined($args->{lastAmount}) &&
					    $args->{lastNameID} == $item->{nameID} &&
					    $args->{lastInventoryCount} == $char->inventory->size &&
						$args->{lastAmount} == $item->{amount}
					) {
						error TF("Unable to store %s.\n", $item->{name});

						if ($char->storage->getByName($item->{name})) {
							Plugins::callHook('AI_storage_item_full', {
									item => $item,
								}
							);
						}
						next;
					}

					my $control = items_control($item->{name}, $item->{nameID});

					debug "AUTOSTORAGE: $item->{name} x $item->{amount} - store = $control->{storage}, keep = $control->{keep}\n", "storage";
					if ($control->{storage} && $item->{amount} > $control->{keep}) {
						if ($args->{lastIndex} eq $item->{ID} &&
						    timeOut($timeout{'ai_storageAuto_giveup'})) {
							return;
						} elsif ($args->{lastIndex} ne $item->{ID}) {
							$timeout{ai_storageAuto_giveup}{time} = time;
						}
						undef $args->{done};
						$args->{lastIndex} = $item->{ID};
						$args->{lastNameID} = $item->{nameID};
						$args->{lastAmount} = $item->{amount};
						$args->{lastInventoryCount} = $char->inventory->size;
						$messageSender->sendStorageAdd($item->{ID}, $item->{amount} - $control->{keep});
						$timeout{ai_storageAuto}{time} = time;
						$args->{nextItem} = $i;
						return;
					}
				}

				# cart to storage
				# we don't really need to check if we have a cart
				# if we don't have one it will not find any items to loop through
				$args->{cartNextItem} = 0 unless $args->{cartNextItem};
				for (my $i = $args->{cartNextItem}; $i < $char->cart->size; $i++) {
					my $item = $char->cart->[$i];
					next unless ($item && %{$item});

					my $control = items_control($item->{name}, $item->{nameID});

					debug "AUTOSTORAGE (cart): $item->{name} x $item->{amount} - store = $control->{storage}, keep = $control->{keep}\n", "storage";
					# store from cart as well as inventory if the flag is equal to 2
					if ($control->{storage} == 2 && $item->{amount} > $control->{keep}) {
						if ($args->{cartLastIndex} eq $item->{ID} &&
						    timeOut($timeout{'ai_storageAuto_giveup'})) {
							error TF("Unable to store %s.\n", $item->{name});
							next;
						} elsif ($args->{cartLastIndex} ne $item->{ID}) {
							$timeout{ai_storageAuto_giveup}{time} = time;
						}
						undef $args->{done};
						$args->{cartLastIndex} = $item->{ID};
						$messageSender->sendStorageAddFromCart($item->{ID}, $item->{amount} - $control->{keep});
						$timeout{ai_storageAuto}{time} = time;
						$args->{cartNextItem} = $i;
						return;
					}
				}

				if ($args->{done}) {
					# plugins can hook here and decide to keep storage open longer
					my %hookArgs;
					Plugins::callHook('AI_storage_done', \%hookArgs);
					undef $args->{done} if ($hookArgs{return});
				}
			}


			# getAuto begin

			if (!$args->{getStart} && $args->{done} == 1) {
				$args->{getStart} = 1;
				undef $args->{done};
				$args->{index} = 0;
				$args->{retry} = 0;
				return;
			}

			# Repeat until there is no more items to get
			if (defined($args->{getStart}) && $args->{done} != 1) {
				Misc::checkValidity("AutoStorage part 3");
				while (exists $config{"getAuto_$args->{index}"}) {
					if (!$config{"getAuto_$args->{index}"}
						|| $config{"getAuto_$args->{index}_disabled"}
						|| !checkSelfCondition("getAuto_$args->{index}")) {
						$args->{index}++;
						next;
					}

					my %item;
					my $itemName = $config{"getAuto_$args->{index}"};
					if (!$itemName) {
						$args->{index}++;
						next;
					}
					my $invItem = $char->inventory->getByName($itemName) || $char->inventory->getByNameID($itemName);
					my $invAmount = $char->inventory->sumByName($itemName) || $char->inventory->sumByNameID($itemName);
					my $storeItem = $char->storage->getByName($itemName) || $char->storage->getByNameID($itemName);
					my $storeAmount = $char->storage->sumByName($itemName) || $char->storage->sumByNameID($itemName);
					$item{name} = $itemName;
					$item{inventory}{index} = $invItem ? $invItem->{binID} : undef;
					$item{inventory}{amount} = $invItem ? $invAmount : 0;
					$item{storage}{index} = $storeItem ? $storeItem->{binID} : undef;
					$item{storage}{amount} = $storeItem ? $storeAmount : 0;
					$item{max_amount} = $config{"getAuto_$args->{index}"."_maxAmount"};
					$item{amount_needed} = $item{max_amount} - $item{inventory}{amount};
					$item{dcOnEmpty} = $config{"getAuto_$args->{index}"."_dcOnEmpty"};

					# Calculate the amount to get
					if ($item{amount_needed} > 0) {
						$item{amount_get} = ($item{storage}{amount} >= $item{amount_needed})? $item{amount_needed} : $item{storage}{amount};
					}

					if (my $last = $args->{getAuto_lastWithdrawal}) {
						my ($index, $lastItem, $lastAmount) = @$last;
						$args->{retry} = 0 if $index != $args->{index} || $lastItem->{amount} < $lastAmount;
					}

					# Try at most 3 times to get the item
					if (($item{amount_get} > 0) && ($args->{retry} < 3)) {
						my $amount = min($item{amount_get}, $storeItem->{amount});
						my $batchSize = $config{"getAuto_$args->{index}"."_batchSize"};

						if ($batchSize && $batchSize < $item{amount_get}) {
							$amount = min($amount, $batchSize);
							my $remaining = $item{amount_get} - $amount;
							message TF("Attempt to get %s (batchSize) x %s from storage, retry: %s, remaining %s\n", $amount, $item{name}, $ai_seq_args[0]{retry}, $remaining), "storage", 1;
						} else {
							message TF("Attempt to get %s x %s from storage, retry: %s\n", $amount, $item{name}, $ai_seq_args[0]{retry}), "storage", 1;
						}

						$args->{getAuto_lastWithdrawal} = [$args->{index}, $storeItem, $storeItem->{amount}];
						$messageSender->sendStorageGet($storeItem->{ID}, $amount);
						$timeout{ai_storageAuto}{time} = time;
						$args->{retry}++;
						return;

						# we don't inc the index when amount_get is more then 0, this will enable a way of retrying
						# on next loop if it fails this time
					}

					if ($item{storage}{amount} < $item{amount_needed}) {
						warning TF("storage: %s out of stock\n", $item{name});
						Plugins::callHook('AI_storage_item_out_of_stock', {
								name => $config{"getAuto_$args->{index}"},
								getAutoIndex => $args->{index},
							}
						);
						if ($item{dcOnEmpty}) {
							debug TF("Disconnecting on empty %s!\n", $item{name});
							$char->{dcOnEmptyItems} .= "," if ($char->{dcOnEmptyItems} ne "");
							$char->{dcOnEmptyItems} .= $item{name};
						}
					}

					if (!$config{relogAfterStorage} && $args->{retry} >= 3 && !$args->{warned}) {
						# We tried 3 times to get the item and failed.
						# There is a weird server bug which causes this to happen,
						# but I can't reproduce it. This can be worked around by
						# relogging in after autostorage.
						warning T("Kore tried to get an item from storage 3 times, but failed.\n" .
							  "This problem could be caused by a server bug.\n" .
							  "To work around this problem, set 'relogAfterStorage' to 1, and relogin.\n");
						$args->{warned} = 1;
					}

					# We got the item, or we tried 3 times to get it, but failed.
					# Increment index and process the next item.
					$args->{index}++;
					delete $args->{getAuto_lastWithdrawal};
					$args->{retry} = 0;
				}
				Misc::checkValidity("AutoStorage part 4");
			}

			# plugins can hook here and decide to keep storage open longer after getAuto
			my %hookArgs;
			Plugins::callHook('AI_storage_done_after_getAuto', \%hookArgs);
			return if ($hookArgs{return});

			$messageSender->sendStorageClose() unless $config{storageAuto_keepOpen};
			if ($args->{'forcedBySell'} == 1 && percent_weight($char) >= $config{'itemsMaxWeight_sellOrStore'} && ai_storageAutoCheck()) {
				error T("Character is still overweight after storageAuto (storage is full?)\n");
				if ($config{dcOnStorageFull}) {
					$messageSender->sendQuit();
					error T("Auto disconnecting on StorageFull!\n");
					chatLog("k", T("*** Your storage is full , disconnect! ***\n"));
					quit();
				}
			}

			if ($config{'relogAfterStorage'} && $config{'XKore'} ne "1") {
				writeStorageLog(0);
				relog();
			}
			$args->{done} = 1;
		}
	}
}

#####AUTO SELL#####
sub processAutoSell {
	return if ($shopstarted || $buyershopstarted);
	if (AI::action() eq "sellAuto" && AI::args()->{'done'}) {

		if (exists AI::args()->{'error'}) {
			error AI::args()->{'error'}.".\n";
		}
		message T("Auto-sell sequence completed.\n"), "success";

		my $forcedByBuy = AI::args()->{'forcedByBuy'};
		my $forcedByStorage = AI::args()->{'forcedByStorage'};
		AI::dequeue();

		my %plugin_args = ( return => 0, forcedByBuy => $forcedByBuy, forcedByStorage => $forcedByStorage );
		Plugins::callHook('AI_sell_auto_completed' => \%plugin_args);
		return if ($plugin_args{return});

		if ($forcedByStorage) {
			AI::queue("buyAuto", {forcedByStorage => 1});
			Plugins::callHook('AI_buy_auto_queued');

		} elsif (!$forcedByBuy) {
			AI::queue("buyAuto", {forcedBySell => 1});
			Plugins::callHook('AI_buy_auto_queued');
		}
	} elsif (AI::action() eq "sellAuto" && timeOut($timeout{'ai_sellAuto'})) {
		my $args = AI::args();

		if (exists $args->{sentSellPacket_time} && exists $args->{'sentEmptyList'}) {
			$args->{'done'} = 1;
			return;

		} elsif (exists $args->{sentSellPacket_time} && !exists $args->{'sentEmptyList'}) {
			if (exists $args->{recv_sell_packet}) {
				$args->{'done'} = 1;

			} elsif (timeOut($args->{sentSellPacket_time}, $timeout{ai_sellAuto_wait_after_packet_giveup}{timeout})) {
				$args->{'error'} = 'Did not received the sell result from server after sell packet was sent';
				$args->{'done'} = 1;
			}
			return;

		}

		$args->{'npc'} = {};
		my $destination = $config{sellAuto_standpoint} || $config{sellAuto_npc};
		getNPCInfo($destination, $args->{'npc'});
		if (!defined($args->{'npc'}{'ok'})) {
			$args->{'done'} = 1;
			return;
		}

		if (!$args->{distance}) {
			if ($config{'sellAuto_standpoint'}) {
				$args->{distance} = 1;
			} elsif ($config{'sellAuto_maxDistance'} && $config{'sellAuto_distance'}) {
				$args->{distance} = $config{'sellAuto_distance'} + round(rand($config{'sellAuto_maxDistance'} - $config{'sellAuto_distance'}));
			} else {
				$args->{distance} = $config{'sellAuto_distance'} || 3;
			}
		}

		undef $ai_v{'temp'}{'do_route'};
		if ($field->baseName ne $args->{'npc'}{'map'}) {
			$ai_v{'temp'}{'do_route'} = 1;
		} else {
			my $found = 0;
			foreach my $actor (@{$npcsList->getItems()}) {
				my $pos = $actor->{pos};
				next if ($actor->{statuses}->{EFFECTSTATE_BURROW});
				if ($pos->{x} == $args->{npc}{pos}{x} && $pos->{y} == $args->{npc}{pos}{y}) {
					if (defined $actor->{name}) {
						$found = 1;
						last;
					}
				}
			}
			unless ($found) {
				$ai_v{'temp'}{'distance'} = blockDistance($args->{'npc'}{'pos'}, $chars[$config{'char'}]{'pos_to'});
				if (($ai_v{'temp'}{'distance'} > $args->{distance}) && !defined($args->{sentSell})) {
					$ai_v{'temp'}{'do_route'} = 1;
				}
			}
		}
		if ($ai_v{'temp'}{'do_route'}) {
			if ($args->{'warpedToSave'} && !$args->{'mapChanged'} && !timeOut($args->{warpStart}, 8)) {
				undef $args->{'warpedToSave'};
			}

			if (shouldUseWarpToSaveMapForBuyOrSell($args)) {
				if ($char->{sitting}) {
					message T("Standing up to auto-sell\n"), "teleport";
					ai_setSuspend(0);
					stand();
				} else {
					$args->{'warpedToSave'} = 1;
					# If we still haven't warped after a certain amount of time, fallback to walking
					$args->{warpStart} = time unless $args->{warpStart};
					message T("Teleporting to auto-sell\n"), "teleport";
					ai_useTeleport(2);
				}
				$timeout{'ai_sellAuto'}{'time'} = time;
			} else {
	 			message TF("Calculating auto-sell route to: %s(%s): %s, %s\n", $maps_lut{$ai_seq_args[0]{'npc'}{'map'}.'.rsw'}, $ai_seq_args[0]{'npc'}{'map'}, $ai_seq_args[0]{'npc'}{'pos'}{'x'}, $ai_seq_args[0]{'npc'}{'pos'}{'y'}), "route";
				ai_route($args->{'npc'}{'map'}, $args->{'npc'}{'pos'}{'x'}, $args->{'npc'}{'pos'}{'y'},
					attackOnRoute => 1,
					distFromGoal => $args->{distance},
					noSitAuto => 1);
			}
		} else {

			if (!exists $args->{'sentNpcTalk'}) {

				# load the real npc location just in case we used standpoint
				my $realpos = {};
				getNPCInfo($config{"sellAuto_npc"}, $realpos);

				ai_talkNPC($realpos->{pos}{x}, $realpos->{pos}{y}, $config{sellAuto_npc_steps} || 's');

				$args->{'sentNpcTalk'} = 1;
				$args->{'sentNpcTalk_time'} = time;

				return;

			} elsif (!defined $ai_v{'npc_talk'} || $ai_v{'npc_talk'}{'talk'} ne 'sell') {
				if (timeOut($args->{'sentNpcTalk_time'}, $timeout{ai_sellAuto_wait_giveup_npc}{timeout})) {
					$args->{'error'} = 'Npc did not respond';
					$args->{'done'} = 1;
				}
				return;

			} elsif (!exists $args->{'recv_sellList_time'}) {
				$args->{'recv_sellList_time'} = time;
				return;

			} else {
				return unless (timeOut($args->{'recv_sellList_time'}, $timeout{ai_sellAuto_wait_before_sell}{timeout}));
			}

			Plugins::callHook('AI_sell_auto');

			# Form list of items to sell
			@sellList = ();
			for my $item (@{$char->inventory}) {
				next if ($item->{equipped} || !$item->{sellable});
				next if ($config{sellAuto_keepEnhanced} && $item->isEnhanced);

				my $control = items_control($item->{name}, $item->{nameID});

				if ($control->{'sell'} && $item->{'amount'} > $control->{keep}) {
					my %obj;
					$obj{ID} = $item->{ID};
					$obj{amount} = $item->{amount} - $control->{keep};
					push @sellList, \%obj;
				}
			}

			if (@sellList == 0) {
				$args->{'sentEmptyList'} = 1;
			}

			completeNpcSell(\@sellList);

			delete $args->{'sentNpcTalk'};
			delete $args->{'sentNpcTalk_time'};
			delete $args->{'recv_sellList_time'};

			$args->{sentSellPacket_time} = time;

			Plugins::callHook('AI_sell_auto_done');
		}
	}
}

#####AUTO BUY#####
sub processAutoBuy {
	return if ($shopstarted || $buyershopstarted);
	if (AI::action() eq "buyAuto" && AI::args()->{'done'}) {

		if (exists AI::args()->{'error'}) {
			error AI::args()->{'error'}.".\n";
		}
		message T("Auto-buy sequence completed.\n"), "success";

		# buyAuto finished
		my $forcedBySell = AI::args()->{'forcedBySell'};
		my $forcedByStorage = AI::args()->{'forcedByStorage'};
		AI::dequeue();

		my %plugin_args = ( return => 0, forcedBySell => $forcedBySell, forcedByStorage => $forcedByStorage );
		Plugins::callHook('AI_buy_auto_completed' => \%plugin_args);
		return if ($plugin_args{return});

		if ($forcedBySell && $config{storageAuto} && ai_canOpenStorage()) {
			AI::queue("storageAuto", {forcedBySell => 1});
			Plugins::callHook('AI_storage_auto_queued');

		} elsif (!$forcedByStorage && $config{storageAuto} && ai_canOpenStorage()) {
			AI::queue("storageAuto", {forcedByBuy => 1});
			Plugins::callHook('AI_storage_auto_queued');
		}

	} elsif (AI::action() eq "buyAuto" && timeOut($timeout{ai_buyAuto_wait})) {
		Plugins::callHook('AI_buy_auto');
		my $args = AI::args();

		if (exists $args->{sentBuyPacket_time} && exists $args->{index_failed}{$args->{lastIndex}}) {
			if (timeOut($args->{sentBuyPacket_time}, $timeout{ai_buyAuto_wait_after_restart}{timeout})) {
				delete $args->{sentBuyPacket_time};
				delete $args->{lastIndex};
				delete $args->{distance};
			}
			return;

		} elsif (exists $args->{sentBuyPacket_time} && !exists $args->{index_failed}{$args->{lastIndex}}) {
			if (exists $args->{recv_buy_packet}) {
				delete $args->{sentBuyPacket_time};
				delete $args->{recv_buy_packet};
				$args->{recv_buy_packet_time} = time;
				if (delete $args->{recv_buy_packet_overweight} && !$args->{weight_recovery} && (!defined $config{buyAuto_freeWeightOnOverweight} || $config{buyAuto_freeWeightOnOverweight})) {
					if ($config{storageAuto} && ($config{storageAuto_npc} || $config{storageAuto_useChatCommand} || $config{storageAuto_useItem}) && ai_storageAutoCheck()) {
						$args->{weight_recovery} = 1;
						AI::queue("storageAuto", {forcedByBuy => 1});
						Plugins::callHook('AI_storage_auto_queued');
					} elsif ($config{sellAuto} && $config{sellAuto_npc} && ai_sellAutoCheck()) {
						$args->{weight_recovery} = 1;
						AI::queue("sellAuto", {forcedByBuy => 1});
						Plugins::callHook('AI_sell_auto_queued');
					}
				}

			} elsif (timeOut($args->{sentBuyPacket_time}, $timeout{ai_buyAuto_wait_after_packet_giveup}{timeout})) {
				$args->{'error'} = 'Did not received the buy result from server after buy packet was sent';
				$args->{'done'} = 1;
			}
			return;

		} elsif (exists $args->{recv_buy_packet_time}) {
			if (timeOut($args->{recv_buy_packet_time}, $timeout{ai_buyAuto_wait_after_restart}{timeout})) {
				delete $args->{recv_buy_packet_time};
				delete $args->{lastIndex};
				delete $args->{distance};
			}
			return;

		}

		if (!exists $args->{lastIndex}) {

			delete $args->{index};
			for (my $i = 0; exists $config{"buyAuto_$i"}; $i++) {
				next if (!$config{"buyAuto_$i"} || !$config{"buyAuto_${i}_npc"} || $config{"buyAuto_${i}_disabled"});
				next if ($config{"buyAuto_${i}_maxBase"} =~ /^\d{1,}$/ && $char->{lv} > $config{"buyAuto_${i}_maxBase"});
				next if ($config{"buyAuto_${i}_minBase"} =~ /^\d{1,}$/ && $char->{lv} < $config{"buyAuto_${i}_minBase"});
				# did we already fail to do this buyAuto slot? (only fails in this way if the item is nonexistant)
				next if (exists $args->{index_failed}{$i});

				my $amount;
				if ($config{"buyAuto_$i"} =~ /^\d{3,}$/) {
					$amount = $char->inventory->sumByNameID($config{"buyAuto_$i"}, $config{"buyAuto_${i}_onlyIdentified"});
				}
				else {
					$amount = $char->inventory->sumByName($config{"buyAuto_$i"}, $config{"buyAuto_${i}_onlyIdentified"});
				}

				if ($config{"buyAuto_$i"."_maxAmount"} ne "" && $amount < $config{"buyAuto_$i"."_maxAmount"}) {
					next if (($config{"buyAuto_$i"."_price"} && ($char->{zeny} < $config{"buyAuto_$i"."_price"})) || ($config{"buyAuto_$i"."_zeny"} && !inRange($char->{zeny}, $config{"buyAuto_$i"."_zeny"})));

					# get NPC info, use standpoint if provided
					$args->{npc} = {};
					my $destination = $config{"buyAuto_$i"."_standpoint"} || $config{"buyAuto_$i"."_npc"};
					getNPCInfo($destination, $args->{npc});

					# did we succeed to load NPC info from this slot?
					# (doesnt check validity of _npc if we used _standpoint...)
					if ($args->{npc}{ok}) {
						$args->{index} = $i;
						last;
					}
					$args->{index_failed}{$i} = 1;
				}
			}

			# Failed to load any slots for buyAuto (we're done or they're all invalid)
			if (!exists $args->{index}) {
				$args->{'done'} = 1;
				return;
			}

			undef $ai_v{'temp'}{'do_route'};
			if (!$args->{distance}) {
				# Calculate variable or fixed (old) distance
				if ($config{"buyAuto_$args->{index}"."_standpoint"}) {
					$args->{distance} = 1;
				} elsif ($config{"buyAuto_".$args->{index}."_minDistance"} && $config{"buyAuto_".$args->{index}."_maxDistance"}) {
					$args->{distance} = $config{"buyAuto_$args->{index}"."_minDistance"} + round(rand($config{"buyAuto_$args->{index}"."_maxDistance"} - $config{"buyAuto_$args->{index}"."_minDistance"}));
				} else {
					$args->{distance} = $config{"buyAuto_$args->{index}"."_distance"};
				}
			}

			if ($field->baseName ne $args->{'npc'}{'map'}) {
				$ai_v{'temp'}{'do_route'} = 1;
			} else {
				my $found = 0;
				foreach my $actor (@{$npcsList->getItems()}) {
					my $pos = $actor->{pos};
					next if ($actor->{statuses}->{EFFECTSTATE_BURROW});
					if ($pos->{x} == $args->{npc}{pos}{x} && $pos->{y} == $args->{npc}{pos}{y}) {
						if (defined $actor->{name}) {
							$found = 1;
							last;
						}
					}
				}
				unless ($found) {
					$ai_v{'temp'}{'distance'} = blockDistance($args->{'npc'}{'pos'}, $chars[$config{'char'}]{'pos_to'});
					if (($ai_v{'temp'}{'distance'} > $args->{distance}) && !exists $args->{'sentNpcTalk'}) {
						$ai_v{'temp'}{'do_route'} = 1;
					}
				}
			}

			if ($ai_v{'temp'}{'do_route'}) {
				if ($args->{warpedToSave} && !$args->{mapChanged} && !timeOut($args->{warpStart}, 8)) {
					undef $args->{warpedToSave};
				}

				if (shouldUseWarpToSaveMapForBuyOrSell($args)) {
					if ($char->{sitting}) {
						message T("Standing up to auto-buy\n"), "teleport";
						ai_setSuspend(0);
						stand();
					} else {
						$args->{warpedToSave} = 1;
						# If we still haven't warped after a certain amount of time, fallback to walking
						$args->{warpStart} = time unless $args->{warpStart};
						message T("Teleporting to auto-buy\n"), "teleport";
						ai_useTeleport(2);
					}
					$timeout{ai_buyAuto_wait}{time} = time;

				} else {
					message TF("Calculating auto-buy route to: %s (%s): %s, %s\n", $maps_lut{$args->{npc}{map}.'.rsw'}, $args->{npc}{map}, $args->{npc}{pos}{x}, $args->{npc}{pos}{y}), "route";
					ai_route($args->{npc}{map}, $args->{npc}{pos}{x}, $args->{npc}{pos}{y},
						attackOnRoute => 1,
						distFromGoal => $args->{distance});
				}
				return;
			}
		}

		if (!exists $args->{lastIndex}) {
			$args->{lastIndex} = $args->{index};
			return;

		} elsif (!exists $args->{'sentNpcTalk'}) {

			# load the real npc location just in case we used standpoint
			my $realpos = {};
			getNPCInfo($config{"buyAuto_".$args->{lastIndex}."_npc"}, $realpos);

			if ( $config{"buyAuto_".$args->{lastIndex}."_isMarket"} ) {
				ai_talkNPC($realpos->{pos}{x}, $realpos->{pos}{y}, $config{"buyAuto_".$args->{lastIndex}."_npc_steps"} || undef);
			} else {
				ai_talkNPC($realpos->{pos}{x}, $realpos->{pos}{y}, $config{"buyAuto_".$args->{lastIndex}."_npc_steps"} || 'b');
			}

			$args->{'sentNpcTalk'} = 1;
			$args->{'sentNpcTalk_time'} = time;

			return;

		} elsif (!defined $ai_v{'npc_talk'} || $ai_v{'npc_talk'}{'talk'} ne 'store') {
			if (timeOut($args->{'sentNpcTalk_time'}, $timeout{ai_buyAuto_wait_giveup_npc}{timeout})) {
				$args->{'error'} = 'Npc did not respond';
				$args->{'done'} = 1;
			}
			return;

		} elsif (!exists $args->{'recv_buyList_time'}) {
			$args->{'recv_buyList_time'} = time;
			return;

		} else {
			return unless (timeOut($args->{'recv_buyList_time'}, $timeout{ai_buyAuto_wait_before_buy}{timeout}));
		}

		my @buyList;

		my $item;
		if ($config{"buyAuto_".$args->{lastIndex}} =~ /^\d{3,}$/) {
			$item = $storeList->getByNameID( $config{"buyAuto_".$args->{lastIndex}} );
			$args->{'nameID'} = $config{"buyAuto_".$args->{lastIndex}} if (defined $item);
		}
		else {
			$item = $storeList->getByName( $config{"buyAuto_".$args->{lastIndex}} );
			$args->{'nameID'} = $item->{nameID} if (defined $item);
		}

		if (!exists $args->{'nameID'}) {
			$args->{index_failed}{$args->{lastIndex}} = 1;
			error "buyAuto index ".$args->{lastIndex}." (".$config{"buyAuto_".$args->{lastIndex}}.") failed, item doesn't exist in npc sell list.\n", "npc";

		} else {
			my $maxbuy = ($config{"buyAuto_".$args->{lastIndex}."_price"}) ? int($char->{zeny}/$config{"buyAuto_$args->{index}"."_price"}) : 30000; # we assume we can buy 30000, when price of the item is set to 0 or undef
			my $needbuy = $config{"buyAuto_".$args->{lastIndex}."_maxAmount"};

			my $inv_amount = $char->inventory->sumByNameID($args->{'nameID'}, $config{"buyAuto_".$args->{lastIndex}."_onlyIdentified"});

			$needbuy -= $inv_amount;

			my $buy_amount = ($maxbuy > $needbuy) ? $needbuy : $maxbuy;

			# support to market
			if ($item->{amount} && $item->{amount} < $buy_amount) {
				$buy_amount = $item->{amount};
			}

			my $batchSize = $config{"buyAuto_".$args->{lastIndex}."_batchSize"};

			if ($batchSize && $batchSize < $buy_amount) {

				while ($buy_amount > 0) {
					my $amount = ($buy_amount > $batchSize) ? $batchSize : $buy_amount;
					my %buy = (
						itemID  => $args->{'nameID'},
						amount => $amount
					);
					push(@buyList, \%buy);
					$buy_amount -= $amount;
				}

			} else {
				my %buy = (
					itemID  => $args->{'nameID'},
					amount => $buy_amount
				);
				push(@buyList, \%buy);
			}
		}

		completeNpcBuy(\@buyList);

		delete $args->{'nameID'};
		delete $args->{'sentNpcTalk'};
		delete $args->{'sentNpcTalk_time'};
		delete $args->{'recv_buyList_time'};

		$args->{sentBuyPacket_time} = time;
	}
}

##### AUTO-CART ADD/GET ####
sub processAutoCart {
	if ((AI::isIdle() || AI::is(qw/route move buyAuto follow sitAuto items_take items_gather/))) {
		my $timeout = $timeout{ai_cartAutoCheck}{timeout} || 2;
		if (timeOut($AI::Timeouts::autoCart, $timeout) && $char->cartActive) {
			my @addItems;
			my @getItems;
			my %invAmounts;
			$invAmounts{lc $_->{name}} += $_->{amount} for @{$char->inventory};
			my $max;

			if ($char->cart->{weight_max} && $char->cart->{weight} < $char->cart->{weight_max}) {
				for my $invItem (@{$char->inventory}) {
					next if ($invItem->{broken} && $invItem->{type} == 7); # dont auto-cart add pet eggs in use
					next if ($invItem->{equipped});
					my $control = items_control($invItem->{name}, $invItem->{nameID});
					my $name = lc $invItem->{name};
					if ($control->{cart_add} && $invAmounts{$name} > $control->{keep}) {
						my %obj;
						$obj{index} = $invItem->{binID};
						$obj{amount} = min($invItem->{amount}, $invAmounts{$name} - $control->{keep});
						$invAmounts{$name} -= $obj{amount};
						push @addItems, \%obj;
						debug "Scheduling $invItem->{name} ($invItem->{binID}) x $obj{amount} for adding to cart\n", "ai_autoCart";
					}
				}
				cartAdd(\@addItems);
			}

			for my $cartItem (@{$char->cart}) {
				my $control = items_control($cartItem->{name}, $cartItem->{nameID});
				next unless ($control->{cart_get});

				my $name = lc $cartItem->{name};
				$invAmounts{$name} = $char->inventory->sumByName($name) unless exists $invAmounts{$name};
				my $amount = $control->{keep} - $invAmounts{$name};
				if ($amount > $cartItem->{amount}) {
					$amount = $cartItem->{amount};
				}
				if ($amount > 0) {
					my %obj;
					$obj{index} = $cartItem->{binID};
					$obj{amount} = $amount;
					push @getItems, \%obj;
					$invAmounts{$name} += $amount;
					debug "Scheduling $cartItem->{name} ($cartItem->{ID}) x $obj{amount} for getting from cart\n", "ai_autoCart";
				}
			}
			cartGet(\@getItems);
			$AI::Timeouts::autoCart = time;
		}
	}
}

##### LOCKMAP #####
sub processLockMap {
	if (AI::isIdle() && $config{'lockMap'}
		&& !$ai_v{'sitAuto_forcedBySitCommand'}
		&& ($field->baseName ne $config{'lockMap'}
			|| ($config{'lockMap_x'} && ($char->{pos_to}{x} < $config{'lockMap_x'} - $config{'lockMap_randX'} || $char->{pos_to}{x} > $config{'lockMap_x'} + $config{'lockMap_randX'}))
			|| ($config{'lockMap_y'} && ($char->{pos_to}{y} < $config{'lockMap_y'} - $config{'lockMap_randY'} || $char->{pos_to}{y} > $config{'lockMap_y'} + $config{'lockMap_randY'}))
	)) {

		unless ($maps_lut{$config{'lockMap'}.'.rsw'}) {
			error TF("Invalid map specified for lockMap - map %s doesn't exist\n", $config{'lockMap'});
			$config{'lockMap'} = '';
		} else {
			my %args;
			Plugins::callHook('AI/lockMap', \%args);
			unless ($args{'return'}) {
				my $failed = $ai_v{lockMap_routeFailed};
				return if $failed && $failed->{map} eq $field->baseName && $failed->{lockMap} eq $config{lockMap}
					&& !timeOut($failed->{time}, $timeout{ai_lockMap_retry}{timeout} || 10);
				my ($cell, $i);
				if ($config{'lockMap_x'} || $config{'lockMap_y'}) {
					eval {
						my $lockField = new Field(name => $config{'lockMap'}, loadWeightMap => 0);
						$cell = get_lockMap_cell($lockField);
					};
					if (caught('FileNotFoundException') || !defined $cell) {
						error T("Invalid coordinates specified for lockMap, coordinates are unwalkable\n");
						$config{'lockMap'} = '';
						return;
					}
				}
				my $attackAuto = getAttackAutoModeForContext('routeToLock');
				my $attackOnRoute = (!defined $attackAuto || $attackAuto < 0) ? 0 : ($attackAuto >= 2 ? 2 : 1);
				if (defined $cell->{x} || defined $cell->{y}) {
					message TF("Calculating lockMap route to: %s(%s): %s, %s\n", $maps_lut{$config{'lockMap'}.'.rsw'}, $config{'lockMap'}, $cell->{x}, $cell->{y}), "route";
				} else {
					message TF("Calculating lockMap route to: %s(%s)\n", $maps_lut{$config{'lockMap'}.'.rsw'}, $config{'lockMap'}), "route";
				}
				ai_route(
					$config{'lockMap'},
					$cell->{x},
					$cell->{y},
					attackOnRoute => $attackOnRoute,
					isToLockMap => 1
				);
			}
		}
	}
}

sub processRescueSlave {
	if (
		(AI::isIdle() || (AI::is('route')))
		&& $char->{slaves}
	) {
		my $slave = AI::SlaveManager::mustRescue();
		if (defined $slave) {
			AI::dequeue() while (AI::is(qw/move route mapRoute/));
			ai_route(
				$field->baseName,
				$slave->{pos_to}{x},
				$slave->{pos_to}{y},
				distFromGoal => ($config{$slave->{configPrefix}.'followDistanceMin'} || 3),
				attackOnRoute => 1,
				noSitAuto => 1,
				isSlaveRescue => 1
			);
			warning TF("%s got lost during randomWalk (distance: %d) - Rescuing it.\n", $slave, $slave->blockDistance_master), 'slave';
			return;
		}
	}
}

# route_randomWalk_stopDuringSlaveAttack
sub processRandomWalk_stopDuringSlaveAttack {
	if (AI::is('route')
		&& $char->{slaves}
		&& !AI::SlaveManager::isIdle()
	){
		my $slave = AI::SlaveManager::mustStopForAttack();
		if (defined $slave) {
			message TF("%s started attacking during randomWalk - Stoping movement for it.\n", $slave), 'slave';
			# TODO: Since meetingposition takes into account the movement of the character
			# we shoudl probably not stop it, just not send new move commands after the current one
			$char->sendAttackStop;
			# TODO: This should probably just pause route instead of dequeuing it
			AI::dequeue() while (AI::is(qw/move route mapRoute/));
		}
	}
}

sub processMoveNearSlave {
	if (
		AI::isIdle()
		&& $char->{slaves}
		&& !AI::SlaveManager::isIdle()
	) {

		my $slave = AI::SlaveManager::mustMoveNear();
		if (defined $slave) {
			ai_route(
				$field->baseName,
				$slave->{pos_to}{x},
				$slave->{pos_to}{y},
				distFromGoal => ($config{$slave->{configPrefix}.'moveNearWhenIdle_minDistance'} || 4),
				attackOnRoute => 1,
				noSitAuto => 1,
				isMoveNearSlave => 1
			);
			message TF("%s moved too far - Moving near it.\n", $slave), 'slave';
		}
	}
}

##### RANDOM WALK #####
sub processRandomWalk {
	if (AI::isIdle() && (AI::SlaveManager::isIdle()) && $config{route_randomWalk} && !$ai_v{sitAuto_forcedBySitCommand}
		&& (!$field->isCity || $config{route_randomWalk_inTown})
		&& (!$config{route_randomWalk_inLockOnly} || ($config{'lockMap'} && $field->baseName eq $config{'lockMap'}))
		&& length($field->{rawMap})
		){
		if ($char->{pos}{x} == $config{'lockMap_x'} && !($config{'lockMap_randX'} > 0) && ($char->{pos}{y} == $config{'lockMap_y'} && !($config{'lockMap_randY'} >0))) {
			error T("Coordinate lockmap is used; randomWalk disabled\n");
			$config{'route_randomWalk'} = 0;
			return;
		}

		my %plugin_args;
		$plugin_args{return} = 0;
		Plugins::callHook('ai_processRandomWalk' => \%plugin_args);
		return if ($plugin_args{return});

		require Task::Route;
		my $cell;
		for (1..($config{route_randomWalk_maxTries} || 10)) {
			$cell = get_lockMap_cell();
			last if !defined $cell || $config{route_randomWalk} != 2 || Task::Route->getRoute(undef, $field, $char->{pos_to}, $cell, 0);
		}

		if (!defined $cell) {
			error T("Invalid coordinates specified for randomWalk (coordinates are unwalkable); randomWalk disabled\n");
			$config{'route_randomWalk'} = 0;
		} else {
			my $attackAuto = getAttackAutoMode();
			my $attackOnRoute = (!defined $attackAuto || $attackAuto < 0) ? 0 : ($attackAuto >= 2 ? 2 : 1);
			message TF("Calculating random route to: %s: %s, %s\n", $field->descString(), $cell->{x}, $cell->{y}), "route";
			ai_route(
				$field->baseName,
				$cell->{x},
				$cell->{y},
				maxRouteTime => $config{route_randomWalk_maxRouteTime},
				attackOnRoute => $attackOnRoute,
				noMapRoute => ($config{route_randomWalk} == 2 ? 1 : 0),
				isRandomWalk => 1
			);
		}
	}
}

##### FOLLOW #####
sub follow_route_needs_reset {
	my ($args, $master_pos_to, $master_time_move, $master_map) = @_;
	return 0 unless $args;

	my $has_coords = ($master_pos_to && defined $master_pos_to->{x} && defined $master_pos_to->{y}) ? 1 : 0;
	my $had_coords = ($args->{masterLastMovePosTo} && defined $args->{masterLastMovePosTo}{x} && defined $args->{masterLastMovePosTo}{y}) ? 1 : 0;

	if (defined $master_map && $master_map ne '' && defined $args->{masterLastMap} && $args->{masterLastMap} ne '' && $args->{masterLastMap} ne $master_map) {
		return 1;
	}

	if ($has_coords != $had_coords) {
		return 1;
	}

	if ($has_coords && (
		$args->{masterLastMovePosTo}{x} != $master_pos_to->{x}
		|| $args->{masterLastMovePosTo}{y} != $master_pos_to->{y}
	)) {
		return 1;
	}

	$args->{masterLastMap} = $master_map if defined $master_map && $master_map ne '';
	if ($has_coords) {
		$args->{masterLastMovePosTo} = { %{$master_pos_to} };
	} else {
		delete $args->{masterLastMovePosTo};
	}
	if (defined $master_time_move && $master_time_move ne '') {
		$args->{masterLastMoveTime} = $master_time_move;
	} else {
		delete $args->{masterLastMoveTime};
	}

	return 0;
}

sub start_follow {
	my ($args, %opts) = @_;
	return unless $args && $char && $char->{pos_to};

	my $master_pos_to = $opts{pos_to};
	my $master_time_move = $opts{time_move};
	my $route_map = $opts{route_map} || $field->baseName;
	my $master_map = $opts{master_map} || $route_map;
	my $allow_direct_move = $opts{allow_direct_move} ? 1 : 0;
	my %route_args = $opts{route_args} ? %{$opts{route_args}} : ();

	my $has_coords = ($master_pos_to && defined $master_pos_to->{x} && defined $master_pos_to->{y}) ? 1 : 0;
	return unless ($has_coords || $route_map ne $field->baseName);

	$args->{move_timeout} = time;
	$args->{masterLastMap} = $master_map if defined $master_map && $master_map ne '';
	if ($has_coords) {
		$args->{masterLastMovePosTo} = { %{$master_pos_to} };
	} else {
		delete $args->{masterLastMovePosTo};
	}
	if (defined $master_time_move && $master_time_move ne '') {
		$args->{masterLastMoveTime} = $master_time_move;
	} else {
		delete $args->{masterLastMoveTime};
	}

	my $must_route = !$allow_direct_move
		|| !$has_coords
		|| $route_map ne $field->baseName
		|| !$field->canMove($char->{pos_to}, $master_pos_to);

	if ($must_route) {
		ai_route(
			$route_map,
			($has_coords ? $master_pos_to->{x} : ''),
			($has_coords ? $master_pos_to->{y} : ''),
			%route_args
		);
		return 1;
	}

	my $move_to = $master_pos_to;
	if ($route_args{distFromGoal}) {
		my ($stop) = grep { blockDistance($_, $master_pos_to) <= $route_args{distFromGoal} } @{get_solution($field, $char->{pos_to}, $master_pos_to)};
		$move_to = $stop if $stop;
	}
	return 1 if ($move_to->{x} == $char->{pos_to}{x} && $move_to->{y} == $char->{pos_to}{y});

	$char->move(@{$move_to}{qw(x y)});
	if (AI::action() eq 'move' && AI::args()) {
		AI::args()->{isFollow} = 1;
		AI::args()->{masterLastMap} = $master_map if defined $master_map && $master_map ne '';
		if ($has_coords) {
			AI::args()->{masterLastMovePosTo} = { %{$master_pos_to} };
		}
		if (defined $master_time_move && $master_time_move ne '') {
			AI::args()->{masterLastMoveTime} = $master_time_move;
		}
	}
	return 1;
}

sub reset_follow {
	my ($args, %opts) = @_;
	return unless $args;

	debug($opts{debug_message} || "Master has moved since we started the follow movement - Adjusting follow\n", 'follow');
	while ((AI::action() eq 'move' || AI::action() eq 'route') && AI::args() && AI::args()->{isFollow}) {
		AI::dequeue();
	}

	delete $args->{move_timeout};
	return start_follow($args, %opts);
}

sub processFollow {
	# FIXME: Should use actors list to determine who and where is the master
	# TODO: follow should be a 'mode' rather then a sequence, hence all
	# var/flag about follow should be moved to %ai_v

	my %plugin_args;
	$plugin_args{return} = 0;
	Plugins::callHook('processFollow' => \%plugin_args);
	return if ($plugin_args{return});

	if (!$config{follow}) {
		AI::clear("follow") if (AI::findAction("follow") ne undef); # if follow is disabled and there's still "follow" in AI queue, remove it
		return;
	}

	my $follow_action;
	if ((AI::action() eq 'move' || AI::action() eq 'route') && AI::args() && AI::args()->{isFollow}) {
		$follow_action = AI::action();
	}
	
	return unless (
		(AI::isIdle() || (AI::is('route') && AI::args()->{isRandomWalk})) ||
		(AI::action() eq "follow") ||
		$follow_action
	);
	
	# stop follow when talking with NPC
	if (AI::action() eq 'route' && defined(AI::args(0)->getSubtask())) {
		my $rrr = AI::args(0)->getSubtask();
		return if ($rrr->getName() eq 'TalkNPC');
	}
	if ($config{'sitAuto_follow'} && (percent_hp($char) < $config{'sitAuto_hp_lower'} || percent_sp($char) < $config{'sitAuto_sp_lower'}) && $field->isCity) {
	my $action = AI::action();
		if ($action eq "sitting" && !$char->{sitting} && ($char->{skills}{NV_BASIC}{lv} >= 3 || $char->{skills}{SU_BASIC_SKILL}{lv} == 1)){
			sit();
		}
		return;
	}

	my $followIndex;
	if (($followIndex = AI::findAction("follow")) eq "") {
		# ai_follow will determine if the Target is 'follow-able'
		return if (!ai_follow($config{followTarget}));
		$followIndex = AI::findAction("follow");
	}
	my $args = AI::args($followIndex);

	# if we are not following now but master is in the screen...
	if (!defined $args->{'ID'}) {
		for my Actor::Player $player (@$playersList) {
			if (($player->name eq $config{followTarget}) && !$player->{'dead'}) {
				$args->{'ID'} = $player->{ID};
				$args->{'following'} = 1;
				$args->{'name'} = $player->name;
				AI::clear(qw/move route/);
 				message TF("Found my master - %s\n", $player->name), "follow";
				last;
			}
		}
	} elsif (!$args->{'following'} && $players{$args->{'ID'}} && %{$players{$args->{'ID'}}} && !${$players{$args->{'ID'}}}{'dead'} && ($players{$args->{'ID'}}->name eq $config{followTarget})) {
		$args->{'following'} = 1;
		delete $args->{'ai_follow_lost'};
		AI::clear(qw/move route/);
 		message TF("Found my master!\n"), "follow"
	}

	# if we are not doing anything else now...
	if (AI::action() eq "follow") {
		if (AI::args()->{'suspended'}) {
			if (AI::args()->{'ai_follow_lost'}) {
				AI::args()->{'ai_follow_lost_end'}{'time'} += time - AI::args()->{'suspended'};
			}
			delete AI::args()->{'suspended'};
		}

		# if we are not doing anything else now...
		if (!$args->{ai_follow_lost}) {
			my $ID = $args->{ID};
			my $player = $players{$ID};

			if ($args->{following} && $player->{pos_to}) {
				my $dist = blockDistance($char->{pos_to}, $player->{pos_to});
				if ($dist > $config{followDistanceMax} && timeOut($args->{move_timeout}, 0.5)) {
					start_follow(
						$args,
						pos_to => $player->{pos_to},
						time_move => $player->{time_move},
						master_map => $field->baseName,
						route_map => $field->baseName,
						allow_direct_move => 1,
						route_args => {
							attackOnRoute => 1,
							isFollow => 1,
							distFromGoal => $config{followDistanceMin}
						}
					);
				}
			}

			if ($args->{following} && $player && %{$player}) {
				if ($config{'followSitAuto'} && $players{$args->{'ID'}}{'sitting'} == 1 && $chars[$config{'char'}]{'sitting'} == 0) {
					sit();
				}

				my $dx = $args->{'last_pos_to'}{'x'} - $players{$args->{'ID'}}{'pos_to'}{'x'};
				my $dy = $args->{'last_pos_to'}{'y'} - $players{$args->{'ID'}}{'pos_to'}{'y'};
				$args->{'last_pos_to'}{'x'} = $players{$args->{'ID'}}{'pos_to'}{'x'};
				$args->{'last_pos_to'}{'y'} = $players{$args->{'ID'}}{'pos_to'}{'y'};
				if ($dx != 0 || $dy != 0) {
					lookAtPosition($players{$args->{'ID'}}{'pos_to'}) if ($config{'followFaceDirection'});
				}
			}
		}
	} elsif ($follow_action && !$args->{ai_follow_lost}) {
		my $ID = $args->{ID};
		my $player = $players{$ID};
		if (
			$args->{following} &&
			$player &&
			%{$player} &&
			$player->{pos_to}
		) {
			if (follow_route_needs_reset($args, $player->{pos_to}, $player->{time_move}, $field->baseName)) {
				reset_follow(
					$args,
					pos_to => $player->{pos_to},
					time_move => $player->{time_move},
					master_map => $field->baseName,
					route_map => $field->baseName,
					allow_direct_move => 1,
					route_args => {
						attackOnRoute => 1,
						isFollow => 1,
						distFromGoal => $config{followDistanceMin}
					},
					debug_message => "Master $player moved since we started the follow movement - Adjusting follow\n"
				);
			}
		}
	}

	if (AI::action() eq "follow" && $args->{'following'} && (
		( $players{$args->{'ID'}} && $players{$args->{'ID'}}{'dead'} ) || (
			( !$players{$args->{'ID'}} || !%{$players{$args->{'ID'}}} )
			&& $players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'dead'}
		)
	)) {
 		message T("Master died. I'll wait here.\n"), "party";
		delete $args->{'following'};
	} elsif ($args->{'following'} && ( !$players{$args->{'ID'}} || !%{$players{$args->{'ID'}}} )) {
 		message T("I lost my master\n"), "follow";
		if ($config{'followBot'}) {
 			message T("Trying to get him back\n"), "follow";
			sendMessage($messageSender, "pm", "move $chars[$config{'char'}]{'pos_to'}{'x'} $chars[$config{'char'}]{'pos_to'}{'y'}", $config{followTarget});
		}

		delete $args->{'following'};

		if ($players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'disconnected'}) {
 			message T("My master disconnected\n"), "follow";

		} elsif ($players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'teleported'}) {
			delete $args->{'ai_follow_lost_warped'};
			delete $ai_v{'temp'}{'warp_pos'};

			# Check to see if the player went through a warp portal and follow him through it.
			my $pos = calcPosition($players_old{$args->{'ID'}});
			my $oldPos = $players_old{$args->{'ID'}}->{pos};
			my (@blocks, $found);
			my %vec;

			debug "Last time i saw, master was moving from ($oldPos->{x}, $oldPos->{y}) to ($pos->{x}, $pos->{y})\n", "follow";

			# We must check the ground about 9x9 area of where we last saw our master. That's the only way
			# to ensure he walked through a warp portal. The range is because of lag in some situations.
			@blocks = calcRectArea2($pos->{x}, $pos->{y}, 4, 0);
			foreach (@blocks) {
				next unless (whenGroundStatus($_, "Warp Portal"));
				# We must certify that our master was walking towards that portal.
				getVector(\%vec, $_, $oldPos);
				next unless (checkMovementDirection($oldPos, \%vec, $_, 15));
				$found = $_;
				last;
			}

			if ($found) {
				%{$ai_v{'temp'}{'warp_pos'}} = %{$found};
				$args->{'ai_follow_lost_warped'} = 1;
				$args->{'ai_follow_lost'} = 1;
				$args->{'ai_follow_lost_end'}{'timeout'} = $timeout{'ai_follow_lost_end'}{'timeout'};
				$args->{'ai_follow_lost_end'}{'time'} = time;
				$args->{'ai_follow_lost_vec'} = {};
				getVector($args->{'ai_follow_lost_vec'}, $players_old{$args->{'ID'}}{'pos_to'}, $chars[$config{'char'}]{'pos_to'});

			} else {
 				message T("My master teleported\n"), "follow", 1;
			}

		} elsif ($players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'disappeared'}) {
 			message T("Trying to find lost master\n"), "follow", 1;

			delete $args->{'ai_follow_lost_char_last_pos'};
			delete $args->{'follow_lost_portal_tried'};
			$args->{'ai_follow_lost'} = 1;
			$args->{'ai_follow_lost_end'}{'timeout'} = $timeout{'ai_follow_lost_end'}{'timeout'};
			$args->{'ai_follow_lost_end'}{'time'} = time;
			$args->{'ai_follow_lost_vec'} = {};
			getVector($args->{'ai_follow_lost_vec'}, $players_old{$args->{'ID'}}{'pos_to'}, $chars[$config{'char'}]{'pos_to'});

			#check if player went through portal
			my $first = 1;
			my $foundID;
			my $smallDist;
			foreach (@portalsID) {
				next if (!defined $_);
				$ai_v{'temp'}{'dist'} = blockDistance($players_old{$args->{'ID'}}{'pos_to'}, $portals{$_}{'pos'});
				if ($ai_v{'temp'}{'dist'} <= 7 && ($first || $ai_v{'temp'}{'dist'} < $smallDist)) {
					$smallDist = $ai_v{'temp'}{'dist'};
					$foundID = $_;
					undef $first;
				}
			}
			$args->{'follow_lost_portalID'} = $foundID;
		} else {
 			message T("Don't know what happened to Master\n"), "follow", 1;
		}
	}

	##### FOLLOW-LOST #####

	if (AI::action() eq "follow" && $args->{'ai_follow_lost'}) {
		if ($args->{'ai_follow_lost_char_last_pos'}{'x'} == $chars[$config{'char'}]{'pos_to'}{'x'} && $args->{'ai_follow_lost_char_last_pos'}{'y'} == $chars[$config{'char'}]{'pos_to'}{'y'}) {
			$args->{'lost_stuck'}++;
		} else {
			delete $args->{'lost_stuck'};
		}
		%{AI::args()->{'ai_follow_lost_char_last_pos'}} = %{$chars[$config{'char'}]{'pos_to'}};

		if (timeOut($args->{'ai_follow_lost_end'})) {
			delete $args->{'ai_follow_lost'};
 			message T("Couldn't find master, giving up\n"), "follow";

		} elsif ($players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'disconnected'}) {
			delete AI::args()->{'ai_follow_lost'};
 			message T("My master disconnected\n"), "follow";

		} elsif ($args->{'ai_follow_lost_warped'} && $ai_v{'temp'}{'warp_pos'} && %{$ai_v{'temp'}{'warp_pos'}}) {
			my $pos = $ai_v{'temp'}{'warp_pos'};

			if (!$field->canMove($char->{pos_to}, $pos)) {
				ai_route(
					$field->baseName, $pos->{x}, $pos->{y},
					attackOnRoute => 0,
					isFollow => 1
				); #distFromGoal => 0);
			} else {
				my (%vec, %pos_to);
				my $dist = distance($char->{pos_to}, $pos);

				stand() if ($char->{sitting});
				getVector(\%vec, $pos, $char->{pos_to});
				moveAlongVector(\%pos_to, $char->{pos_to}, \%vec, $dist);
				$char->move(@pos_to{qw(x y)});
				$pos->{x} = int $pos_to{x};
				$pos->{y} = int $pos_to{y};

			}
			delete $args->{'ai_follow_lost_warped'};
			delete $ai_v{'temp'}{'warp_pos'};

 			message TF("My master warped at (%s, %s) - moving to warp point\n", $pos->{x}, $pos->{y}), "follow";

		} elsif ($players_old{$args->{'ID'}} && $players_old{$args->{'ID'}}{'teleported'}) {
			delete AI::args()->{'ai_follow_lost'};
 			message T("My master teleported\n"), "follow";

		} elsif ($args->{'lost_stuck'}) {
			if ($args->{'follow_lost_portalID'} eq "") {
				moveAlongVector($ai_v{'temp'}{'pos'}, $chars[$config{'char'}]{'pos_to'}, $args->{'ai_follow_lost_vec'}, $config{'followLostStep'} / ($args->{'lost_stuck'} + 1));
				$char->move(@{$ai_v{temp}{pos}}{qw(x y)});
			}
		} else {
			my $portalID = $args->{follow_lost_portalID};
			if ($args->{'follow_lost_portalID'} ne "" && $portalID) {
				if ($portals{$portalID} && !$args->{'follow_lost_portal_tried'}) {
					$args->{'follow_lost_portal_tried'} = 1;
					%{$ai_v{'temp'}{'pos'}} = %{$portals{$args->{'follow_lost_portalID'}}{'pos'}};
					ai_route(
						$field->baseName, $ai_v{'temp'}{'pos'}{'x'}, $ai_v{'temp'}{'pos'}{'y'},
						attackOnRoute => 1,
						isFollow => 1
					);
				}
			} else {
				moveAlongVector($ai_v{'temp'}{'pos'}, $chars[$config{'char'}]{'pos_to'}, $args->{'ai_follow_lost_vec'}, $config{'followLostStep'});
				$char->move(@{$ai_v{temp}{pos}}{qw(x y)});
			}
		}
	}

	# Use party information to find master
	if (!exists $args->{following} && !exists $args->{ai_follow_lost}) {
		ai_partyfollow();
	}

	Plugins::callHook('ai_follow', $args);
}

##### SITAUTO-IDLE #####
sub processSitAutoIdle {
	if ($config{sitAuto_idle}) {
		if (!AI::isIdle()) {
			$timeout{ai_sit_idle}{time} = time;
		}

		if (($char->{skills}{NV_BASIC}{lv} >= 3 || $char->{skills}{SU_BASIC_SKILL}{lv} == 1) && !$char->{sitting} && timeOut($timeout{ai_sit_idle})
		 && (!$config{shopAuto_open} || timeOut($timeout{ai_shop})) ) {
			sit();
		}
	}
}

##### SIT AUTO #####
sub processSitAuto {
	my $weight = percent_weight($char);
	my $action = AI::action();
	my $lower_ok = (percent_hp($char) >= $config{'sitAuto_hp_lower'} && percent_sp($char) >= $config{'sitAuto_sp_lower'});
	my $upper_ok = (percent_hp($char) >= $config{'sitAuto_hp_upper'} && percent_sp($char) >= $config{'sitAuto_sp_upper'});

	if ($ai_v{'sitAuto_forceStop'} && $lower_ok) {
		$ai_v{'sitAuto_forceStop'} = 0;
	}

	# Sit if we're not already sitting
	if ($action eq "sitAuto" && !$char->{sitting} && ($char->{skills}{NV_BASIC}{lv} >= 3 || $char->{skills}{SU_BASIC_SKILL}{lv} == 1) &&
	    !ai_getAggressives() && ($weight < 50 || $config{'sitAuto_over_50'})) {
		debug "sitAuto - sit\n", "sitAuto";
		sit();

	} elsif ($action eq "sitAuto" && $ai_v{'sitAuto_forceStop'}) {
		AI::dequeue();
		stand() if (!AI::isIdle() && !AI::is(qw(follow sitting clientSuspend)) && !$config{'sitAuto_idle'} && $char->{sitting});

	# Stand if our HP is high enough
	} elsif ($action eq "sitAuto" && $upper_ok) {
		if ($timeout{ai_safe_stand_up}{timeout} && !isSafe()) {
			if (!$timeout{ai_safe_stand_up}{passed}
			  || ($timeout{ai_safe_stand_up}{passed} && timeOut($timeout{ai_safe_stand_up}{time}, $timeout{ai_safe_stand_up}{timeout} + 1))
			) {
				$timeout{ai_safe_stand_up}{time} = time;
				$timeout{ai_safe_stand_up}{passed} = 1;
				return;
			} elsif ($timeout{ai_safe_stand_up}{passed} && !timeOut($timeout{ai_safe_stand_up})) {
				return;
			} elsif ($timeout{ai_safe_stand_up}{passed} && timeOut($timeout{ai_safe_stand_up})) {
				$timeout{ai_safe_stand_up}{time} = 0;
				$timeout{ai_safe_stand_up}{passed} = 0;
			}
		}
		AI::dequeue();
		debug "HP is now > $config{sitAuto_hp_upper}\n", "sitAuto";
		stand() if (!AI::isIdle() && !AI::is(qw(follow sitting clientSuspend)) && !$config{'sitAuto_idle'} && $char->{sitting});

	} elsif (!$ai_v{'sitAuto_forceStop'} && ($weight < 50 || $config{'sitAuto_over_50'}) && AI::action() ne "sitAuto" && ($char->{skills}{NV_BASIC}{lv} >= 3 || $char->{skills}{SU_BASIC_SKILL}{lv} == 1)) {
		if ($action eq "" || $action eq "follow"
		|| ($action eq "route" && !AI::args()->{noSitAuto})
		|| ($action eq "mapRoute" && !AI::args()->{noSitAuto})
		) {
			if (!AI::inQueue("attack") && !ai_getAggressives()
			&& !AI::inQueue("sitAuto")  # do not queue sitAuto if there is an existing sitAuto sequence
			&& (percent_hp($char) < $config{'sitAuto_hp_lower'} || percent_sp($char) < $config{'sitAuto_sp_lower'})) {
				AI::queue("sitAuto");
				debug "Auto-sitting\n", "sitAuto";
			}
		}
	}
}

##### AUTO-COMMAND USE #####
sub processAutoCommandUse {
	if (AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto take items_gather items_take attack skill_use))) {
		my $i = 0;
		while (exists $config{"doCommand_$i"}) {
			if ($config{"doCommand_$i"} && checkSelfCondition("doCommand_$i")) {
				Commands::run($config{"doCommand_$i"});
				$ai_v{"doCommand_$i"."_time"} = time;
				my $cmd_prefix = $config{"doCommand_$i"};
				debug qq~Auto-Command use: $cmd_prefix\n~, "ai";
				last;
			}
			$i++;
		}
	}
}

##### AUTO-ITEM USE #####
sub processAutoItemUse {
	if ((AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto take items_gather items_take attack skill_use)))
	  && timeOut($timeout{ai_item_use_auto})) {
		my $i = 0;
		while (exists $config{"useSelf_item_$i"}) {
			if ($config{"useSelf_item_${i}_timeout"} eq "") {$config{"useSelf_item_${i}_timeout"} = 0;}
			if ($config{"useSelf_item_$i"} && checkSelfCondition("useSelf_item_$i")) {
				my $item = $char->inventory->getByNameList($config{"useSelf_item_$i"});
				if ($item) {
					$messageSender->sendItemUse($item->{ID}, $accountID);
					$ai_v{"useSelf_item_$i"."_time"} = time;
					$timeout{ai_item_use_auto}{time} = time;
					debug qq~Auto-item use: $item->{name}\n~, "ai";
					last;
				} elsif ($config{"useSelf_item_${i}_dcOnEmpty"} && $char->inventory->isReady()) {
					error TF("Disconnecting on empty %s!\n", $config{"useSelf_item_$i"});
					chatLog("k", TF("Disconnecting on empty %s!\n", $config{"useSelf_item_$i"}));
					quit();
				}
			}
			$i++;
		}
	}
}

##### AUTO-SKILL USE #####
sub processAutoSkillUse {
	my ($slave) = @_;
	# Slave and player checks use independent clocks; zero means no throttling.
	if (($timeout{ai_selfSkill_check}{timeout} // 0) > 0) {
		my $check = $slave ? ($slave->{ai_selfSkill_check} ||= {}) : $timeout{ai_selfSkill_check};
		$check->{timeout} = $timeout{ai_selfSkill_check}{timeout} if $slave;
		return unless timeOut($check);
		$check->{time} = time;
	}
	return if ($char->{muted});
	if (!$slave) {
		my $routeIndex = AI::findAction("route");
		return if (defined $routeIndex && AI::args($routeIndex)->getSubtask && AI::args($routeIndex)->getSubtask->isa('Task::TalkNPC'));
	}
	if ($slave ? ($slave->isIdle() || $slave->is(qw(route move follow attack))) : (AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto take items_gather items_take attack teleport)) || (AI::action() eq "skill_use" && AI::args()->{tag} eq "attackSkill"))) {
		my %self_skill;
		for (my $i = 0; exists $config{"useSelf_skill_$i"}; $i++) {
			next unless $config{"useSelf_skill_$i"};
			my $skill = Skill->new(auto => $config{"useSelf_skill_$i"});
			next unless ($slave || $char)->checkSkillOwnership($skill);
			if (checkSelfCondition("useSelf_skill_$i", $slave ? $slave->{slave_AI} : undef)) {
				$ai_v{"useSelf_skill_$i"."_time"} = time;
				$self_skill{skillObject} = $skill;
				$self_skill{ID} = $self_skill{skillObject}->getHandle();
				$self_skill{owner} = $self_skill{skillObject}->getOwner();
				unless ($self_skill{ID}) {
					# we will never get here, if the skill doesn't exist then checkSelfCondition will return false already for $char->getSkillLevel($skill)
					error "Unknown skill name '".$config{"useSelf_skill_$i"}."' in useSelf_skill_$i\n";
					configModify("useSelf_skill_${i}_disabled", 1);
					next;
				}
				$self_skill{lvl} = $config{"useSelf_skill_$i"."_lvl"} || ($slave || $char)->getSkillLevel($self_skill{skillObject});
				$self_skill{maxCastTime} = $config{"useSelf_skill_$i"."_maxCastTime"};
				$self_skill{minCastTime} = $config{"useSelf_skill_$i"."_minCastTime"};
				$self_skill{prefix} = "useSelf_skill_$i";
				last;
			}
		}
		if ($config{useSelf_skill_smartHeal} && $self_skill{ID} eq "AL_HEAL" && !$config{$self_skill{prefix}."_noSmartHeal"}) {
			my $smartHeal_lv = 1;
			my $hp_diff = $char->{hp_max} - $char->{hp};
			my $meditatioBonus = 0;
			$meditatioBonus = $char->{skills}{HP_MEDITATIO}{lv} * 2 if ($char->{skills}{HP_MEDITATIO});
			for (my $i = 1; $i <= $char->{skills}{$self_skill{ID}}{lv}; $i++) {
				my ($sp_req, $amount);

				$smartHeal_lv = $i;
				$sp_req = 10 + ($i * 3);
				if ($config{useSelf_skill_smartHeal} == 2) {
					$amount = (int(($char->{lv} + $char->{int} + $char->{'int_bonus'}) / 5) * 30) * ($i / 10) * (100 + $meditatioBonus) / 100 + ($char->{'attack_magic_min'});
				} else {
					$amount = (int(($char->{lv} + $char->{int}) / 8) * (4 + $i * 8)) * (100 + $meditatioBonus) / 100;
				}
				if ($char->{sp} < $sp_req) {
					$smartHeal_lv--;
					last;
				}
				last if ($amount >= $hp_diff);
			}
			$self_skill{lvl} = $smartHeal_lv;
		}
		if ($config{$self_skill{prefix}."_smartEncore"} &&
			$char->{encoreSkill} &&
			$char->{encoreSkill}->getHandle() eq $self_skill{ID}) {
			# Use Encore skill instead if applicable
			$self_skill{ID} = 'BD_ENCORE';
			$self_skill{skillObject} = Skill->new(auto => 'BD_ENCORE');
			$self_skill{owner} = $self_skill{skillObject}->getOwner();
			$self_skill{lvl} = $char->getSkillLevel($self_skill{skillObject});
		}
		if ($self_skill{ID}) {
			debug qq~Auto-skill on self: $config{$self_skill{prefix}} (lvl $self_skill{lvl})\n~, "ai";
			ai_skillUse2($self_skill{skillObject}, $self_skill{lvl}, $self_skill{maxCastTime}, $self_skill{minCastTime}, $self_skill{owner}, $self_skill{prefix});
		}
	}
}

##### PARTY-SKILL USE #####
sub processPartySkillUse {
	my ($slave) = @_;
	# Slave and player checks use independent clocks; zero means no throttling.
	if (($timeout{ai_partySkill_check}{timeout} // 0) > 0) {
		my $check = $slave ? ($slave->{ai_partySkill_check} ||= {}) : $timeout{ai_partySkill_check};
		$check->{timeout} = $timeout{ai_partySkill_check}{timeout} if $slave;
		return unless timeOut($check);
		$check->{time} = time;
	}
	return if ($char->{muted});
	if ($slave ? ($slave->isIdle() || $slave->is(qw(route move follow attack))) : (AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto take items_gather items_take attack move)))) {
		my $realMyPos = calcPosFromPathfinding($field, $slave || $char);
		my %party_skill;
		PARTYSKILL:
		for (my $i = 0; exists $config{"partySkill_$i"}; $i++) {
			next if (!$config{"partySkill_$i"});
			my $skill = Skill->new(auto => $config{"partySkill_$i"});
			next unless ($slave || $char)->checkSkillOwnership($skill);
			next unless checkSelfCondition("partySkill_$i", $slave ? $slave->{slave_AI} : undef);
			$party_skill{skillObject} = $skill;
			$party_skill{owner} = $party_skill{skillObject}->getOwner;

			foreach my $ID ($accountID, @slavesID, @playersID) {
				next if $ID eq '' || $ID eq $party_skill{owner}{ID};

				if ($ID eq $accountID) {
				} elsif ($slavesList->getByID($ID)) {
					next if ((!$char->{slaves} || !$char->{slaves}{$ID}) && !$config{"partySkill_$i"."_notPartyOnly"});
					next if (($char->{slaves}{$ID} ne $slavesList->getByID($ID)) && !$config{"partySkill_$i"."_notPartyOnly"});
				} elsif ($playersList->getByID($ID)) {
					unless ($config{"partySkill_$i"."_notPartyOnly"}) {
						next unless $char->{party}{joined} && $char->{party}{users}{$ID};
						# party member should be online, otherwise it's another character on the same account (not in party)
						next unless $char->{party}{users}{$ID} && $char->{party}{users}{$ID}{online};
					}
				}
				my $player = Actor::get($ID);
				next unless (UNIVERSAL::isa($player, 'Actor::You') || UNIVERSAL::isa($player, 'Actor::Player') || UNIVERSAL::isa($player, 'Actor::Slave'));
				next unless ( # target check
					!$config{"partySkill_$i"."_target"}
					|| existsInList($config{"partySkill_$i"."_target"}, $player->{name})
					|| $player->{ID} eq $char->{ID} && existsInList($config{"partySkill_$i"."_target"}, '@main')
					|| $char->has_homunculus && $player->{ID} eq $char->{homunculus}{ID} && existsInList($config{"partySkill_$i"."_target"}, '@homunculus')
					|| $char->has_mercenary && $player->{ID} eq $char->{mercenary}{ID} && existsInList($config{"partySkill_$i"."_target"}, '@mercenary')
				);
				my $party_skill_dist = $config{"partySkill_$i"."_dist"} || $config{partySkillDistance} || "0..8";
				if (defined($config{"partySkill_$i"."_dist"}) && defined($config{"partySkill_$i"."_maxDist"})) { $party_skill_dist = $config{"partySkill_$i"."_dist"} . ".." . $config{"partySkill_$i"."_maxDist"};}
				my $realActorPos = calcPosFromPathfinding($field, $player);
				my $distance = blockDistance($realMyPos, $realActorPos);
				unless ($party_skill{owner}{ID} eq $player->{ID} || inRange($distance, $party_skill_dist)) {
					my (undef, $max, $inclusive) = getRange($party_skill_dist);
					$max-- if defined($max) && !$inclusive;
					if ($config{"partySkill_${i}_moveToTarget"} && !$config{"partySkill_${i}_isSelfSkill"}
						&& $party_skill{owner}{ID} eq $char->{ID} && (AI::isIdle() || AI::is(qw(sitAuto follow)))
						&& defined($max) && $max >= 0 && $distance > $max
						&& timeOut($ai_v{"partySkill_${i}_move_time"}{$ID}, $timeout{ai_move_giveup}{timeout})
						&& checkPlayerCondition("partySkill_${i}_target", $ID)) {
						$ai_v{"partySkill_${i}_move_time"}{$ID} = time;
						ai_route($field->baseName, $realActorPos->{x}, $realActorPos->{y}, noMapRoute => 1, noSitAuto => 1, distFromGoal => $max);
						stand() if $char->{sitting};
						return;
					}
					next;
				}
				next unless (checkPlayerCondition("partySkill_$i"."_target", $ID));

				$party_skill{ID} = $party_skill{skillObject}->getHandle;
				$party_skill{lvl} = $config{"partySkill_$i"."_lvl"} || ($slave || $char)->getSkillLevel($party_skill{skillObject});
				$party_skill{target} = $player->{name};
				$party_skill{targetActor} = $player;
				$party_skill{x} = $realActorPos->{x};
				$party_skill{y} = $realActorPos->{y};
				$party_skill{targetID} = $ID;
				$party_skill{maxCastTime} = $config{"partySkill_$i"."_maxCastTime"};
				$party_skill{minCastTime} = $config{"partySkill_$i"."_minCastTime"};
				$party_skill{isSelfSkill} = $config{"partySkill_$i"."_isSelfSkill"};
				$party_skill{prefix} = "partySkill_$i";
				# This is used by setSkillUseTimer() to set
				# $ai_v{"partySkill_${i}_target_time"}{$targetID}
				# when the skill is actually cast
				$targetTimeout{$ID}{$party_skill{ID}} = $i;
				last PARTYSKILL;
			}
		}

		if ($config{useSelf_skill_smartHeal} && $party_skill{ID} eq "AL_HEAL" && !$config{$party_skill{prefix}."_noSmartHeal"}) {
			my $smartHeal_lv = 1;
			my $hp_diff;
			my $meditatioBonus = $char->{skills}{HP_MEDITATIO}{lv} * 2;
			my $isMercenary;

			if ($char->{party}{joined} && $char->{party}{users}{$party_skill{targetID}} && $char->{party}{users}{$party_skill{targetID}}{hp}) {
				$hp_diff = $char->{party}{users}{$party_skill{targetID}}{hp_max} - $char->{party}{users}{$party_skill{targetID}}{hp};

			} elsif ($char->has_mercenary && $party_skill{targetID} eq $char->{mercenary}{ID} && $char->{mercenary}{hp} && $char->{mercenary}{hp_max}) {
				$hp_diff = $char->{mercenary}{hp_max} - $char->{mercenary}{hp};
				$isMercenary = 1;

			} else {
				if ($players{$party_skill{targetID}}) {
					$hp_diff = -$players{$party_skill{targetID}}{deltaHp};
				}
			}
			for (my $i = 1; $i <= $char->{skills}{$party_skill{ID}}{lv}; $i++) {
				my ($sp_req, $amount);

				$smartHeal_lv = $i;
				$sp_req = 10 + ($i * 3);
				if ($config{useSelf_skill_smartHeal} == 2) {
					$amount = (int(($char->{lv} + $char->{int} + $char->{'int_bonus'}) / 5) * 30) * ($i / 10);
					$amount = int($amount / 2) if $isMercenary;
					$amount = $amount * (100 + $meditatioBonus) / 100 + $char->{'attack_magic_min'};
				} else {
					$amount = (int(($char->{lv} + $char->{int}) / 8) * (4 + $i * 8)) * (100 + $meditatioBonus) / 100;
					$amount = int($amount / 2) if $isMercenary;
				}
				if ($char->{sp} < $sp_req) {
					$smartHeal_lv--;
					last;
				}
				last if ($amount >= $hp_diff);
			}
			$party_skill{lvl} = $smartHeal_lv;
		}
		if (defined $party_skill{targetID}) {
			debug qq~Party Skill used ($party_skill{target}) Skills Used: $config{$party_skill{prefix}} (lvl $party_skill{lvl})\n~, "skill" if Log::debugEnabled("skill");
			ai_skillUse2(
				$party_skill{skillObject},
				$party_skill{lvl},
				$party_skill{maxCastTime},
				$party_skill{minCastTime},
				$party_skill{isSelfSkill} ? $party_skill{owner} : $party_skill{targetActor},
				$party_skill{prefix},
			);
		}
	}
}

##### MONSTER SKILL USE #####
sub processMonsterSkillUse {
	# Zero disables this optional scan interval and preserves stock scheduling.
	if (($timeout{ai_monsterSkill_check}{timeout} // 0) > 0) {
		return unless timeOut($timeout{ai_monsterSkill_check});
		$timeout{ai_monsterSkill_check}{time} = time;
	}
	return if ($char->{muted});
	if (AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto take items_gather items_take attack move))) {
		for (my $i = 0; exists $config{"monsterSkill_$i"}; $i++) {
			my $prefix = "monsterSkill_$i";
			next unless $config{$prefix};
			# monsterSkill can be used on any monster that we could
			# attackAuto
			for my $monster (@$monstersList) {
				my $monsterID = $monster->{ID};
				if (checkSelfCondition($prefix) && checkMonsterCondition("${prefix}_target", $monster)) {
					my $skill = new Skill(auto => $config{$prefix});

					next if $config{"${prefix}_maxUses"} && $monster->{skillUses}{$skill->getHandle()} >= $config{"${prefix}_maxUses"};
					next if $config{"${prefix}_target"} && !existsInList($config{"${prefix}_target"}, $monster->{name});

					my $lvl = $config{"${prefix}_lvl"} || $char->getSkillLevel($skill);
					my $maxCastTime = $config{"${prefix}_maxCastTime"};
					my $minCastTime = $config{"${prefix}_minCastTime"};
					message "Auto-monsterSkill on $monster->{name} ($monster->{binID}): ".$skill->getName()." (lvl $lvl)\n", "monsterSkill";
					# FIXME: $skill->getOwner (homun, merc) instead of $char?
					my $target = $config{"${prefix}_isSelfSkill"} ? $char : $monster;
					ai_skillUse2($skill, $lvl, $maxCastTime, $minCastTime, $target, $prefix);
					AI::args()->{usesMonsterID} = $monsterID if (AI::action() eq 'skill_use');
					$ai_v{$prefix . "_time"} = time;
					$ai_v{$prefix . "_target_time"}{$monsterID} = time;
					last;
				}
			}
		}
	}
}

##### AUTO-EQUIP #####
sub processAutoEquip {
	Benchmark::begin("ai_autoEquip") if DEBUG;
	if ((AI::isIdle() || AI::is(qw(route mapRoute follow sitAuto skill_use take items_gather items_take attack)))
	  && timeOut($timeout{ai_item_equip_auto}) && $char->inventory->isReady()) {

		my $ai_index_attack = AI::findAction("attack");

		my $monster;
		if (defined $ai_index_attack) {
			my $ID = AI::args($ai_index_attack)->{ID};
			$monster = $monsters{$ID};
		}

		my @skip_slots;
		if (AI::is('skill_use')) {
			my $args = AI::args();
			foreach my $slot (values %equipSlot_lut) {
				if (exists $config{"$args->{prefix}_equip_$slot"}) {
					push(@skip_slots, $slot);
				}
			}
		}

		# we will create a list of items to equip
		my %eq_list;

		for (my $i = 0; exists $config{"equipAuto_$i"}; $i++) {
			if ((!$config{"equipAuto_${i}_weight"} || $char->{percent_weight} >= $config{"equipAuto_$i" . "_weight"})
			 && (!$config{"equipAuto_${i}_whileSitting"} || ($config{"equipAuto_${i}_whileSitting"} && $char->{sitting}))
			 && (!$config{"equipAuto_${i}_target"} || (defined $monster && existsInList($config{"equipAuto_$i" . "_target"}, $monster->{name})))
			 && (!$monster || (defined $monster && checkMonsterCondition("equipAuto_${i}_target", $monster)))
			 && checkSelfCondition("equipAuto_$i")
			 && Actor::Item::scanConfigAndCheck("equipAuto_$i")
			) {
				foreach my $slot (values %equipSlot_lut) {
					next if (defined binFind(\@skip_slots, $slot));
					if (exists $config{"equipAuto_$i"."_$slot"} && defined $config{"equipAuto_$i"."_$slot"}) {
						debug "Equip $slot with ".$config{"equipAuto_$i"."_$slot"}."\n";
						$eq_list{$slot} = $config{"equipAuto_$i"."_$slot"} if (!$eq_list{$slot});
					}
				}
				$ai_v{"equipAuto_$i" . "_time"} = time;
			}
		}

		if (%eq_list) {
			debug "Auto-equipping items\n", "equipAuto";
			Actor::Item::bulkEquip(\%eq_list);
		}
		$timeout{ai_item_equip_auto}{time} = time;

	}
	Benchmark::end("ai_autoEquip") if DEBUG;
}

##### AUTO-ATTACK #####
sub processAutoAttack {
	return if (!$field);
	my $attackAuto = getAttackAutoMode();
	return if defined $attackAuto && $attackAuto == -1;

	# The auto-attack logic is as follows:
	# 1. Generate a list of monsters that we are allowed to attack.
	# 2. Pick the "best" monster out of that list, and attack it.

	Benchmark::begin("ai_autoAttack") if DEBUG;

	return if (AI::inQueue("attack"));
	
	if ((AI::isIdle() || AI::is(qw/route follow sitAuto take items_gather items_take/))
	     # Don't auto-attack monsters while taking loot, and itemsTake/GatherAuto >= 2
	  && !($config{'itemsTakeAuto'} >= 2 && AI::inQueue("take", "items_take"))
	  && !($config{'itemsGatherAuto'} >= 2 && AI::inQueue("take", "items_gather"))
	  && timeOut($timeout{ai_attack_auto})
	  && $ai_v{temp}{searchMonsters} >= $config{teleportAuto_search}
	  && (!$config{attackAuto_notInTown} || !$field->isCity)
	  && (!$config{attackAuto_notWhile_storageAuto} || !AI::inQueue("storageAuto"))
	  && (!$config{attackAuto_notWhile_buyAuto} || !AI::inQueue("buyAuto"))
	  && (!$config{attackAuto_notWhile_sellAuto} || !AI::inQueue("sellAuto"))
	) {

		# If we're in tanking mode, only attack something if the person we're tanking for is on screen.
		my $foundTankee;
		if ($config{'tankMode'}) {
			for (@$playersList, @$slavesList) {
				if (
					($config{tankModeTarget} eq $_->{name})
					|| ($char->has_homunculus && $config{tankModeTarget} eq '@homunculus' && $_->{ID} eq $char->{homunculus}{ID})
					|| ($char->has_mercenary && $config{tankModeTarget} eq '@mercenary' && $_->{ID} eq $char->{mercenary}{ID})
				) {
					$foundTankee = 1;
					last;
				}
			}
		}

		my $attackTarget;

		if (!$config{'tankMode'} || $foundTankee) {
			# Detect whether we are currently in follow mode
			my $following;
			my $followID;
			if (defined(my $followIndex = AI::findAction("follow"))) {
				$following = AI::args($followIndex)->{following};
				$followID = AI::args($followIndex)->{ID};
			}

			my $routeIndex = AI::findAction("route");
			$routeIndex = AI::findAction("mapRoute") if (!defined $routeIndex);
			my $routeArgs = defined $routeIndex ? AI::args($routeIndex) : undef;
			my $effectiveAttackMode = getEffectiveAttackOnRoute($routeArgs);

			### Step 1: Generate a list of all monsters that we are allowed to attack. ###

			my @skillCancelMonsters;
			my @looterMonsters;

			my @aggressives;

			my @partyMonsters;
			my @cleanMonsters;
			my @droppedMonsters;

			# List aggressive monsters
			my $party = ($effectiveAttackMode >= 1 && $config{'attackAuto_party'}) ? 1 : 0;
			my $aggressiveType = ($effectiveAttackMode >= 2) ? 2 : 0;
			@aggressives = ai_getAggressives($aggressiveType, $party) if $effectiveAttackMode >= 0;

			my $myPos = calcPosFromPathfinding($field, $char);

			# List party monsters
			foreach (@monstersID) {
				next if (!$_ || !checkMonsterCleanness($_));
				my $monster = $monsters{$_};

				# Never attack monsters that we failed to get LOS with
				next if (!timeOut($monster->{attack_failedLOS}, $timeout{ai_attack_failedLOS}{timeout}));
				# Avoid Hidden monsters
				next if ($config{avoidHiddenMonsters} && ($monster->{statuses}->{EFFECTSTATE_BURROW} || $monster->{statuses}->{EFFECTSTATE_HIDING}));
				# Avoid monster marked to ignore
				next if ($monster->{ignore});
				# Avoid monster marked to avoid
				next if ($monster->{avoid});

				OpenKoreMod::autoAttack($monster) if (defined &OpenKoreMod::autoAttack);

				if ($monster->{monsterSkillCancel}) {
					push @skillCancelMonsters, $_;
					next;
				}

				if ($monster->{attackLooters}) {
					push @looterMonsters, $_;
					next;
				}

				# List monsters that our slaves are attacking
				if (
					   $config{attackAuto_party}
					&& $effectiveAttackMode >= 1 && !AI::is("take", "items_take")
					&& !$ai_v{sitAuto_forcedBySitCommand}
					&& timeOut($monster->{attack_failed}, $timeout{ai_attack_unfail}{timeout})
					&& (
						   (scalar(grep { isMySlaveID($_) } keys %{$monster->{missedFromPlayer}}) && $config{attackAuto_party} != 2)
						|| (scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgFromPlayer}}) && $config{attackAuto_party} != 2)
						|| (scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnByPlayer}}) && $config{attackAuto_party} != 2)
						|| scalar(grep { isMySlaveID($_) } keys %{$monster->{missedToPlayer}})
						|| scalar(grep { isMySlaveID($_) } keys %{$monster->{dmgToPlayer}})
						|| scalar(grep { isMySlaveID($_) } keys %{$monster->{castOnToPlayer}})
					   )
				 ) {
					push @partyMonsters, $_;
					next;
				}

				# List monsters that party members are attacking
				if ($config{attackAuto_party} && $effectiveAttackMode >= 1 && !AI::is("take", "items_take")
				 && !$ai_v{sitAuto_forcedBySitCommand}
				 && ((($monster->{dmgFromParty} || $monster->{castOnByParty}) && $config{attackAuto_party} != 2) ||
				     $monster->{dmgToParty} || $monster->{castOnToParty} || $monster->{missedToParty})
				 && timeOut($monster->{attack_failed}, $timeout{ai_attack_unfail}{timeout})) {
					push @partyMonsters, $_;
					next;
				}

				# List monsters that the master is attacking
				if ($following && $config{'attackAuto_followTarget'} && $effectiveAttackMode >= 1 && !AI::is("take", "items_take")
				 && ($monster->{dmgToPlayer}{$followID} || $monster->{dmgFromPlayer}{$followID} || $monster->{missedToPlayer}{$followID} || $monster->{castOnToPlayer}{$followID} || $monster->{castOnByPlayer}{$followID})
				 && timeOut($monster->{attack_failed}, $timeout{ai_attack_unfail}{timeout})) {
					push @partyMonsters, $_;
					next;
				}

				my $control = mon_control($monster->{name}, $monster->{nameID});
				# List dropped targets and already engaged targets
				if(
					($effectiveAttackMode >= 0 && $monster->{droppedForAggressive}) || # check for dropped target
					($monster->{dmgFromYou} && $effectiveAttackMode >= 0 && ($control->{attack_auto} == 1 || $control->{attack_auto} == 3)) # if received damage then check if we can continue the attack
				) {
					push @droppedMonsters, $_;
					next;
				}

				next unless (!AI::is(qw/sitAuto take items_gather items_take/)
				 && $effectiveAttackMode >= 2
				 && ($control->{attack_auto} == 1 || $control->{attack_auto} == 3)
				 && (!$config{'attackAuto_onlyWhenSafe'} || isSafe())
				 && !$ai_v{sitAuto_forcedBySitCommand}
				 && !$monster->{dmgFromYou}
				);

				my $target_pos = calcPosition($monster);
				# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
				next unless ($control->{dist} eq '' || blockDistance($target_pos, $myPos) <= $control->{dist});
				my %hookArgs;
				$hookArgs{monster} = $monster;
				$hookArgs{return} = 1;
				Plugins::callHook('checkMonsterAutoAttack', \%hookArgs);
				next if (!$hookArgs{return});
				push @cleanMonsters, $_;
			}

			### Step 2: Pick out the "best" monster ###

			# We define whether we should attack only monsters in LOS or not
			my $checkLOS = $config{attackCheckLOS};
			my $canSnipe = $config{attackCanSnipe};
			$attackTarget = getBestTarget(\@skillCancelMonsters, $checkLOS, $canSnipe, $char, '') ||
			                getBestTarget(\@looterMonsters, $checkLOS, $canSnipe, $char, '') ||
			                getBestTarget(\@aggressives, $checkLOS, $canSnipe, $char, '') ||
			                getBestTarget(\@partyMonsters, $checkLOS, $canSnipe, $char, '') ||
			                getBestTarget(\@droppedMonsters, $checkLOS, $canSnipe, $char, '') ||
			                getBestTarget(\@cleanMonsters, $checkLOS, $canSnipe, $char, '');
		}

		# If an appropriate monster's found, attack it. If not, wait ai_attack_auto secs before searching again.
		if ($attackTarget) {
			ai_setSuspend(0);

			$char->attack($attackTarget);
			$timeout{'ai_attack_auto'}{'time'} = 0;
		} else {
			$timeout{'ai_attack_auto'}{'time'} = time;
		}
	}

	Benchmark::end("ai_autoAttack") if DEBUG;
}

##### ITEMS TAKE #####
# Look for loot to pickup when your monster died.
sub processItemsTake {
	if (AI::action() eq "items_take" && AI::args()->{suspended}) {
		AI::args()->{ai_items_take_start}{time} += time - AI::args()->{suspended};
		AI::args()->{ai_items_take_end}{time} += time - AI::args()->{suspended};
		delete AI::args()->{suspended};
	}
	if (AI::action() eq "items_take" && (percent_weight($char) >= $config{itemsMaxWeight})) {
		AI::dequeue();
		ai_clientSuspend(0, $timeout{ai_attack_waitAfterKill}{timeout}) unless (ai_getAggressives());
	}
	if (AI::action() eq "items_take" && timeOut(AI::args()->{ai_items_take_start})
	 && timeOut(AI::args()->{ai_items_take_delay})) {
		my $foundID;
		my ($dist, $dist_to);

		foreach (@itemsID) {
			next unless $_;
			my $item = $items{$_};
			next if (pickupitems($item->{name}, $item->{nameID}) eq "0" || pickupitems($item->{name}, $item->{nameID}) == -1);

			$dist = distance($item->{pos}, AI::args()->{pos});
			$dist_to = distance($item->{pos}, AI::args()->{pos_to});
			if (($dist <= 4 || $dist_to <= 4) && $item->{take_failed} == 0) {
				$foundID = $_;
				last;
			}
		}
		if (defined $foundID) {
			AI::args()->{ai_items_take_end}{time} = time;
			AI::args()->{started} = 1;
			AI::args()->{ai_items_take_delay}{time} = time;
			take($foundID);
			Plugins::callHook('ai_items_take');
		} elsif (AI::args()->{started} || timeOut(AI::args()->{ai_items_take_end})) {
			$timeout{'ai_attack_auto'}{'time'} = 0;
			AI::dequeue();
		}
	}
}

##### ITEMS AUTO-GATHER #####
sub processItemsAutoGather {
	return if (AI::inQueue("take", "items_gather"));
	if ( (AI::isIdle() || AI::action() eq "follow"
		|| ( AI::is("route", "mapRoute") && (!AI::args()->{ID} || $config{'itemsGatherAuto'} >= 2) ))
	  && $config{'itemsGatherAuto'}
	  && (!$config{itemsGatherAuto_notInTown} || !$field->isCity)
	  && !$ai_v{sitAuto_forcedBySitCommand}
	  && ($config{'itemsGatherAuto'} >= 2 || !ai_getAggressives())
	  && percent_weight($char) < $config{'itemsMaxWeight'}
	  && timeOut($timeout{ai_items_gather_auto}) ) {

		my $bestItem;
		my $smallestDist;
		my $myPos = calcPosFromPathfinding($field, $char);
		my $minPlayerDist = $config{itemsGatherAutoMinPlayerDistance} // '';
		$minPlayerDist = 6 if $minPlayerDist eq '';
		my $minPortalDist = $config{itemsGatherAutoMinPortalDistance} // '';
		$minPortalDist = 5 if $minPortalDist eq '';

		foreach (@itemsID) {
			next unless $_;
			my $item = $items{$_};
			next if (!timeOut($item->{appear_time}, $timeout{ai_items_gather_start}{timeout})
				|| $item->{take_failed} >= 1
				|| pickupitems($item->{name}, $item->{nameID}) eq "0"
				|| pickupitems($item->{name}, $item->{nameID}) == -1 );
			if (!positionNearPlayer($item->{pos}, $minPlayerDist) &&
			    !positionNearPortal($item->{pos}, $minPortalDist)) {
				my $pos = calcPosition($item);
				my $dist = adjustedBlockDistance($myPos, $pos);
				if (!defined($bestItem)) {
					$smallestDist = $dist;
					$bestItem = $item;
				} elsif ( $dist < $smallestDist ) {
					$smallestDist = $dist;
					$bestItem = $item;
				}
			}
		}

		if (defined($bestItem)) {
			message TF("Gathering: %s (%s)\n", $bestItem->{name}, $bestItem->{binID});
			gather($bestItem->{ID});
			$timeout{ai_items_gather_auto}{time} = time;
		}
	}
}

##### ITEMS GATHER #####
sub processItemsGather {
	if (AI::action() eq "items_gather" && AI::args()->{suspended}) {
		AI::args()->{ai_items_gather_giveup}{time} += time - AI::args()->{suspended};
		delete AI::args()->{suspended};
	}
	if (AI::action() eq "items_gather" && !($items{AI::args()->{ID}} && %{$items{AI::args()->{ID}}})) {
		my $ID = AI::args()->{ID};
		message TF("Failed to gather %s (%s) : Lost target\n", $items_old{$ID}{name}, $items_old{$ID}{binID}), "drop";
		AI::dequeue();

	} elsif (AI::action() eq "items_gather") {
		my $ID = AI::args()->{ID};
		my $minPlayerDist = $config{itemsGatherAutoMinPlayerDistance} // '';
		$minPlayerDist = 6 if $minPlayerDist eq '';

		if (positionNearPlayer($items{$ID}{pos}, $minPlayerDist)) {
			message TF("Failed to gather %s (%s) : No looting! (player near)\n", $items{$ID}{name}, $items{$ID}{binID}), undef, 1;
			AI::dequeue();

		} elsif (timeOut(AI::args()->{ai_items_gather_giveup})) {
			message TF("Failed to gather %s (%s) : Timeout\n", $items{$ID}{name}, $items{$ID}{binID}), undef, 1;
			$items{$ID}{take_failed}++;
			AI::dequeue();

		} elsif ($char->{sitting}) {
			AI::suspend();
			stand();

		} elsif (blockDistance($items{$ID}{pos}, $char->{pos}) > 2) {
			my $item = $items{$ID};
			my $pos = $item->{pos};
			AI::args()->{time_route} = time;
			ai_route(
				$field->baseName,
				$pos->{x},
				$pos->{y},
				maxRouteDistance => $config{'attackRouteMaxPathDistance'},
				noSitAuto => 1,
				distFromGoal => 1,
				isItemGather => 1
			);
		} else {
			AI::dequeue();
			take($ID);
		}
	}
}

##### AUTO-TELEPORT #####
sub processAutoTeleport {
	return if ($char->{dead} || AI::inQueue("NPC"));
	if (defined(my $index = AI::findAction('teleport'))) {
		my $task = AI::args($index);
		return unless UNIVERSAL::isa($task, 'Task::Teleport::Random') && !$task->{flee};
	}

	my $safe = 0;

	if (!$field->isCity && !AI::inQueue("storageAuto", "buyAuto", "skill_use") && $config{teleportAuto_allPlayers}
	    && ($config{'lockMap'} eq "" || $field->baseName eq $config{'lockMap'})
	 && binSize(\@playersID) && timeOut($AI::Temp::Teleport_allPlayers, 0.75)) {

		my $ok;
		if ($config{teleportAuto_allPlayers} >= 2) {
			if (!isSafe()) {
				$ok = 1;
			}
		} else {
			for my Actor::Player $player (@$playersList) {
				if (!existsInList($config{teleportAuto_notPlayers}, $player->{name}) && !existsInList($config{teleportAuto_notPlayers}, $player->{nameID})) {
					$ok = 1;
					last;
				}
			}
		}

		if ($ok) {
			message T("Teleporting to avoid all players\n"), "teleport";
			ai_useTeleport(1);
			$ai_v{temp}{clear_aiQueue} = 1;
			$AI::Temp::Teleport_allPlayers = time;
		}

	}

	# Check whether it's safe to teleport
	if (!$field->isCity) {
		if ($config{teleportAuto_onlyWhenSafe}) {
			if (isSafe() || timeOut($timeout{ai_teleport_safe_force})) {
				$safe = 1;
				$timeout{ai_teleport_safe_force}{time} = time;
			}
		} else {
			$safe = 1;
		}
	}

	##### TELEPORT HP #####
	if ($safe && timeOut($timeout{ai_teleport_hp})
	&& (
		(
			($config{teleportAuto_hp} && percent_hp($char) <= $config{teleportAuto_hp})
			|| ($config{teleportAuto_sp} && percent_sp($char) <= $config{teleportAuto_sp})
		)
		&& scalar(ai_getAggressives())
		|| (
			$config{teleportAuto_minAggressives}
			&& scalar(ai_getAggressives()) >= $config{teleportAuto_minAggressives}
			&& !($config{teleportAuto_minAggressivesInLock} && $field->baseName eq $config{'lockMap'})
		) || (
			$config{teleportAuto_minAggressivesInLock}
			&& scalar(ai_getAggressives()) >= $config{teleportAuto_minAggressivesInLock}
			&& $field->baseName eq $config{'lockMap'}
		)
	   )
	  && !$char->{dead}
	) {
		message T("Teleporting due to insufficient HP/SP or too many aggressives\n"), "teleport";
		$ai_v{temp}{clear_aiQueue} = 1;
		ai_useTeleport(1, flee => 1);
		$timeout{ai_teleport_hp}{time} = time;
		return;
	}

	##### TELEPORT MONSTER #####
	if ($safe && timeOut($timeout{ai_teleport_away})) {
		my $realMyPos = calcPosFromPathfinding($field, $char);
		foreach (@monstersID) {
			next unless $_;
			my $teleAuto = mon_control($monsters{$_}{name},$monsters{$_}{nameID})->{teleport_auto};
			if ($teleAuto == 1 && !$char->{dead}) {
				message TF("Teleporting to avoid %s\n", $monsters{$_}{name}), "teleport";
				$ai_v{temp}{clear_aiQueue} = 1;
				ai_useTeleport(1, flee => 1);
				$timeout{ai_teleport_away}{time} = time;
				return;
			} elsif ($teleAuto < 0 && !$char->{dead}) {
				# TODO: Is there any situation where we should use calcPosFromPathfinding or calcPosFromTime here?
				my $pos = calcPosFromPathfinding($field, $monsters{$_});
				my $dist = blockDistance($pos, $realMyPos);
				if ($dist <= abs($teleAuto)) {
					if ($field->canMove($realMyPos, $pos)) {
						message TF("Teleporting due to monster being too close %s\n", $monsters{$_}{name}), "teleport";
						$ai_v{temp}{clear_aiQueue} = 1;
						ai_useTeleport(1, flee => 1);
						$timeout{ai_teleport_away}{time} = time;
						return;
					}
				}
			}
		}
		$timeout{ai_teleport_away}{time} = time;
	}

	##### TELEPORT IDLE / PORTAL #####
	if ($config{teleportAuto_idle} && (AI::action() ne "" || !AI::SlaveManager::isIdle)) {
		$timeout{ai_teleport_idle}{time} = time;
	}

	if ($safe && $config{teleportAuto_idle} && !$ai_v{sitAuto_forcedBySitCommand} && timeOut($timeout{ai_teleport_idle})){
		message T("Teleporting due to idle\n"), "teleport";
		ai_useTeleport(1);
		$ai_v{temp}{clear_aiQueue} = 1;
		$timeout{ai_teleport_idle}{time} = time;
		return;
	}

	if ($safe && $config{teleportAuto_portal}
	  && ($config{'lockMap'} eq "" || $config{lockMap} eq $field->baseName)
	  && timeOut($timeout{ai_teleport_portal})
	  && !AI::inQueue("storageAuto", "buyAuto", "sellAuto")) {
		my $portalDistance = $config{teleportAuto_portalDistance} || 0;
		my $position = @portalsID && $portalDistance > 0 ? $char->position : undef;
		if (@portalsID && ($portalDistance <= 0 || ($position && positionNearPortal($position, $portalDistance)))) {
			message T("Teleporting to avoid portal\n"), "teleport";
			$ai_v{temp}{clear_aiQueue} = 1;
			ai_useTeleport(1);
			$timeout{ai_teleport_portal}{time} = time;
			return;
		}
		$timeout{ai_teleport_portal}{time} = time;
	}
}

##### ALLOWED MAPS #####
sub processAllowedMaps {
	# Respawn/disconnect if you're on a map other than the specified
	# list of maps.
	# This is to mostly useful on pRO, where GMs warp you to a secret room.
	#
	# Here, we only check for respawn. (Disconnect is handled in
	# packets 0091 and 0092.)
	if ($field->baseName &&
	    $config{allowedMaps} && $config{allowedMaps_reaction} == 0 &&
		timeOut($timeout{ai_teleport}) &&
		!existsInList($config{allowedMaps}, $field->baseName) &&
		$ai_v{temp}{allowedMapRespawnAttempts} < 3) {
		warning TF("The current map (%s) is not on the list of allowed maps.\n", $field->baseName);
		chatLog("k", TF("** The current map (%s) is not on the list of allowed maps.\n", $field->baseName));
		ai_clientSuspend(0, 5);
		message T("Respawning to save point.\n");
		chatLog("k", T("** Respawning to save point.\n"));
		$ai_v{temp}{allowedMapRespawnAttempts}++;
		ai_useTeleport(2);
		$timeout{ai_teleport}{time} = time;
	}
}

##### AUTO RESPONSE #####
sub processAutoResponse {
	if (AI::action() eq "autoResponse") {
		my $args = AI::args();

		if ($args->{mapChanged} || !$config{autoResponse}) {
			AI::dequeue();
		} elsif (timeOut($args)) {
			if ($args->{type} eq "c") {
				sendMessage($messageSender, "c", $args->{reply});
			} elsif ($args->{type} eq "pm") {
				sendMessage($messageSender, "pm", $args->{reply}, $args->{from});
			}
			AI::dequeue();
		}
	}
}

##### AVOID GM, PLAYERS OR MONSTERS #####
sub processAvoid {
	if (timeOut($timeout{ai_avoidcheck})) {
		avoidGM_near() if ($config{avoidGM_near} >= 1 && (!$field->isCity || $config{avoidGM_near_inTown}));
		avoidList_near() if $config{avoidList} >= 1;
		$timeout{ai_avoidcheck}{time} = time;
		foreach (@monstersID) {
			next unless $_;
			my $action = mon_control($monsters{$_}{name},$monsters{$_}{nameID})->{teleport_auto};

			if ($action == 3) {
			warning TF("Disconnecting for 30 secs to avoid %s\n", $monsters{$_}{name});
			relog(30);
			} elsif ($action > 3) {
			warning TF("Disconnecting for %s secs to avoid %s\n", $action, $monsters{$_}{name});
			relog($action);
			}
		}
	}
}

##### SEND EMOTICON #####
sub processSendEmotion {
	my $ai_sendemotion_index = AI::findAction("sendEmotion");
	return if (!defined $ai_sendemotion_index || time < AI::args()->{timeout});
	$messageSender->sendEmotion(AI::args()->{emotion});
	AI::clear("sendEmotion");
}

##### AUTO SHOP OPEN #####
sub processAutoShopOpen {
	if ($config{'shopAuto_open'} && !AI::isIdle()) {
		$timeout{ai_shop}{time} = time;
	}

	if ($config{'shopAuto_open'} && AI::isIdle() && $conState == 5 && !$char->{sitting} && timeOut($timeout{ai_shop}) && !$shopstarted
		&& $field->baseName eq $config{'lockMap'} && !$taskManager->countTasksByName('openShop')) {
		if ($config{'shop_useSkill'}) {
			my $skill = new Skill(auto => "MC_VENDING");

			require Task::UseSkill;
			my $skillTask = new Task::UseSkill(
				actor => $skill->getOwner,
				skill => $skill,
				priority => Task::USER_PRIORITY
			);
			my $task = new Task::Chained(
				name => 'openShop',
				tasks => [
					new Task::ErrorReport(task => $skillTask),
					Task::Timeout->new(
						function => sub {main::openShop()},
						seconds => $timeout{ai_shop_useskill_delay}{timeout} ? $timeout{ai_shop_useskill_delay}{timeout} : 5,
					)
				]
			);
			$taskManager->add($task);
		} else {
			main::openShop();
		}
	}
}

##### AUTO BUYER SHOP OPEN #####
sub processAutoBuyerShopOpen {
	if ($config{'buyerShopAuto_open'} && !AI::isIdle()) {
		$timeout{ai_shop}{time} = time;
	}

	if ($config{'buyerShopAuto_open'} && AI::isIdle() && $net->getState() == Network::IN_GAME && !$char->{sitting} && timeOut($timeout{ai_shop}) && timeOut($timeout{ai_buyer_shopCheck}) && !$buyershopstarted
		&& $char->{zeny} > 0 && $field->baseName eq $config{'lockMap'} && !$taskManager->countTasksByName('openShop')) {
		if (!$char->{skills}{ALL_BUYING_STORE}{lv}) {
			my $item = $char->inventory->getByNameID(12548);
			if (!$item) {
				error T("You don't have the Buying Store skill or Black Market Bulk Buyer Shop License.\n");
				return;
			}
		} elsif (!$char->inventory->getByNameID(6377)) {
			error T("You don't have Bulk Buyer Shop License.\n");
			return;
		}
		main::openBuyerShop();
		$timeout{ai_buyer_shopCheck}{time} = time;
	}
}

sub processDcOnPlayer {
	# Disconnect when a player is detected
	if (!$field->isCity && !AI::inQueue("storageAuto", "buyAuto") && $config{dcOnPlayer}
		&& ($config{'lockMap'} eq "" || $field->baseName eq $config{'lockMap'})
		&& !isSafe() && timeOut($AI::Temp::Teleport_allPlayers, 0.75)) {
			$messageSender->sendQuit();
			error T("Auto disconnecting on Player!\n");
			chatLog("k", T("*** Nearby is another player, auto disconnect! ***\n"));
			quit();
	}
}

##### REPAIR AUTO #####
sub repairAutoBrokenItems {
    return [] unless $config{'repairAuto'};

    my @broken;
    for my $item (@{$char->inventory}) {
        next unless $item->{broken} && $item->{type_equip};
        my $name = itemNameSimple($item->{nameID});
        next if ($config{'repairAuto_list'}
                && !existsInList($config{'repairAuto_list'}, $name)
                && !existsInList($config{'repairAuto_list'}, $item->{nameID}));

        push @broken, $item;
    }

    return \@broken;
}

sub repairAutoEquipAfter {
    my ($args) = @_;

    return 1 unless ($config{repairAuto_equipAfter} && $args->{repairTargets});

    $args->{equipQueue} ||= [@{$args->{repairTargets}}];

    # Let pending equip requests finish before sending another.
    return 0 if ($ai_v{temp}{waitForEquip});

    while (my $itemID = shift @{$args->{equipQueue}}) {
        my $item = $char->inventory->getByID($itemID);
        next unless $item && $item->equippable;
        next if $item->{broken} || $item->{equipped};

        $item->equip;
        return 0;
    }

    delete $args->{equipQueue};
    $args->{equippedAfterRepair} = 1;
    return 1;
}

sub repairAutoSkillHandle {
    foreach my $handle (qw(NC_REPAIR BS_REPAIRWEAPON ABR_NET_REPAIR)) {
        return $handle if ($char->{skills}{$handle}{lv});
    }
    return;
}
	
sub processRepairAuto {
	return if ($net->getState() != Network::IN_GAME);
	
	if ($config{repairAuto_inTownOnly} && !$field->isCity) {
        AI::dequeue() if (AI::action() eq "repairAuto");
        return;
    }

    my $brokenItems = repairAutoBrokenItems();

    if ($config{'repairAuto'}
            && @$brokenItems
            && !AI::inQueue("storageAuto", "buyAuto", "sellAuto", "repairAuto")
            && !$ai_v{sitAuto_forcedBySitCommand}
            && !AI::is("repairAuto")) {
        $timeout{ai_repair}{time} = time;
        AI::queue("repairAuto", {useSkill => $config{'repairAuto_useSkill'}, repairTargets => [map { $_->{ID} } @$brokenItems]});
    }

    if (AI::action() eq "repairAuto" && AI::args()->{done}) {
        AI::dequeue();
        return;
    }

    if (AI::action() eq "repairAuto" && timeOut($timeout{ai_repair})) {
        my $args = AI::args();
        $args->{useSkill} = $config{'repairAuto_useSkill'};

        if (!@$brokenItems) {
			return unless ($args->{equippedAfterRepair} || repairAutoEquipAfter($args));
            $args->{done} = 1;
            return;
        }

        if ($args->{useSkill} && !$char->{muted}) {
            my $handle = repairAutoSkillHandle();
            unless ($handle) {
                error T("Unable to auto repair: no repair skill available.\n");
                $args->{done} = 1;
                return;
            }

            if (!$repairList && !$args->{waitingForList}) {
                my $level = $char->{skills}{$handle}{lv};
                ai_skillUse($handle, $level, 0, 0, $accountID);
                $args->{waitingForList} = 1;
                $timeout{ai_repair}{time} = time;
                return;
            }
        } else {
            unless ($config{'repairAuto_npc'}) {
                error T("Unable to auto repair: repairAuto_npc not configured.\n");
                $args->{done} = 1;
                return;
            }

            $args->{npc} = {} unless $args->{npc};
            my $destination = $config{repairAuto_standpoint} || $config{repairAuto_npc};
            getNPCInfo($destination, $args->{npc});
            if (!defined($args->{npc}{ok})) {
                $args->{done} = 1;
                return;
            }

            if (!$args->{distance}) {
                if ($config{'repairAuto_standpoint'}) {
                    $args->{distance} = 1;
                } elsif ($config{'repairAuto_maxDistance'} && $config{'repairAuto_distance'}) {
                    $args->{distance} = $config{'repairAuto_distance'} + round(rand($config{'repairAuto_maxDistance'} - $config{'repairAuto_distance'}));
                } else {
                    $args->{distance} = $config{'repairAuto_distance'} || 3;
                }
            }

            undef $ai_v{temp}{do_route};
            if ($field->baseName ne $args->{npc}{map}) {
                $ai_v{temp}{do_route} = 1;
            } else {
                my $found;
                foreach my $actor (@{$npcsList->getItems()}) {
                    my $pos = $actor->{pos};
                    next if ($actor->{statuses}->{EFFECTSTATE_BURROW});
                    if ($pos->{x} == $args->{npc}{pos}{x} && $pos->{y} == $args->{npc}{pos}{y}) {
                        if (defined $actor->{name}) {
                            $found = 1;
                            last;
                        }
                    }
                }
                unless ($found) {
                    $ai_v{temp}{distance} = blockDistance($args->{npc}{pos}, $chars[$config{'char'}]{pos_to});
                    if ($ai_v{temp}{distance} > $args->{distance} && !defined($args->{sentRepair})) {
                        $ai_v{temp}{do_route} = 1;
                    }
                }
            }

            if ($ai_v{temp}{do_route}) {
                if ($args->{warpedToSave} && !$args->{mapChanged} && !timeOut($args->{warpStart}, 8)) {
                    undef $args->{warpedToSave};
                }

                if ($config{'saveMap'} ne "" && $config{'repairAuto_warp'} && !$args->{warpedToSave}
                    && !$field->isCity && $config{'saveMap'} ne $field->baseName) {
                    if ($char->{sitting}) {
                        message T("Standing up to auto-repair\n"), "teleport";
                        ai_setSuspend(0);
                        stand();
                    } else {
                        $args->{warpedToSave} = 1;
                        $args->{warpStart} = time unless $args->{warpStart};
                        message T("Teleporting to auto-repair\n"), "teleport";
                        ai_useTeleport(2);
                    }
                    $timeout{ai_repair}{time} = time;
                } else {
                    ai_route($args->{npc}{map}, $args->{npc}{pos}{x}, $args->{npc}{pos}{y},
                            attackOnRoute => 1,
                            distFromGoal => $args->{distance},
                            noSitAuto => 1);
                    $timeout{ai_repair}{time} = time;
                }
            } else {
                if (!exists $args->{sentNpcTalk}) {
                    my $realpos = {};
                    getNPCInfo($config{"repairAuto_npc"}, $realpos);

                    ai_talkNPC($realpos->{pos}{x}, $realpos->{pos}{y}, $config{repairAuto_npc_steps});

                    $args->{sentNpcTalk} = 1;
                    $args->{sentNpcTalk_time} = time;
                    $timeout{ai_repair}{time} = time;
                    return;

                } elsif (!$repairList) {
                    if (timeOut($args->{sentNpcTalk_time}, 20)) {
                        $args->{error} = 'Npc did not respond';
                        $args->{done} = 1;
                    }
                    return;
                }
            }
        }

        if ($repairList) {
            $args->{waitingForList} = 0;
            $args->{repairing} = 1;
        } elsif ($args->{repairing} && !$repairList) {
            if (@$brokenItems) {
                delete @{$args}{qw(sentNpcTalk sentNpcTalk_time repairing sentRepair waitingForList distance)};
                $timeout{ai_repair}{time} = time;
            } else {
				return unless ($args->{equippedAfterRepair} || repairAutoEquipAfter($args));
                $args->{done} = 1;
            }
        }
    }

    if ($config{'repairAuto'} && $conState == 5 && timeOut($timeout{ai_repair}) && $repairList) {
        my $name;
        foreach my $repairListItem (@{$repairList}) {
            next if (!$repairListItem);
            $name = itemNameSimple($repairListItem->{nameID});
            if (!$config{'repairAuto_list'}
                    || existsInList($config{'repairAuto_list'}, $name)
                    || existsInList($config{'repairAuto_list'}, $repairListItem->{nameID})) {
                $messageSender->sendRepairItem($repairListItem);
                if (defined(my $repairIndex = AI::findAction("repairAuto"))) {
                    my $args = AI::args($repairIndex);
                    $args->{waitingForList} = 0;
                    $args->{repairing} = 1;
                }
                $timeout{ai_repair}{time} = time;
                return;
            }
        }
    }
}

sub processSendIgnoreAll {
	return if ($net->getState() != Network::IN_GAME || !$config{ignoreAll} || $ignored_all);

	if (!$timeout{'ai_ignoreAll'}{'time'}) {
		$timeout{'ai_ignoreAll'}{'time'} = time;
		return;
	} elsif (timeOut($timeout{ai_ignoreAll})) {
		warning "Sending ignoreAll... \n";
		$messageSender->sendIgnoreAll(0);
		$timeout{'ai_ignoreAll'}{'time'} = time;
	}
}

sub processFeed {
	if ($config{pet_autoFeed} && timeOut($timeout{ai_petFeed}) && defined $pet{hungry} && ($pet{hungry} <= $config{pet_hunger} || $pet{hungry} <= $config{pet_return})) {
		if ($pet{hungry} <= $config{pet_return}) {
			message TF("Pet hunger reaches the return value.\n");
			$messageSender->sendPetMenu(3);
			undef %pet; # todo: instead undef %pet when the actor (our pet) dissapears, this is safer (xkore)
			return;
		}
		message TF("Pet hunger reaches the feed value.\n");
		$messageSender->sendPetMenu(1);
		$timeout{ai_petFeed}{time} = time;
	}
}

sub shouldUseWarpToSaveMapForBuyOrSell {
	my ($args) = @_;

	return 0 if (!$config{'saveMap'} || !$config{'saveMap_warpToBuyOrSell'} || $args->{warpedToSave});
	return 0 if ($config{'saveMap'} eq $field->baseName);

	my $distance = getDistanceToSaveMapFromCurrentPosition($args);
	return 0 unless defined $distance;

	my $minDistance = int($config{'saveMap_warp_minDistance'} || 0);
	return 1 if ($minDistance <= 0);

	return $distance >= $minDistance;
}

sub getDistanceToSaveMapFromCurrentPosition {
	my ($args) = @_;

	require Task::CalcMapRoute;
	my $calcTask = Task::CalcMapRoute->new(
		targets => [{ map => $field->baseName, x => $char->{pos_to}{x}, y => $char->{pos_to}{y} }],
		sourceMap => $field->baseName,
		sourceX => $char->{pos_to}{x},
		sourceY => $char->{pos_to}{y},
		noGoCommand => 1,
		noTeleSpawn => 1,
		maxTime => 3,
	);

	my $saveMapDestination = $calcTask->resolveSaveMapDestination();
	return unless ($saveMapDestination);

	my $cacheKey = join('|',
		$field->baseName,
		$char->{pos_to}{x},
		$char->{pos_to}{y},
		$saveMapDestination->{map},
		$saveMapDestination->{x},
		$saveMapDestination->{y},
	);
	if ($args && $args->{saveMapDistanceCache} && $args->{saveMapDistanceCache}{key} eq $cacheKey) {
		return $args->{saveMapDistanceCache}{value};
	}

	my $distance = $calcTask->getDistanceToSaveMap($saveMapDestination->{map}, $saveMapDestination->{x}, $saveMapDestination->{y});
	$args->{saveMapDistanceCache} = { key => $cacheKey, value => $distance } if ($args && defined $distance);
	return $distance;
}

sub processPartyShareAuto {
	return if (!$char->{party}{users}{$accountID}{admin} || $char->{party}{shareForcedByCommand});

	if (timeOut($timeout{ai_partyShareCheck})) {
		if (!exists($char->{party}{shareTimes})) { $char->{party}{shareTimes} = 1; }

		if (
			   ($config{partyAutoShare} || $config{partyAutoShareItem} || $config{partyAutoShareItemDiv})
			&& $char->{party}{joined}
			&& ($char->{party}{share} != $config{partyAutoShare} || $char->{party}{itemPickup} != $config{partyAutoShareItem} || $char->{party}{itemDivision} != $config{partyAutoShareItemDiv})
		) {
			$messageSender->sendPartyOption($config{partyAutoShare}, $config{partyAutoShareItem}, $config{partyAutoShareItemDiv});
			$char->{party}{shareTimes}++;
			if ($char->{party}{shareTimes} > 5) {
				warning T("Party Share Settings have been sent many times, please check your party\n");
			}
		}
		$timeout{ai_partyShareCheck}{time} = time;
	}
}

1;
