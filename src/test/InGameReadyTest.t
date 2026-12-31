#!/usr/bin/env perl
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package InGameReadyTest;

use strict;
use Test::More;
use Globals;
use Network::Receive;
use Network::MessageTokenizer;
use Actor::You;
use Plugins;

sub version { 0 }
sub setState { $_[0]{state} = $_[1] }
sub getState { $_[0]{state} }
sub serverAlive { $_[0]{alive} }
sub sendMapLoaded {}
sub sendSync {}
sub sendGuildRequestInfo {}

$net = $messageSender = bless {alive => 1}, __PACKAGE__;
$masterServer = {serverType => 0};
$config{char} = 0;
$chars[0] = Actor::You->new;
my $receiver = Network::Receive->create($net, 0);
local *main::initMapChangeVars = sub { $char->inventory->onMapChange() };
my @events;
my $hooks = Plugins::addHooks(
	['in_game', sub { push @events, 'login' }],
	['in_game_ready', sub { push @events, [$char->{luk_bonus}, $char->cart->items_max] }],
);

my $login = pack('v V a3 C2', 0x0073, 1, "\0" x 3, 5, 5);
my $stats = pack('v', 0x00BD) . ("\0" x 42);
my $bonus = pack('v V3', 0x0141, 18, 5, 2);
my $sync = pack('v V', 0x007F, 1);
my $stream = Network::MessageTokenizer->new({
	'0073' => {length => 11}, '00BD' => {length => 44}, '0141' => {length => 14},
	'007F' => {length => 6}, '0B08' => {length => -1}, '0B0B' => {length => 4},
	'0121' => {length => 14},
});
sub receive {
	$stream->add(join '', @_);
	$receiver->process($stream, $receiver);
}

receive($sync, $login, pack('v V3', 0x0141, 13, 5, 0), $sync);
is_deeply(\@events, ['login'], 'early status updates and sync do not complete login');
receive($stats, $bonus, substr($sync, 0, 5));
is_deeply(\@events, ['login'], 'waits for the whole sync reply');
receive(substr($sync, 5), $sync, $stats, $sync);
is_deeply(\@events, ['login', [2, 0]], 'empty legacy inventory without a cart completes once');

@events = ();
$masterServer->{itemListType} = 1;
receive($login, pack('v v C x', 0x0B08, 6, 0), $stats, $bonus, $sync);
is_deeply(\@events, ['login'], 'an open inventory list prevents readiness even after a stat update');
receive(pack('v C2', 0x0B0B, 0, 0));
receive(pack('v v C x', 0x0B08, 6, 1), $stats, $bonus, $sync);
is_deeply(\@events, ['login'], 'an open cart list prevents readiness');
receive(pack('v C2', 0x0B0B, 1, 0), pack('v3 V2', 0x0121, 0, 100, 0, 80000), $sync, $sync);
is_deeply(\@events, ['login', [2, 100]], 'new login with an empty cart completes once');

@events = ();
receive($login, $stats, $bonus);
$net->{alive} = 0;
receive($sync);
is_deeply(\@events, ['login'], 'a buffered reply after disconnect cannot signal readiness');
Plugins::delHooks($hooks);
done_testing();
