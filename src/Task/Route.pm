#########################################################################
#  OpenKore - Long intra-map movement task
#  Copyright (c) 2006 OpenKore Team
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
##
# MODULE DESCRIPTION: Long intra-map movement task.
#
# This task is able to move long distances within the same map. Unlike
# the Move task, this task can walk to destinations which are outside the
# character's screen.
package Task::Route;

use strict;
use Time::HiRes qw(time);
use Scalar::Util;
use Carp::Assert;
use Utils::Assert;

use Modules 'register';
use Task::WithSubtask;
use base qw(Task::WithSubtask);
use Task::Move;

use Globals qw($field $net %config %timeout $npcsList);
use AI qw(ai_useTeleport);
use Log qw(message error debug warning);
use Network;
use Field;
use Translation qw(T TF);
use Misc;
use Utils qw(timeOut adjustedBlockDistance distance blockDistance calcPosFromPathfinding existsInList getLimits get_client_solution);
use Utils::Exceptions;
use Utils::Set;
use Utils::PathFinding;

# Stage constants.
use constant {
	NOT_INITIALIZED => 1,
	CALCULATE_ROUTE => 2,
	ROUTE_SOLUTION_READY => 3,
	WALK_ROUTE_SOLUTION => 4,
	ROUTE_CLIENT_PATH_MAX_DEVIATION => 4,
	ROUTE_CLIENT_PATH_RESET_TRIM_STEPS => 4
};

# Error code constants.
use enum qw(
	TOO_MUCH_TIME
	CANNOT_CALCULATE_ROUTE
	STUCK
	UNEXPECTED_STATE
);

# TODO: Add Homunculus support


##
# Task::Route->new(options...)
#
# Create a new Task::Route object. The following options are allowed:
# - All options allowed by Task::WithSubtask->new(), except 'mutexes', 'autostop' and 'autofail'.
#
# Required arguments:
# `l
# - actor - The Actor object which this task should move.
# - x - The X-coordinate that you want to move to.
# - y - The Y-coordinate that you want to move to.
# - field: The Field object of the map that you want to move to.
# `l`
#
# Optional arguments:
# `l`
# - maxDistance - The maximum distance (in blocks) that the route may be. If
#                 not specified, then there is no limit.
# - maxTime - The maximum time that may be spent on walking the route. If not
#             specified, then there is no time limit.
# - distFromGoal - Stop walking if we're within the specified distance (in blocks)
#                  from the goal. If not specified, then we'll walk until the
#                  destination is reached.
# - pyDistFromGoal - Same as distFromGoal, but this allows you to specify the
#                    Pythagorian distance instead of block distance.
# - avoidWalls - Whether to avoid walls. The default is yes.
# - attackOnRoute - Controls how much normal route-time AI stays enabled while
#                   this route is active:
#                   0 = do not auto-attack while routing;
#                   1 = allow route-time combat checks, but still block
#                       route-triggered sell/storage automation;
#                   2 = full "normal route" behavior, including route-time
#                       combat and route-compatible sell/storage checks.
# - notifyUponArrival - Whether to print a message when we've reached the destination.
#                       The default is no.
# `l`
#
# x and y may not be lower than 0 or undef. Otherwise, an ArgumentException will be thrown.
sub new {
	my $class = shift;
	my %args = @_;
	my $self = $class->SUPER::new(@_, autostop => 1, autofail => 0, mutexes => ['movement']);

	unless ($args{field}->isa('Field')) {
		ArgumentException->throw(error => "Invalid Field argument.");
	}

	unless ($args{actor}->isa('Actor')) {
		ArgumentException->throw(error => "Invalid Actor argument.");
	}

	if (!defined $args{x} || !defined $args{y} || $args{x} < 0 || $args{y} < 0) {
		ArgumentException->throw(error => "Invalid Coordinates argument.");
	}

	my $allowed = new Set(qw(targetNpcPos maxDistance maxTime distFromGoal pyDistFromGoal avoidWalls randomFactor useManhattan notifyUponArrival attackID sendAttackWithMove attackOnRoute noSitAuto LOSSubRoute meetingSubRoute isRandomWalk isFollow isIdleWalk isSlaveRescue isMoveNearSlave isEscape isItemTake isItemGather isDeath isToLockMap runFromTarget isPortalRoute));
	foreach my $key (keys %args) {
		if ($allowed->has($key) && defined($args{$key})) {
			$self->{$key} = $args{$key};
		}
	}

	$self->{actor} = $args{actor};

	# Pass a weak reference of mercenary/homunculus to ourselves in order to avoid circular references (memory leaks).
	if ($self->{actor}->isa("AI::Slave::Homunculus") || $self->{actor}->isa("Actor::Slave::Homunculus") || $self->{actor}->isa("AI::Slave::Mercenary") || $self->{actor}->isa("Actor::Slave::Mercenary")) {
		Scalar::Util::weaken($self->{actor});
	}

	$self->{dest}{map} = $args{field};
	$self->{dest}{pos}{x} = $args{x};
	$self->{dest}{pos}{y} = $args{y};
	if ($config{$self->{actor}{configPrefix}.'route_avoidWalls'}) {
		$self->{avoidWalls} = 1 if !defined $self->{avoidWalls};
	} else {
		$self->{avoidWalls} = 0 if !defined $self->{avoidWalls};
	}
	
	if ($config{$self->{actor}{configPrefix}.'route_randomFactor'}) {
		$self->{randomFactor} = $config{$self->{actor}{configPrefix}.'route_randomFactor'} if (!defined $self->{randomFactor});
	} else {
		$self->{randomFactor} = 0 if (!defined $self->{randomFactor});
	}

	if (!defined $self->{useManhattan}) {
		$self->{useManhattan} = 0;
	}

	if (!defined $self->{attackOnRoute}) {
		$self->{attackOnRoute} = 0;
	}
	
	$self->{loop} = 0;

	$self->{solution} = [];
	$self->{stage} = NOT_INITIALIZED;

	# Watch for map change events. Pass a weak reference to ourselves in order
	# to avoid circular references (memory leaks).
	my @holder = ($self);
	Scalar::Util::weaken($holder[0]);
	$self->{mapChangedHook} = Plugins::addHook('Network::Receive::map_changed', \&mapChanged, \@holder);
	$self->{routeRepathHook} = Plugins::addHook('routeRepath', \&routeRepath, \@holder);

	return $self;
}

