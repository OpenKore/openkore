use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Encode qw(encode);
use Globals;
use Misc;
use Plugins;
use Network::Receive;
use Network::MessageTokenizer;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
{ package Local::PassiveNetwork; sub version { 0 } sub getState { 0 } }
$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {}, 'Local::PassiveNetwork';
my $receiver = Network::Receive->create($Globals::net, 'ROza');
my $handler = $receiver->{packet_list}{'02FC'};
ok($handler, 'ROza recognizes Megaphone broadcasts');
if ($handler) {
    is($handler->[0], 'roza_megaphone', 'dispatches the ROza Megaphone handler');
    my $sender = 'TestPlayer';
    my $body = encode('UTF-8', 'Boa tarde, coração!');
    my $token = "\x1cABCD\x1d$sender\x1d$body\x1c";
    my $frame = pack('v v a20 Z24', 0x02FC, 49 + length($token), '', $sender) . $token . "\0";
    my @values = unpack("x2 $handler->[1]", $frame);
    my %data; @data{@{$handler->[2]}} = @values;
    is($data{len}, length($frame), 'reads frame length');
    is($data{sender}, $sender, 'reads the fixed sender field at byte 24');
    is($data{message}, $token, 'keeps the localized announcement and its parameters');
    my $tokenizer = Network::MessageTokenizer->new({'02FC' => {length => -1}, '00B0' => {length => 8}});
    $tokenizer->add(substr($frame, 0, 17));
    ok(!defined $tokenizer->readNext(), 'waits for a fragmented announcement');
    my $following = pack('v', 0x00B0) . ("\0" x 6);
    $tokenizer->add(substr($frame, 17) . $following);
    is($tokenizer->readNext(), $frame, 'reassembles the announcement');
    is($tokenizer->readNext(), $following, 'preserves the next packet');
    my @events;
    my $translate = Plugins::addHook('bytesToString', sub { ${$_[1]{string}} = "$sender: Boa tarde!" if ${$_[1]{string}} eq $token });
    my $hook = Plugins::addHook('packet_sysMsg', sub { push @events, { %{$_[1]} } });
    my $ok = eval { $receiver->parse($frame, $receiver); 1 };
    ok($ok, 'actual receiver handles the translated announcement') or diag($@);
    is($events[0]{Msg}, "$sender: Boa tarde!", 'system chat displays translated sender and message');
    $receiver->parse(substr($frame, 0, -1), $receiver);
    is(scalar @events, 1, 'does not emit a truncated announcement');
    Plugins::delHook($translate); Plugins::delHook($hook);
    SKIP: {
        my $base = $ENV{ROZA_TRANSLATOR_DIR} || '';
        my $plugin = "$base/ROzaTranslator.pl";
        my $dictionary = "$base/dictionaries/en.json";
        skip 'real ROzaTranslator and dictionary unavailable', 3 unless -f $plugin && -f $dictionary;
        my $dir = tempdir(CLEANUP => 1);
        make_path("$dir/dictionaries");
        copy($plugin, "$dir/ROzaTranslator.pl") or die $!;
        copy($dictionary, "$dir/dictionaries/en.json") or die $!;
        $Globals::config{master} = 'Synthetic ROza';
        $Globals::masterServers{'Synthetic ROza'} = {serverType => 'ROza'};
        $Globals::masterServer->{serverEncoding} = 'Western';
        Plugins::load("$dir/ROzaTranslator.pl");
        my $actual_token = "\x1cQQ0D\x1d$sender\x1dBoa tarde!\x1c";
        my $actual_frame = pack('v v a20 Z24', 0x02FC, 49 + length($actual_token), '', $sender) . $actual_token . "\0";
        my @actual; my $actual_hook = Plugins::addHook('packet_sysMsg', sub { push @actual, { %{$_[1]} } });
        my $actual_ok = eval { $receiver->parse($actual_frame, $receiver); 1 };
        ok($actual_ok, 'actual translator processes the real shout template') or diag($@);
        is($actual[0]{Msg}, "${sender}'s shout: Boa tarde!", 'actual dictionary produces the expected sender and message');
        is(scalar @actual, 1, 'actual translator emits one announcement');
        Plugins::delHook($actual_hook); Plugins::unload('ROzaTranslator');
    }
    SKIP: {
        my $root = $ENV{ROZA_TRANSLATOR_DIR} || '';
        my $plugin = "$root/ROzaTranslator.pl";
        my $base = "$root/dictionaries";
        skip 'three ROzaTranslator dictionaries unavailable', 6 unless -f $plugin && !grep { !-f "$base/$_.json" } qw(en pt es);
        my $dir = tempdir(CLEANUP => 1);
        make_path("$dir/dictionaries");
        copy($plugin, "$dir/ROzaTranslator.pl") or die $!;
        for my $language (qw(en pt es)) { copy("$base/$language.json", "$dir/dictionaries/$language.json") or die $! }
        $Globals::config{master} = 'Synthetic ROza';
        $Globals::masterServers{'Synthetic ROza'} = {serverType => 'ROza'};
        $Globals::masterServer->{serverEncoding} = 'UTF-8';
        my @messages;
        my $hook = Plugins::addHook('packet_sysMsg', sub { push @messages, $_[1]{Msg} });
        for my $language (qw(en pt es)) {
            open my $ini, '>:raw', "$dir/ROzaTranslator.ini" or die $!;
            print {$ini} "[translator]\nlanguage = $language\n"; close $ini;
            if ($language eq 'en') { Plugins::load("$dir/ROzaTranslator.pl") } else { Plugins::reload('ROzaTranslator') }
            my $body = encode('UTF-8', 'Olá, coração!');
            my $localized = "\x1cQQ0D\x1d$sender\x1d$body\x1c";
            my $localized_frame = pack('v v a20 Z24', 0x02FC, 49 + length($localized), '', $sender) . $localized . "\0";
            $receiver->parse($localized_frame, $receiver);
            like($messages[-1], qr/\Q$sender\E/, "$language preserves sender");
            like($messages[-1], qr/Olá, coração!/, "$language preserves UTF-8 message");
        }
        Plugins::delHook($hook); Plugins::unload('ROzaTranslator');
    }
}
my $table = "$RealBin/../../tables/kRO/ZeroAmericas/recvpackets.txt";
if (open my $fh, '<', $table) { my $data = do { local $/; <$fh> }; like($data, qr/^02FC\s+-1\s*$/m, 'Megaphone has variable framing') }
else { fail('ROza packet table exists') }
done_testing();
