use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";

package StatusMessagesTest;

use strict;
use warnings;
use Test::More;
use Misc;
use Globals;
use Network::Receive;
use Plugins;
use Settings qw(%sys);
use TaskManager;

sub version { 0 }
sub getState { Network::IN_GAME }

my $receiver = Network::Receive->create(undef, 0);
my $tokenizer = Network::MessageTokenizer->new({'0196' => {length => 9}, '0983' => {length => 29}});
$net = bless {}, __PACKAGE__;
$accountID = pack 'V', 42;
$char = bless {ID => $accountID}, 'Actor::You';
$taskManager = TaskManager->new;
local @statusHandle{10, 12} = qw(EFST_BLESSING EFST_INC_AGI);
local @statusName{qw(EFST_BLESSING EFST_INC_AGI)} = ('Blessing', 'Increase Agility');
local $sys{groupStatusMessages} = 1;

my (@messages, @hooks);
no warnings 'redefine';
local *Log::processMsg = sub {
	push @messages, $_[1] if $_[2] eq 'parseMsg_statuslook';
};
my $hook = Plugins::addHook('Actor::setStatus::change', sub {
	push @hooks, [$_[1]{handle}, $_[1]{flag}, scalar @messages];
});

my $bless = pack 'v v a4 C V5', 0x0983, 10, $accountID, 1, 30000, 30000, 0, 0, 0;
my $agi = pack 'v v a4 C', 0x0196, 12, $accountID, 1;
my $end = pack 'v v a4 C', 0x0196, 10, $accountID, 0;
$tokenizer->add($bless . $agi . $agi . $end);
my @packets = $receiver->process($tokenizer, $receiver);
is_deeply(\@packets, [$bless, $agi, $agi, $end], 'forwarded packets are unchanged');
is_deeply(\@hooks, [
	['EFST_BLESSING', 1, 0], ['EFST_INC_AGI', 1, 0], ['EFST_INC_AGI', 1, 0], ['EFST_BLESSING', 0, 0]
], 'all changes reach hooks before display');
is_deeply(\@messages, [
	"You are now: Blessing (Duration: 30s), Increase Agility\n",
	"You are again: Increase Agility\n", "You are no longer: Blessing\n"
], 'consecutive changes keep their order, durations and verbs');

@messages = @hooks = ();
local $config{squelchStatusesAgain} = 'EFST_WEIGHTOVER90, efst_weightover50';
for my $handle (qw(MAPTYPE_FIELD EFST_WEIGHTOVER50)) {
	$char->setStatus($handle, $_) for (1, 1, 0, 0);
}
is_deeply(\@messages, [
	"You are now: MAPTYPE_FIELD\n", "You are no longer: MAPTYPE_FIELD\n",
	"You are now: EFST_WEIGHTOVER50\n", "You are no longer: EFST_WEIGHTOVER50\n"
], 'only refreshes are hidden and redundant removals stay silent');
is(scalar @hooks, 6, 'hidden refreshes still fire hooks');

@messages = @hooks = ();
local $config{squelchStatuses} = 'EFST_BLESSING';
my $member = {name => 'Member'};
$char->{party} = {joined => 1, users => {$accountID => $member}};
$char->setStatus('EFST_BLESSING', 1, 5000);
is($char->{statuses}{EFST_BLESSING}{tick}, 5000, 'hidden status retains its timer');
ok($member->{statuses}{EFST_BLESSING}, 'party receives hidden status');
$char->setStatus('EFST_BLESSING', 0);
ok(!$member->{statuses}{EFST_BLESSING} && !$char->statusActive('EFST_BLESSING'), 'hidden status expires normally');
is(scalar @hooks, 2, 'both hidden changes reach hooks');
is_deeply(\@messages, [], 'full squelch also hides removal');

my $failure = Plugins::addHook('packet/actor_status_active', sub { die "packet failure\n" });
$tokenizer->add($agi);
eval { $receiver->process($tokenizer, $receiver) };
is($@, "packet failure\n", 'packet errors propagate');
Plugins::delHook($failure);
is_deeply(\@messages, ["You are again: Increase Agility\n"], 'error flushes pending output once');

@messages = @hooks = ();
$sys{groupStatusMessages} = 0;
$tokenizer->add($agi . $agi);
$receiver->process($tokenizer, $receiver);
is_deeply([map { $_->[2] } @hooks], [1, 2], 'disabled grouping prints each message before its hook');
Plugins::delHook($hook);
done_testing();