sub DESTROY {
	my ($self) = @_;
	Plugins::delHook($self->{mapChangedHook}) if $self->{mapChangedHook};
	Plugins::delHook($self->{routeRepathHook}) if $self->{routeRepathHook};
	$self->SUPER::DESTROY();
}

sub routeRepath {
	my (undef, $args, $holder) = @_;
	my $self = $holder->[0];
	return unless $self;

	debug "[routeRepath] Repathing after hook routeRepath.\n", "route" if Log::debugEnabled('route', 1);
	$self->resetRoute;
}

##
# Hash* $Task_Route->destCoords()
#
# Returns the destination coordinates. The result is a hash with the items 'x' and 'y'.
sub destCoords {
	return $_[0]->{dest}{pos};
}

# Overrided method.
sub activate {
	my ($self) = @_;
	$self->SUPER::activate();
	$self->{stage} = CALCULATE_ROUTE;
	$self->{time_start} = time;
}

# Overrided method.
sub interrupt {
	my ($self) = @_;
	$self->SUPER::interrupt();
	$self->{interruptionTime} = time;
}

# Overrided method.
sub resume {
	my ($self) = @_;
	$self->SUPER::resume();
	$self->{time_start} += time - $self->{interruptionTime};
	undef $self->{time_step};
}

# Overrided method.
sub iterate {
	my ($self) = @_;
	return unless ($self->SUPER::iterate() && $net->getState() == Network::IN_GAME);
	return unless $field && defined $self->{actor}{pos_to} && defined $self->{actor}{pos_to}{x} && defined $self->{actor}{pos_to}{y};

	$self->{loop}++;

	if ( $self->{maxTime} && timeOut($self->{time_start}, $self->{maxTime})) {
		# We spent too much time
		debug "Route $self->{actor} - we spent too much time; bailing out.\n", "route" if Log::debugEnabled('route', 1);
		$self->setError(TOO_MUCH_TIME, "Too much time spent on walking.");

	} elsif ($field->baseName ne $self->{dest}{map}->baseName) {
		debug "Map changed: ".$self->{dest}{map}->baseName." -> ".$field->baseName."\n", "route" if Log::debugEnabled('route', 1);
		$self->setDone();
		
	} elsif ($self->{mapChanged}) {
		if ($self->{stopWhenMapChanged}) {
			debug "Route $self->{actor}: Map changed within same map; finishing current segment.\n", "route" if Log::debugEnabled('route', 1);
			undef $self->{mapChanged};
			$self->setDone();
		} else {
			debug "Route $self->{actor}: Map changed within same map; recalculating route.\n", "route" if Log::debugEnabled('route', 1);
			undef $self->{sentTeleport};
			undef $self->{mapChanged};
			$self->resetRoute();
			$self->iterate();
			return;
		}

	} elsif ($self->{stage} == CALCULATE_ROUTE) {
		my $pos = $self->{actor}{pos};
		my $pos_to = $self->{actor}{pos_to};

		my $extra_time = exists $timeout{'ai_route_position_prediction_delay'}{'timeout'} ? $timeout{'ai_route_position_prediction_delay'}{'timeout'} : 0.1;
		$extra_time = 0 unless (defined $extra_time);

		my $calc_pos = calcPosFromPathfinding($field, $self->{actor}, $extra_time);
		
		debug "Route $self->{actor}: Calculating. Your pos ($pos->{x} $pos->{y}). Your pos_to ($pos_to->{x} $pos_to->{y}). calcPosFromPathfinding ($calc_pos->{x} $calc_pos->{y})\n", "route" if Log::debugEnabled('route', 1);
		
		my $begin = time;

		if ($pos_to->{x} == $self->{dest}{pos}{x} && $pos_to->{y} == $self->{dest}{pos}{y}) {
			debug "Route $self->{actor}: Current position and destination are the same.\n", "route" if Log::debugEnabled('route', 1);
			$self->setDone();
		
		} elsif ($self->getRoute($self->{solution}, $self->{dest}{map}, $calc_pos, $self->{dest}{pos}, $self->{avoidWalls}, $self->{randomFactor}, $self->{useManhattan}, 1, 0)) {
			$self->{stage} = ROUTE_SOLUTION_READY;

			my $max = 10;
			$max = $#{$self->{solution}} if ($#{$self->{solution}} < $max);
			debug "[calc getroute] Solution  == ". join(' >> ', map { "$_->{x} $_->{y}" } @{$self->{solution}}[0..$max]) ."\n", 'route', 2 if Log::debugEnabled('route', 2);

			@{$self->{last_pos}}{qw(x y)} = @{$calc_pos}{qw(x y)};
			@{$self->{last_pos_to}}{qw(x y)} = @{$pos_to}{qw(x y)};
			$self->{start} = 1;
			if ($self->{pyDistFromGoal} || $self->{distFromGoal}) {
				$self->{anyDistFromGoal} = 1;
				
				my $current_i = $#{$self->{solution}};
				
				while (1) {
					my $dest = $self->{solution}[$current_i];
					
					if ($self->{distFromGoal}) {
						if (blockDistance($dest, $self->{dest}{pos}) <= $self->{distFromGoal}) {
							$self->{solution}[$current_i]{closeToEnd} = 1;
						} else {
							$self->{solution}[$current_i]{closeToEnd} = 0;
							last;
						}
						
					} elsif ($self->{pyDistFromGoal}) {
						if (distance($dest, $self->{dest}{pos}) <= $self->{pyDistFromGoal}) {
							$self->{solution}[$current_i]{closeToEnd} = 1;
						} else {
							$self->{solution}[$current_i]{closeToEnd} = 0;
							last;
						}
					}
					last if ($current_i == 0);
				} continue {
					$current_i--;
				}
				
			} else {
				$self->{anyDistFromGoal} = 0;
			}

			debug "Route $self->{actor} Solution Ready! Found path on ".$self->{dest}{map}->baseName." from ".$calc_pos->{x}." ".$calc_pos->{y}." to ".$self->{dest}{pos}{x}." ".$self->{dest}{pos}{y}.". Size: ".@{$self->{solution}}." steps.\n", "route" if Log::debugEnabled('route', 1);

			$self->iterate();

		} else {
			debug "Something's wrong; there is no path from " . $self->{dest}{map}->baseName . "($calc_pos->{x},$calc_pos->{y}) to " . $self->{dest}{map}->baseName . "($self->{dest}{pos}{x},$self->{dest}{pos}{y}).\n", "route" if Log::debugEnabled('route', 1);
			$self->setError(CANNOT_CALCULATE_ROUTE, "Unable to calculate a route.");
		}

	} elsif ($self->{stage} == ROUTE_SOLUTION_READY) {
		my $begin = time;
		my $solution = $self->{solution};
		
		# TODO: What is this Fractional route motion bellow?
		if ($self->{maxDistance} > 0 && $self->{maxDistance} < 1) {
			# Fractional route motion
			$self->{maxDistance} = int($self->{maxDistance} * scalar(@{$solution}));
		}
		if ($self->{maxDistance} && $self->{maxDistance} < @{$solution}) {
			splice(@{$solution}, 1 + $self->{maxDistance});
		}

		undef $self->{mapChanged};
		undef $self->{step_index};
		undef $self->{decreasing_step_index};
		#undef $self->{last_pos};
		#undef $self->{last_pos_to};
		#undef $self->{start};
		undef $self->{next_pos};
		undef $self->{current_move_step_index};
		undef $self->{time_step};

		$self->{stage} = WALK_ROUTE_SOLUTION;

		if (@{$self->{solution}} == 0) {
			debug "Route $self->{actor}: DistFromGoal|pyDistFromGoal trimmed all solution steps.\n", "route" if Log::debugEnabled('route', 1);
			$self->setDone();
		} else {
			$self->iterate();
		}

	# Actual walking algorithm
	} elsif ($self->{stage} == WALK_ROUTE_SOLUTION) {
		my $solution = $self->{solution};
		$self->{route_out_time} = time if !exists $self->{route_out_time};

		if (!defined $self->{step_index}) {
			$self->{step_index} = $config{$self->{actor}{configPrefix}.'route_step'};
		}

		my ($current_pos, $current_pos_to, $current_calc_pos);

		# $actor->{pos} is the position the character moved FROM in the last move packet received
		@{$current_pos}{qw(x y)} = @{$self->{actor}{pos}}{qw(x y)};

		# $actor->{pos_to} is the position the character moved TO in the last move packet received
		@{$current_pos_to}{qw(x y)} = @{$self->{actor}{pos_to}}{qw(x y)};

		my $extra_time = exists $timeout{'ai_route_position_prediction_delay'}{'timeout'} ? $timeout{'ai_route_position_prediction_delay'}{'timeout'} : 0.1;
		$extra_time = 0 unless (defined $extra_time);
		
		$current_calc_pos = calcPosFromPathfinding($field, $self->{actor}, $extra_time);
		
		if ($current_calc_pos->{x} == $solution->[$#{$solution}]{x} && $current_calc_pos->{y} == $solution->[$#{$solution}]{y}) {
			# Actor position is the destination; we've arrived at the destination
			if ($self->{notifyUponArrival}) {
				message TF("%s reached the destination.\n", $self->{actor}), "route";
			} else {
				debug "$self->{actor} reached the destination.\n", "route" if Log::debugEnabled('route', 1);
			}

			Plugins::callHook('route', {status => 'success'});
			$self->setDone();
			return;

		} elsif ($self->{pyDistFromGoal} || $self->{distFromGoal}) {
			if ($self->{distFromGoal} && blockDistance($self->{dest}{pos}, $current_calc_pos) <= $self->{distFromGoal}) {
				debug "[Route] [distFromGoal] Target cell is already close enough, ending movement.\n", "route" if Log::debugEnabled('route', 1);
					$self->setDone();
					return;
					
			} elsif ($self->{pyDistFromGoal} && distance($self->{dest}{pos}, $current_calc_pos) <= $self->{pyDistFromGoal}) {
				debug "[Route] [pyDistFromGoal] Target cell is already close enough, ending movement.\n", "route" if Log::debugEnabled('route', 1);
				$self->setDone();
				return;
			}
		}

		if (@{$solution}) {
			my ($anchor_index, $anchor_dist) = $self->bestSolutionAnchorIndex($solution, $#{$solution}, $current_calc_pos);
			if ($self->{start}) {
				debug "Route $self->{actor} - not trimming down solution (" . @{$solution} . ") because we have not moved yet.\n", "route", 2 if Log::debugEnabled('route', 2);
			} elsif ($anchor_index == 0) {
				debug "Route $self->{actor} - not trimming down solution (" . @{$solution} . ") because calc anchor is 0 (dist $anchor_dist).\n", "route", 2 if Log::debugEnabled('route', 2);
			} else {
				debug "Route $self->{actor} - trimming down solution (" . @{$solution} . ") by $anchor_index calc-anchor steps\n", "route" if Log::debugEnabled('route', 1);
				splice(@{$solution}, 0, $anchor_index);
			}
		}

		my $stepsleft = @{$solution};
		if ($stepsleft == 0) {
			# No more points to cover; we've arrived at the destination
			if ($self->{notifyUponArrival}) {
				message TF("%s reached the destination.\n", $self->{actor}), "route";
			} else {
				debug "$self->{actor} reached the destination.\n", "route" if Log::debugEnabled('route', 1);
			}

			Plugins::callHook('route', {status => 'success'});
			$self->setDone();
			return;
		}

		my $pos_changed = ($self->{last_current_calc_pos}{x} == $current_calc_pos->{x} && $self->{last_current_calc_pos}{y} == $current_calc_pos->{y}) ? 0 : 1;
		my $actual_pos_moved = !$self->{start} && (
			$self->{last_pos}{x} != $current_pos->{x}
			|| $self->{last_pos}{y} != $current_pos->{y}
			|| $self->{last_pos_to}{x} != $current_pos_to->{x}
			|| $self->{last_pos_to}{y} != $current_pos_to->{y}
		);
		if ($actual_pos_moved && $self->{trimm_dev_block}) {
			debug "Route $self->{actor} - clearing trimm_dev_block after actual movement to ($current_calc_pos->{x} $current_calc_pos->{y})\n", "route" if Log::debugEnabled('route', 1);
			delete $self->{trimm_dev_block};
		}
		
		$self->{lastStep} = 0;

		if (isCellOccupied($solution->[-1], $self->{actor}) && blockDistance($current_pos_to, $self->{dest}{pos}) <= 1) {
			# 2 more steps to cover (current position and the destination)
			debug "Stoping 1 cell away from destination because there is an obstacle in it.\n", "route" if Log::debugEnabled('route', 1);
			if ($self->{notifyUponArrival}) {
				message TF("%s reached the destination.\n", $self->{actor}), "route";
			} else {
				debug "$self->{actor} reached the destination.\n", "route" if Log::debugEnabled('route', 1);
			}

			Plugins::callHook('route', {status => 'success'});
			$self->setDone();
		} elsif ($stepsleft <= 2 && isCellOccupied($solution->[-1], $self->{actor}) && $self->{attackID}) {
			# If the destination cell is occupied, then we can't walk there but we need to attack

			# Get the cells around the destination cell
			my @cells = calcRectArea2($solution->[-1]{x}, $solution->[-1]{y}, 1, 1);
			my $walk_pos;
			my $index;
			while (@cells) {
				$index = int(rand(@cells));
				my $cell = $cells[$index];
				next if ((!$field->isWalkable($cell->{x}, $cell->{y})) || (isCellOccupied($cell, $self->{actor})));
				
				$walk_pos = $cell;
				last;
			} continue {
				splice(@cells, $index, 1);
			}
			# If the cells around the destination cell are all occupied, then we can't walk there
			if (!(defined $walk_pos)) {
				# Log error message
				error TF("[Route] [%s] Destination cell (%d,%d) is occupied and there are no walkable cells around it.\n",
					$self->{actor}, $solution->[-1]{x}, $solution->[-1]{y}), "route";
				# Emit error message
				$self->setError(STUCK, T("Stuck during route."));
				Plugins::callHook('route', {status => 'stuck'});
			} else {
				# If we have a walkable cell, then walk there
				warning TF("[Route] [%s] Destination cell (%d,%d) is occupied, replacing it with (%d,%d).\n",
					$self->{actor}, $solution->[-1]{x}, $solution->[-1]{y}, $walk_pos->{x}, $walk_pos->{y}), "route";
				#
				$self->{dest}{pos}{x} = $walk_pos->{x};
				$self->{dest}{pos}{y} = $walk_pos->{y};
				#
				$self->{route_out_time} = time;
				$self->resetRoute();
				$self->iterate();
				return;
			}
		} elsif (timeOut($self->{route_out_time}, 3)) {
			# Because of attack monster, get item or something else we are out of our route for a long time
			# recalculate again
			debug "We are out of our route for a long time, recalculating...\n", "route" if Log::debugEnabled('route', 1);
			$self->{route_out_time} = time;
			$self->resetRoute();
			$self->iterate();
			return;
		} elsif (!$self->{start} && $pos_changed == 0 && defined $self->{time_step} && timeOut($self->{time_step}, $timeout{ai_route_unstuck}{timeout})) {
			# We tried to move for 3 seconds, but we are still on the same spot, decrease step size.
			# However, if $self->{step_index} was already 0, then that means we were almost at the destination (only 1 more step is needed).
			# But we got interrupted (by auto-attack for example). Don't count that as stuck.
			$self->{decreasing_step_index}++;
			$self->{step_index}--;
			if ($self->{step_index} > 0) {
				debug "Route $self->{actor} - not moving, decreasing step size to $self->{step_index}\n", "route" if Log::debugEnabled('route', 1);
				if ($stepsleft) {
					# If we still have more points to cover, walk to next point
					if ($self->{step_index} >= $stepsleft) {
						$self->{step_index} = $stepsleft - 1;
						$self->{lastStep} = 1;
					}
					@{$self->{next_pos}}{qw(x y)} = @{$solution->[$self->{step_index}]}{qw(x y)};
					$self->{time_step} = time;
					$self->setMove();
				}

			} else {
				# We're stuck
				my $msg = TF("Stuck at %s (%d,%d), while walking from (%d,%d) to (%d,%d).",
					$self->{dest}{map}->baseName, @{$self->{actor}{pos_to}}{qw(x y)},
					$current_calc_pos->{x}, $current_calc_pos->{y}, $self->{dest}{pos}{x}, $self->{dest}{pos}{y}
				);
				$msg .= T(" Teleporting to unstuck.") if ($config{$self->{actor}{configPrefix}.'teleportAuto_unstuck'});
				$msg .= "\n";
				warning $msg, "route";
				ai_useTeleport(1) if $config{$self->{actor}{configPrefix}.'teleportAuto_unstuck'};
				$self->setError(STUCK, T("Stuck during route."));
				Plugins::callHook('route', {status => 'stuck'});
			}

		} else {

			my $walk = 1;
			if ($config{route_teleport} == 2
				&& !$self->{isRandomWalk}
				&& !$self->{disableOnMapTeleport}
				&& !$field->isCity
				&& !existsInList($config{route_teleport_notInMaps}, $field->baseName)
				&& (!$config{route_teleport_maxTries} || $self->{teleportTries} <= $config{route_teleport_maxTries})) {
				my $minDist = $config{route_teleport_minDistance};

				if ($self->{mapChanged}) {
					undef $self->{sentTeleport};
					undef $self->{mapChanged};
				}

				if (!$self->{sentTeleport}) {
					my $dist = $stepsleft;
					debug "[Route] [Teleport] Distance to destination ($self->{dest}{pos}{x},$self->{dest}{pos}{y}) is $dist\n", "route" if Log::debugEnabled('route', 1);

					if ($dist > $minDist) {
						if ($dist > 0 && $config{route_teleport_maxTries} && $self->{teleportTries} >= $config{route_teleport_maxTries}) {
							debug "[Route] [Teleport] Teleported $config{route_teleport_maxTries} times on same-map route. Falling back to walking.\n", "route" if Log::debugEnabled('route', 1);
						} else {
							message TF("[Route] [Teleport] Attempting to teleport near destination (dist %s > max %s), try #%s\n", $dist, $minDist, ($self->{teleportTries} + 1)), "route";
							if (!canUseTeleport(1)) {
								$self->{disableOnMapTeleport} = 1;
							} else {
								ai_useTeleport(1);
								$walk = 0;
								$self->{sentTeleport} = 1;
								$self->{teleportTime} = time;
								$self->{teleportTries}++;
							}
						}
					}
				} elsif (timeOut($self->{teleportTime}, 4)) {
					debug "[Route] [Teleport] Unable to teleport; falling back to walking.\n", "route" if Log::debugEnabled('route', 1);
					$self->{disableOnMapTeleport} = 1;
				} else {
					$walk = 0;
				}
			}
			return unless $walk;


			# We're either starting to move or already moving, so send out more
			# move commands periodically to keep moving and updating our position
			my $begin = time;

			if ($self->{decreasing_step_index}) {
				if ($pos_changed) {
					debug "Route $self->{actor} - started moving again, increasing step size by $self->{decreasing_step_index} (from ".($self->{step_index})." to ".($self->{step_index}+$self->{decreasing_step_index}).")\n", "route" if Log::debugEnabled('route', 1);
					$self->{step_index} += $self->{decreasing_step_index};
					$self->{decreasing_step_index} = 0;
				} else {
					debug "Route $self->{actor} - won't increase step size because pos did not change ($current_pos->{x} $current_pos->{y})\n", "route" if Log::debugEnabled('route', 1);
				}
			}

			# Keep step_index as the persistent safeguard/unstuck step size.
			# Hook-driven route_step changes should only affect the move we send now.
			my $move_step_index = $self->{step_index};

			if ($move_step_index >= $stepsleft) {
				$move_step_index = $stepsleft - 1;
				$self->{lastStep} = 1;
			}

			if ($self->{anyDistFromGoal}) {
				my $step = $solution->[$move_step_index];
				# We are close enough to the destination
				if (exists $step->{closeToEnd} && $step->{closeToEnd}) {
					my $current_i = $move_step_index;
					while (1) {
						last if ($current_i == 0);
						last if ($solution->[($current_i-1)]{closeToEnd} == 0);
						$current_i--;
					}
					$move_step_index = $current_i;
				}
			}

			$move_step_index = 0 if $move_step_index < 0;

			debug "[Route] [$self->{loop}] step_index $self->{step_index} | move_step_index $move_step_index | lastStep $self->{lastStep} | self->{start} $self->{start}\n", 'route', 2 if Log::debugEnabled('route', 2);


			my $requested_move_step_index = $move_step_index;

			while ($move_step_index > 0) {
				my $candidate_pos = $solution->[$move_step_index];

				if (!$field->canMove($current_calc_pos, $candidate_pos)) {
					return if _trimMoveStepOrReset($self, $requested_move_step_index, \$move_step_index,
						"because we cannot move from ($current_calc_pos->{x} $current_calc_pos->{y}) to ($candidate_pos->{x}, $candidate_pos->{y})");
					next;
				}

				last if ($self->{lastStep});

				my $client_solution = get_client_solution($field, $current_calc_pos, $candidate_pos);
				if (!$client_solution || !@{$client_solution}) {
					return if _trimMoveStepOrReset($self, $requested_move_step_index, \$move_step_index,
						"because client solution from ($current_calc_pos->{x} $current_calc_pos->{y}) to ($candidate_pos->{x}, $candidate_pos->{y}) could not be simulated");
					next;
				}

				my @trusted_slice = @{$solution}[0 .. $move_step_index];
				my $max_deviation = _maxPathDeviation($client_solution, \@trusted_slice);
				#debug "[move_step_index $move_step_index] Route estimated deviation: $max_deviation\n", "route";

				if ($self->{trimm_dev_block}) {
					debug "Route $self->{actor} - skipping deviation trim check because trimm_dev_block is active.\n", "route", 2 if Log::debugEnabled('route', 2);
				} elsif ($max_deviation > ROUTE_CLIENT_PATH_MAX_DEVIATION) {
					return if _trimMoveStepOrReset($self, $requested_move_step_index, \$move_step_index,
						"because simulated client path would drift too far from trusted route (max deviation $max_deviation)");
					next;
				}

				last;
			}

			# Give plugins a chance to shrink the local move packet distance if the
			# client-side path to the lookahead cell would cut through danger.
			my %routeStepHookArgs = (
				task => $self,
				solution => $solution,
				current_pos => $current_pos,
				current_pos_to => $current_pos_to,
				current_calc_pos => $current_calc_pos,
				stepsleft => $stepsleft,
				config_route_step => $config{$self->{actor}{configPrefix}.'route_step'},
				route_step => $move_step_index,
			);
			Plugins::callHook('route_step', \%routeStepHookArgs);

			if ($self->{resetRoute}) {
				$self->resetRoute();
				delete $self->{resetRoute};
				$self->iterate();
				return;
			}

			if (defined $routeStepHookArgs{route_step} && $routeStepHookArgs{route_step} != $move_step_index) {
				debug "[Route] $self->{actor} - routeStepHookArgs changed step index ('$move_step_index' > '$routeStepHookArgs{route_step}') \n", "route", 2 if Log::debugEnabled('route', 2);
				if ($routeStepHookArgs{route_step} > $move_step_index) {
					Log::error "[Route] routeStepHookArgs{route_step} > move_step_index. This should never happen\n";
				}
				$move_step_index = $routeStepHookArgs{route_step};
			}
			
			if ($move_step_index >= $stepsleft) {
				$move_step_index = $stepsleft - 1;
				$self->{lastStep} = 1;
			}

			$self->{current_move_step_index} = $move_step_index;
			@{$self->{next_pos}}{qw(x y)} = @{$solution->[$move_step_index]}{qw(x y)};


			# But first, check whether the distance of the next point isn't abnormally large.
			# If it is, then we've moved to an unexpected place. This could be caused by auto-attack, for example.
			my %nextPos = (x => $self->{next_pos}{x}, y => $self->{next_pos}{y});

			if (!$field->canMove($current_calc_pos, \%nextPos)) {
				return _resetRouteForMoveSelection($self,
					"the distance of the next point is abnormally large ($current_calc_pos->{x} $current_calc_pos->{y} -> $nextPos{x} $nextPos{y})");
			}

				if ($self->{targetNpcPos}) {
					my $found = 0;
					foreach my $actor (@{$npcsList->getItems()}) {
						my $pos = $actor->{pos};
						next if ($actor->{statuses}->{EFFECTSTATE_BURROW});
						if ($pos->{x} == $self->{dest}{pos}{x} && $pos->{y} == $self->{dest}{pos}{y}) {
							if (defined $actor->{name}) {
								$found = 1;
								last;
							}
						}
					}
					if ($found) {
						debug "[Route] [targetNpcPos] Target npc is already on screen, ending movement.\n", "route" if Log::debugEnabled('route', 1);
						$self->setDone();
						return;
					}
					
				}
				
				my %hookArgs;
				$hookArgs{args} = $self;
				$hookArgs{pos} = $current_calc_pos;
				Plugins::callHook("route_before_move", \%hookArgs);
				return if ($hookArgs{return});
				
				if (!$self->{start} && $current_pos_to->{x} == $self->{next_pos}{x} && $current_pos_to->{y} == $self->{next_pos}{y}) {
					debug "[Route] Not sending next step ($self->{next_pos}{x}, $self->{next_pos}{y}) because our pos_to is the same as it.\n", "route", 2 if Log::debugEnabled('route', 2);
					if ($self->{lastStep} == 1 && !$self->{sendAttackWithMove} && $self->{meetingSubRoute}) {
						debug "[Route] Also ending task now ang giving back control to AI::Attack.\n", "route" if Log::debugEnabled('route', 1);
						Plugins::callHook('route', {status => 'success'});
						$self->setDone();
					}
					return;
				}
				
                if ($self->{actor}->isa('Actor::You') && $self->{actor}{slaves}) {
					my $slave = AI::SlaveManager::mustWaitMinDistance();
					if (defined $slave) {
						debug TF("Waiting for slave %s before next step.\n", $slave), 'route', 2 if Log::debugEnabled('route', 2);
						return;
					}
				}

				if ($self->{start} || ($self->{last_pos}{x} != $current_pos->{x} || $self->{last_pos}{y} != $current_pos->{y})) {
					$self->{time_step} = time;
				}

				$self->{start} = 0;

				@{$self->{last_pos}}{qw(x y)} = @{$current_pos}{qw(x y)};
				@{$self->{last_pos_to}}{qw(x y)} = @{$current_pos_to}{qw(x y)};
				@{$self->{last_current_calc_pos}}{qw(x y)} = @{$current_calc_pos}{qw(x y)};

				debug "Route $self->{actor} at ($current_calc_pos->{x} $current_calc_pos->{y}) - next step moving to ($self->{next_pos}{x}, $self->{next_pos}{y}), index $move_step_index, $stepsleft steps left\n", "route" if Log::debugEnabled('route', 1);
				
				my %routeSetMoveHookArgs = (
					task => $self,
					actor => $self->{actor},
					current_pos => $current_pos,
					current_pos_to => $current_pos_to,
					current_calc_pos => $current_calc_pos,
					next_pos => $self->{next_pos},
					move_step_index => $move_step_index,
					stepsleft => $stepsleft,
				);
				Plugins::callHook('route_setMove', \%routeSetMoveHookArgs);
				$self->setMove();
			}
		$self->{route_out_time} = time;
	} else {
		# This statement should never be reached.
		debug "Unexpected route stage [".$self->{stage}."] occured.\n", "route" if Log::debugEnabled('route', 1);
		$self->setError(UNEXPECTED_STATE, "Unexpected route stage [".$self->{stage}."] occured.\n");
	}
}

sub setMove {
	my ($self) = @_;
	
	my $task = new Task::Move(
		actor => $self->{actor},
		x => $self->{next_pos}{x},
		y => $self->{next_pos}{y}
	);
	
	if ($self->{lastStep} == 1 && $self->{attackID} && $self->{sendAttackWithMove}) {
		$task->{sendAttack} = 1;
		$task->{attackID} = $self->{attackID};
	} else {
		$task->{sendAttack} = 0;
	}
	
	$self->setSubtask($task);
	$self->iterate();
}

sub resetRoute {
	my ($self) = @_;
	$self->{solution} = [];
	$self->{stage} = CALCULATE_ROUTE;
}

sub bestSolutionAnchorIndex {
	my ($self, $solution, $max_index, $pos) = @_;

	$max_index = $#{$solution} if $max_index > $#{$solution};
	my ($best_index, $best_dist) = (0, undef);

	for my $i (0 .. $max_index) {
		my $dist = adjustedBlockDistance($solution->[$i], $pos);
		if (!defined $best_dist || $dist < $best_dist) {
			$best_dist = $dist;
			$best_index = $i;
			last if $best_dist == 0;
		}
	}

	#my $displacedist = adjustedBlockDistance($solution->[0], $pos);
	#debug "[Route trimm] calc_pos is    ($pos->{x} $pos->{y}) >> best_index is [$best_index]\n", "route";
	#debug "[Route trimm] Solution[0] is ($solution->[0]{x}, $solution->[0]{y}) >> dist $displacedist\n", "route";
	#debug "[Route trimm] Solution[i] is ($solution->[$best_index]{x}, $solution->[$best_index]{y}) >> dist $best_dist\n", "route";

	debug "[Route] [loop $self->{loop}] [start $self->{start}] Current drift is [$best_dist] Sol [$solution->[$best_index]{x} $solution->[$best_index]{y}] x [$pos->{x} $pos->{y}] Pos\n", "route", 2 if Log::debugEnabled('route', 2);

	return ($best_index, $best_dist || 0);
}

sub _maxPathDeviation {
	my ($path_a, $path_b) = @_;
	return 0 if !$path_a || !$path_b || !@{$path_a} || !@{$path_b};

	my $max_index_a = $#{$path_a};
	my $max_index_b = $#{$path_b};
	my $smaller = $max_index_a > $max_index_b ? $max_index_b : $max_index_a;

	my $max_dev = 0;

	foreach my $index (0..$smaller) {
		my $cell_a = $path_a->[$index];
		my $cell_b = $path_b->[$index];
		my $dist = blockDistance($cell_a, $cell_b);
		if ($dist > $max_dev) {
			$max_dev = $dist;
		}
	}

	return $max_dev;
}

sub _resetRouteForMoveSelection {
	my ($self, $reason) = @_;
	debug "Route $self->{actor} - movement interrupted: reset route ($reason)\n", "route" if Log::debugEnabled('route', 1);
	$self->resetRoute();
	$self->iterate();
	return 1;
}

sub _trimMoveStepOrReset {
	my ($self, $requested_move_step_index, $move_step_index_ref, $reason) = @_;

	debug "Route $self->{actor} - trimming down move_step_index from $$move_step_index_ref to (".($$move_step_index_ref - 1).") $reason\n", "route", 2 if Log::debugEnabled('route', 2);
	$$move_step_index_ref--;

	if (($requested_move_step_index - $$move_step_index_ref) >= ROUTE_CLIENT_PATH_RESET_TRIM_STEPS) {
		$self->{trimm_dev_block} = 1;
		return _resetRouteForMoveSelection($self, "had to trim down $requested_move_step_index to $$move_step_index_ref while selecting next move");
	}

	return 0;
}

##
# boolean Task::Route->getRoute(Array* solution, Field field, Hash* start, Hash* dest, [boolean avoidWalls = true], [int randomFactor = 0], [boolean useManhattan = false], [boolean liveRoute = false], [boolean addLimits = false])
# $solution: The route solution will be stored in here.
# field: the field on which a route must be calculated.
# start: The is the start coordinate.
# dest: The destination coordinate.
# avoidWalls: 0 if you don't want to avoid walls on route.
# randomFactor: additional random penalty added to each expanded neighbor.
# useManhattan: 1 to use the client's Manhattan heuristic instead of the diagonal heuristic.
# liveRoute: 1 if it is a live calculation (intends to be walked in the live $field)
# addLimits: 1 if the route search bounds should be narrowed around start and destination.
# Returns: 1 if the calculation succeeded, 0 if not.
#
# Calculate how to walk from $start to $dest on field $field, or check whether there
# is a path from $start to $dest on field $field.
#
# If $solution is given, then the blocks you have to walk on in order to get to $dest
# are stored in there.
#
# This function is a convenience wrapper function for the stuff
# in Utils/PathFinding.pm
sub getRoute {
	my ($class, $solution, $field, $start, $dest, $avoidWalls, $randomFactor, $useManhattan, $liveRoute, $addLimits) = @_;
	assertClass($field, 'Field') if DEBUG;

	my $dest_has_x = exists $dest->{x} && defined $dest->{x} && $dest->{x} ne '';
	my $dest_has_y = exists $dest->{y} && defined $dest->{y} && $dest->{y} ne '';
	my $start_has_x = exists $start->{x} && defined $start->{x} && $start->{x} ne '';
	my $start_has_y = exists $start->{y} && defined $start->{y} && $start->{y} ne '';
	if (!$dest_has_x || !$dest_has_y || !$start_has_x || !$start_has_y) {
		my $missing = join(', ',
			(!$start_has_x ? 'start.x' : ()),
			(!$start_has_y ? 'start.y' : ()),
			(!$dest_has_x ? 'dest.x' : ()),
			(!$dest_has_y ? 'dest.y' : ())
		);
		my $fieldName = $field->baseName;
		Log::error "[getRoute] Called with invalid coordinates on field $fieldName. Missing '$missing'.\n";
		Misc::print_callers();
		@{$solution} = () if ($solution);
		return 0;
	}

	# The exact destination may not be a spot that we can walk on.
	# So we find a nearby spot that is walkable.
	my %start = %{$start};
	my %dest = %{$dest};

	my $closest_start = $field->closestWalkableSpot(\%start, 1);
	my $closest_dest = $field->closestWalkableSpot(\%dest, 1);
	$closest_dest = $field->closestWalkableSpot(\%dest, 10) if(!$closest_dest); # can't find a closest walkable spot

	if (!defined $closest_start || !defined $closest_dest) {
		my $fieldName = $field->baseName;
		my $invalid_coords = join(', ',
			(!defined $closest_start ? "closest walkable spot to start ($start->{x}, $start->{y})" : ()),
			(!defined $closest_dest ? "closest walkable spot to dest ($dest->{x}, $dest->{y})" : ())
		);
		Log::error "[getRoute] Called with no valid closest coordinates on field $fieldName ($start->{x}, $start->{y}) to ($dest->{x}, $dest->{y}). Invalid coordinates: $invalid_coords\n";
		Misc::print_callers();
		return 0;
	}

	my %path_args;
	$path_args{self} = $class;
	$path_args{liveRoute} = $liveRoute;

	$path_args{start} = $closest_start;
	$path_args{dest} = $closest_dest;

	$path_args{field} = $field;

	$path_args{avoidWalls} = $avoidWalls;
	$path_args{randomFactor} = $randomFactor;
	$path_args{useManhattan} = $useManhattan;

	if ($addLimits) {
		my ($min_x, $max_x, $min_y, $max_y) = getLimits($path_args{field}, $path_args{start}, $path_args{dest});
		$path_args{min_x} = $min_x if defined $min_x;
		$path_args{max_x} = $max_x if defined $max_x;
		$path_args{min_y} = $min_y if defined $min_y;
		$path_args{max_y} = $max_y if defined $max_y;
	}

	Plugins::callHook('getRoute' => \%path_args);

	my $pathfinding = new PathFinding();
	my %reset_args = (
		field => $path_args{field},
		start => $path_args{start},
		dest  => $path_args{dest},
		avoidWalls => $path_args{avoidWalls},
		randomFactor => $path_args{randomFactor},
		useManhattan => $path_args{useManhattan},
		getRoute => 1
	);

	foreach my $option (qw(weight_map customWeights secondWeightMap timeout width height min_x max_x min_y max_y)) {
		$reset_args{$option} = $path_args{$option} if exists $path_args{$option};
	}

	# Calculate path
	$pathfinding->reset(%reset_args);
	return undef if (!$pathfinding);

	my $ret;
	if ($solution) {
		$ret = $pathfinding->run($solution);
	} else {
		$ret = $pathfinding->runcount();
	}

	return ($ret >= 0 ? 1 : 0);
}

sub mapChanged {
	my (undef, undef, $holder) = @_;
	my $self = $holder->[0];
	$self->{mapChanged} = 1;
}

1;
