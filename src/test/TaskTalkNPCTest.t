#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

# Unit test for Task::TalkNPC
package TaskTalkNPCTest;

use strict;
use Test::More;

use Task::TalkNPC;

our @taskHooks = qw(
	npc_talk
	packet/npc_talk_continue
	npc_talk_done
	npc_talk_responses
	packet/npc_talk_number
	packet/npc_talk_text
	packet/npc_store_begin
	packet/npc_store_info
	packet/npc_sell_list
	packet/cash_dealer
);

sub start {
	note "### Starting " . __PACKAGE__;
	testBasicUsage();
	testSetTargetMethod();
	testHandleNPCTalkMethod();
}

sub testBasicUsage {
	note "Testing basic usage...";
	my $task = Task::TalkNPC->new;
	for (@taskHooks) {
		ok(!Plugins::hasHook($_), "There should be no hooks before task activation");
	}
	$task->activate;
	for (@taskHooks) {
		ok(Plugins::hasHook($_), "There should be hooks after task activation");
	}
	$task->stop;
	for (@taskHooks) {
		ok(!Plugins::hasHook($_), "There should be no hooks after the task was stopped");
	}
}

sub testSetTargetMethod {
	note "Testing setTarget() method API...";
	my $task = Task::TalkNPC->new;
	can_ok($task, 'setTarget');
	my $actor = Actor::Unknown->new("\0\0\0\0");
	$task->setTarget($actor);
	is($task->{target}, $actor);
}

sub testHandleNPCTalkMethod {
	note "Testing handleNPCTalk() method API...";
	my $task = Task::TalkNPC->new;
	can_ok($task, 'handleNPCTalk');
	my $actor = Actor::Unknown->new("\0\0\0\0");
	$task->handleNPCTalk($actor, [$task]);
}

TaskTalkNPCTest->start();
Test::More::done_testing();
