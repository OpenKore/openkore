package XKore2MapServerTest;

use strict;
use Test::More;
use Actor::You;
use Actor::Player;
use Actor::NPC;
use Actor::Monster;
use Actor::Portal;
use Actor::Pet;
use Actor::Party;
use Actor::Item;
use ActorList;
use InventoryList;
use Network::MessageTokenizer;
use Network::Receive;
use FileParsers;
use Base::Ragnarok::CharServer;
use Base::Ragnarok::SessionStore;
use Network::XKore2::MapServer;
use Globals qw(
	$char $field $questList $hotkeyList @skillsID @itemsID %items
	$portalsList $npcsList $monstersList $playersList $petsList
	@friendsID %friends %pet @partyUsersID %spells
	@venderListsID %venderLists @chatRoomsID %chatRooms
	$packetParser %config
);

{
	package XKore2MapServerTest::MockClient;
	sub new {
		my ($class, $session) = @_;
		return bless {
			session => $session,
			sent    => '',
			closed  => 0,
		}, $class;
	}
	sub send {
		my ($self, $data) = @_;
		$self->{sent} .= $data if defined $data;
	}
	sub close {
		my ($self) = @_;
		$self->{closed} = 1;
	}
}

sub start {
	local $Globals::config{XKore_silent} = 1;
	local $Settings::welcomeText = 'Welcome';

	my %saved_rpackets = %Globals::rpackets;
	FileParsers::parseRecvpackets('../../tables/ROla/recvpackets.txt', \%Globals::rpackets);

	my $sessionStore = Base::Ragnarok::SessionStore->new();
	my $mapServer = Network::XKore2::MapServer->new(
		host         => '127.0.0.1',
		port         => 0,
		serverType   => 'ROla',
		rpackets     => \%Globals::rpackets,
		sessionStore => $sessionStore,
	);
	ok($mapServer, 'XKore2 MapServer created');

	local $Globals::packetParser = Network::Receive->create(undef, 'ROla');
	$Globals::packetParser->{xkore2_exp_switch} = '0ACB';
	$Globals::packetParser->{friendListEntrySize} = 32;

	local $Globals::char = Actor::You->new();
	$char = $Globals::char;
	$char->{ID} = pack('V', 2000001);
	$char->{name} = 'Tester';
	$char->{walk_speed} = 0.15;
	$char->{hp} = 100;
	$char->{hp_max} = 200;
	$char->{sp} = 50;
	$char->{sp_max} = 80;
	$char->{points_skill} = 3;
	$char->{weight} = 10;
	$char->{weight_max} = 200;
	$char->{attack_delay} = 150;
	$char->{attack_range} = 1;
	$char->{weapon} = 1101;
	$char->{shield} = 2101;
	$char->{arrow} = pack('v', 2);
	$char->{exp} = 5000000000;
	$char->{exp_max} = 9000000000;
	$char->{exp_job} = 123456;
	$char->{exp_job_max} = 654321;
	$char->{spirits} = 3;
	$char->{look} = { head => 1, body => 2 };
	$char->{statuses} = { EFST_BLESSING => 1 };
	$char->{guildID} = pack('V', 42);
	$char->{guild} = {
		name           => 'TestGuild',
		emblem         => 7,
		mode           => 1,
		notice_subject => 'Notice Subj',
		notice         => 'Notice Body',
	};
	$char->{party} = {
		joined => 1,
		name   => 'TestParty',
		users  => {},
	};
	$char->{denyPartyInvites} = 1;
	$char->{show_eq} = 1;
	$char->{misc_config} = { 1 => 1 };
	$char->{unread_rodex} = 1;
	$char->{hotkeys} = {
		rotate => 0,
		tabs   => {
			0 => [ { type => 1, ID => 28, lv => 10 } ],
		},
	};
	$char->{eqswitch_entries} = [ { index => pack('v', 2), position => 16 } ];

	my $inv_item1 = Actor::Item->new();
	$inv_item1->{ID} = pack('v', 2);
	$inv_item1->{nameID} = 501;
	$inv_item1->{name} = 'Red Potion';
	$inv_item1->{type} = 0;
	$inv_item1->{amount} = 5;
	$inv_item1->{identified} = 1;
	$char->inventory->add($inv_item1);

	my $inv_item2 = Actor::Item->new();
	$inv_item2->{ID} = pack('v', 3);
	$inv_item2->{nameID} = 1101;
	$inv_item2->{name} = 'Sword';
	$inv_item2->{type} = 4;
	$inv_item2->{type_equip} = 2;
	$inv_item2->{equipped} = 2;
	$inv_item2->{identified} = 1;
	$inv_item2->{upgrade} = 7;
	$char->inventory->add($inv_item2);

	@Globals::skillsID = ('AL_HEAL');
	$char->{skills}{AL_HEAL} = {
		ID => 28, targetType => 16, lv => 10, sp => 40, range => 9, up => 0, lv2 => 10
	};

	$Globals::field = { map_property => { switch => '099B', type => 0, info_table => pack('V', 0) } };
	$Globals::questList = {
		1001 => {
			active => 1,
			time_start => 0,
			time_expire => 0,
			missions => {
				1002 => {
					hunt_id => 1, hunt_id_cont => 0, mob_type => 0, mob_id => 1002,
					min_level => 1, max_level => 99, mob_count => 3, mob_goal => 10,
					mob_name_original => 'Poring',
				},
			},
		},
	};

	local $Globals::playersList = ActorList->new('Actor::Player');
	$playersList = $Globals::playersList;
	my $p = Actor::Player->new();
	$p->{ID} = pack('V', 2000002);
	$p->{charID} = pack('V', 102);
	$p->{name} = 'OtherPlayer';
	$p->{pos_to} = { x => 150, y => 150 };
	$p->{look} = { head => 0, body => 4 };
	$p->{walk_speed} = 0.15;
	$p->{jobID} = 4001;
	$p->{lv} = 99;
	$playersList->add($p);

	local $Globals::npcsList = ActorList->new('Actor::NPC');
	local $Globals::monstersList = ActorList->new('Actor::Monster');
	local $Globals::portalsList = ActorList->new('Actor::Portal');
	local $Globals::petsList = ActorList->new('Actor::Pet');
	$npcsList = $Globals::npcsList;
	$monstersList = $Globals::monstersList;
	$portalsList = $Globals::portalsList;
	$petsList = $Globals::petsList;

	@Globals::itemsID = (pack('V', 9001));
	%Globals::items = (
		$Globals::itemsID[0] => { nameID => 501, pos => { x => 152, y => 152 }, amount => 2 },
	);

	my $spellID = pack('V', 8001);
	push @Globals::skillsID, $spellID;
	%Globals::spells = (
		$spellID => { sourceID => $char->{ID}, pos => { x => 151, y => 151 }, type => 0x86, range => 1, fail => 0 },
	);

	my $partyMemberID = pack('V', 2000003);
	@Globals::partyUsersID = ($partyMemberID);
	my $pm = Actor::Party->new();
	$pm->{name} = 'PartyMate';
	$pm->{map} = 'prontera.gat';
	$pm->{admin} = 1;
	$pm->{online} = 1;
	$pm->{hp} = 50;
	$pm->{hp_max} = 100;
	$char->{party}{users}{$partyMemberID} = $pm;

	@Globals::friendsID = (0);
	%Globals::friends = (
		0 => { accountID => pack('V', 2000004), charID => pack('V', 104), name => 'BestFriend', online => 1 },
	);

	@Globals::venderListsID = (pack('V', 2000005));
	%Globals::venderLists = (
		$Globals::venderListsID[0] => { title => 'Cheap Potions' },
	);

	@Globals::chatRoomsID = (pack('V', 7001));
	%Globals::chatRooms = (
		$Globals::chatRoomsID[0] => { ownerID => pack('V', 2000006), limit => 20, num_users => 1, public => 1, title => 'Chat' },
	);

	%Globals::pet = (
		ID => pack('V', 6001), name => 'PoringPet', renameflag => 0, level => 1,
		hungry => 80, friendly => 900, accessory => 0, type => 1002,
	);
	$Globals::statusHandle{10} = 'EFST_BLESSING';

	my $client = XKore2MapServerTest::MockClient->new({
		accountID => pack('V', 2000001),
		dummy     => 0,
	});
	my $args = {};
	$mapServer->map_loaded($args, $client);

	is($args->{mangle}, 2, 'map_loaded mangles original packet');
	ok(!$client->{closed}, 'client was not closed');
	ok(length($client->{sent}) > 0, 'map_loaded emitted packets');

	my $tokenizer = Network::MessageTokenizer->new($mapServer->getRecvPackets());
	$tokenizer->add($client->{sent}, 1);
	my %seen;
	my @unknown;
	while (my $pkt = $tokenizer->readNext()) {
		my $sw = Network::MessageTokenizer::getMessageID($pkt);
		$seen{$sw}++;
		push @unknown, $sw unless exists $mapServer->{recvPacketParser}{packet_list}{$sw};
	}
	is_deeply(\@unknown, [], 'all emitted packets exist in recvPacketParser packet_list');
	is(length($tokenizer->getBuffer()), 0, 'no trailing unparsed bytes left in stream');

	for my $expected_sw (qw(
		0B32 01D7 013A 00B0 00BD 0141 009C 0229 0983 01D0 0ACB 0B20
		09FF 0B08 0B09 0B0A 0B0B 013C 0A9B 099B 009D 08C7 0131 00D7
		0201 0206 0AE5 080E 016C 016F 01A4 01A2 0AFF 02C9 02DA 02D9 09E7
	)) {
		ok($seen{$expected_sw}, "emitted expected packet $expected_sw");
	}
	%Globals::rpackets = %saved_rpackets;
	@Globals::skillsID = ();
	undef $Globals::field;
	undef $Globals::questList;
	@Globals::itemsID = ();
	%Globals::items = ();
	%Globals::spells = ();
	@Globals::partyUsersID = ();
	@Globals::friendsID = ();
	%Globals::friends = ();
	@Globals::venderListsID = ();
	%Globals::venderLists = ();
	@Globals::chatRoomsID = ();
	%Globals::chatRooms = ();
	%Globals::pet = ();
	delete $Globals::statusHandle{10};
}

1;
