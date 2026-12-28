#########################################################################
#  OpenKore - X-Kore Mode 2
#  Copyright (c) 2007 OpenKore developers
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
##
# MODULE DESCRIPTION: Map server implementation.

package Network::XKore2::MapServer;

use strict;
use Scalar::Util qw(weaken);
use Math::BigInt;
use Globals qw(
	$char $field %statusHandle @skillsID @itemsID %items
	$portalsList $npcsList $monstersList $playersList $petsList
	@friendsID %friends %pet @partyUsersID %spells
	@chatRoomsID %chatRooms @venderListsID %venderLists $hotkeyList
	%config $questList $incomingMessages $masterServer $messageSender
	%cashShop
);
use Base::Ragnarok::MapServer;
use Base::Ragnarok::CharServer;
use base qw(Base::Ragnarok::MapServer);
use Network::MessageTokenizer;
use I18N qw(stringToBytes);
use Utils qw(shiftPack getTickCount getCoordString);

use Log qw(debug warning error);

my $RunOnce = 1;

sub _weak_hook {
	my ($self, $callback) = @_;
	my $weak_self = $self;
	weaken($weak_self);

	return sub {
		my $self = $weak_self or return;
		$callback->(@_, $self);
	};
}

sub new {
	my $class = shift;
	my $self = $class->SUPER::new(@_);
	debug "XKore 2 Map Server started \n";
	$self->{kore_map_loaded_hook} = Plugins::addHook('packet/map_loaded', _weak_hook($self, \&kore_map_loaded));
	$self->{kore_disconnected} = Plugins::addHook('disconnected', _weak_hook($self, \&kore_disconnected));
	return $self;
}

sub DESTROY {
	my ($self) = @_;
	Plugins::delHook(delete $self->{kore_map_loaded_hook}) if $self->{kore_map_loaded_hook};
	Plugins::delHook(delete $self->{kore_disconnected}) if $self->{kore_disconnected};
}

# Overrided method.
sub onClientNew {
	my ($self, $client, $index) = @_;
	$self->SUPER::onClientNew($client, $index);
	if ($messageSender->{encryption}) { # using encryption?
		# enable MID encryption.
		cryptKeys($client, $messageSender->{encryption}{crypt_key_1}, $messageSender->{encryption}{crypt_key_2}, $messageSender->{encryption}{crypt_key_3});
	}

	# In here we store messages that the RO client wants to
	# send to the server.
	$client->{outbox} = new Network::MessageTokenizer($self->getRecvPackets());
	push (@{$self->{clients}}, $client); # keep a list of clients
	# TODO: remove disconnected clients
}
sub kore_map_loaded {
	my (undef, $args, $self) = @_;
	foreach my $client (@{$self->{clients}}) {
		if ($client->{session}{dummy}) {
			$client->send($self->{recvPacketParser}->reconstruct({
				switch => 'map_change',
				map => $field->name() . ".gat",
				x => $char->{pos_to}{x},
				y => $char->{pos_to}{y},
			}));
			$client->{session}{dummy} = 0;
		}
	}
}

sub kore_disconnected {
	my (undef, $args, $self) = @_;
	if (!$config{XKore_silent}) {
		foreach my $client (@{$self->{clients}}) {
			$client->send($self->{recvPacketParser}->reconstruct({
				switch => 'system_chat',
				message => 'OpenKore disconnected, please wait...',
			}));
		}
	}
}

sub cryptKeys {
	my $self = shift;
	$self->{encryption} = {
		'crypt_key_1' => Math::BigInt->new(shift),
		'crypt_key_2' => Math::BigInt->new(shift),
		'crypt_key_3' => Math::BigInt->new(shift),
	};
	# calculate first key
	$self->{encryption}->{crypt_key} = $self->{encryption}->{crypt_key_1};
}

sub onClientData {
	my ($self, $client, $data) = @_;
	my $additional_data;
	encryptMessageID($client, \$data); # encrypt MID
	#debug sprintf("XKore2 Server: Received packet %s \n", Network::MessageTokenizer::getMessageID($data)), "xkore2_server";
	$data = $client->{tokenizer}->slicePacket($data, \$additional_data); # slice packet if needed
	$client->{tokenizer}->add($data, 1);
	$client->{outbox} && $client->{outbox}->add($_) for $self->{sendPacketParser}->process(
		$client->{tokenizer}, $self, $client
	);
	$self->onClientData($client, $additional_data) if $additional_data;
}

sub gameguard_reply {
	my ($self, $args, $client) = @_;
	if ($masterServer->{gameGuard} == 0) {
		debug("Replying XKore 2's gameguard query");
	} else {
		# mangle, may be unsafe
		$args->{mangle} = 2;
	}
}

sub npc_talk_continue {
	my ($self, $args, $client) = @_;
	# TODO: Mangle every npc_talk packet during talkNPC sequences
	$args->{mangle} = 2 if ($config{autoTalkCont});
}

# Overrided method.
sub getCharInfo {
	my ($self, $session) = @_;
	if ($char && $field && !$session->{dummy}) {
		return {
			map => $field->name() . ".gat",
			x => $char->{pos_to}{x},
			y => $char->{pos_to}{y}
		};
	} else {
		$session->{dummy} = 1;
		return Base::Ragnarok::MapServer::DUMMY_POSITION;
	}
}

sub encryptMessageID {
	my ($self, $r_message) = @_;
	if ($self->{encryption}) {
		my $messageID = unpack("v", $$r_message);
		# by Fr3DBr
		# Calculating the Encryption Key
		$self->{encryption}->{crypt_key} = ($self->{encryption}->{crypt_key} * $self->{encryption}->{crypt_key_3} + $self->{encryption}->{crypt_key_2}) & 0xFFFFFFFF;
		# Xoring the Message ID
		$messageID = ($messageID ^ (($self->{encryption}->{crypt_key} >> 16) & 0x7FFF)) & 0xFFFF;
		$$r_message = pack("v", $messageID) . substr($$r_message, 2);
	}
}

sub _sync_packet_lut {
	my ($self) = @_;
	my $live = $Globals::packetParser or return;
	my $target = $self->{recvPacketParser} or return;

	if (ref $live->{packet_lut} eq 'HASH') {
		$target->{packet_lut} ||= {};
		for my $name (keys %{$live->{packet_lut}}) {
			$target->{packet_lut}{$name} = $live->{packet_lut}{$name}
				if defined $live->{packet_lut}{$name};
		}
	}
	$target->{friendListEntrySize} = $live->{friendListEntrySize}
		if defined $live->{friendListEntrySize};
	$target->{xkore2_exp_switch} = $live->{xkore2_exp_switch}
		if defined $live->{xkore2_exp_switch};
}

sub _reconstruct_stat_info {
	my ($self, $type, $val) = @_;
	return $self->{recvPacketParser}->reconstruct({
		switch => 'stat_info',
		type   => $type,
		val    => $val || 0,
	});
}

sub _reconstruct_exp_info {
	my ($self, $type, $val) = @_;
	my $parser = $self->{recvPacketParser};
	my $big = Math::BigInt->new($val || 0);
	my $low = $big->copy()->bmod('4294967296')->numify();

	if ($parser->{xkore2_exp_switch} && $parser->{packet_list}{$parser->{xkore2_exp_switch}}) {
		my $high = $big->copy()->brsft(32)->bmod('4294967296')->numify();
		return $parser->reconstruct({
			switch => $parser->{xkore2_exp_switch},
			type   => $type,
			val    => $low,
			val2   => $high,
		});
	}

	return $parser->reconstruct({
		switch => 'stat_info',
		type   => $type,
		val    => $low,
	});
}

sub map_loaded {
	# The RO client has finished loading the map.
	# Send character information to the RO client.
	my ($self, $args, $client) = @_;
	no encoding 'utf8';
	use bytes;

	my $char;
	# TODO: Character vending, character in chat, character in deal

	if (!$client->{session}) {
		$client->close();
		return;
	} elsif ($client->{session}{dummy}) {
		$char = Base::Ragnarok::CharServer::DUMMY_CHARACTER;
	} elsif ($Globals::char) {
		$char = $Globals::char;
	} else {
		$char = Base::Ragnarok::CharServer::DUMMY_CHARACTER;
		$client->{session}{dummy} = 1;
	}
	# Do this just in case $client->{session}{dummy} was set after
	# the user logs in.
	$char->{ID} = $client->{session}{accountID};
	$self->_sync_packet_lut();
	$self->send_player_info($client, $char);
	$self->send_avoid_sprite_error_hack($client, $char);
	$self->send_inventory($client, $char);
	$self->send_equip_switch($client, $char);
	$self->send_map_property($client);
	$self->send_ground_items($client);
	$self->send_portals($client);
	$self->send_monsters($client);
	$self->send_npcs($client);
	$self->send_pets($client);
	$self->send_vendors($client);
	$self->send_chatrooms($client);
	$self->send_ground_skills($client);
	$self->send_friends_list($client);
	$self->send_party_list($client, $char);
	$self->send_guild_info($client, $char);
	$self->send_pet($client);
	$self->send_slaves($client, $char);
	$self->send_quest_info($client);
	$self->send_player_configs($client, $char);
	$self->send_welcome($client);

	$args->{mangle} = 2;
	$RunOnce = 0;
}

sub send_quest_info {
	my ($self, $client) = @_;
	return unless $questList && keys %{$questList};

	my @quests;
	foreach my $questID (sort { $a <=> $b } keys %{$questList}) {
		my $quest = $questList->{$questID};
		my @missions;
		if (ref $quest->{missions} eq 'HASH') {
			foreach my $mobID (keys %{$quest->{missions}}) {
				push @missions, $quest->{missions}{$mobID};
			}
		}
		push @quests, {
			quest_id      => $questID,
			active        => $quest->{active} || 0,
			time_start    => $quest->{time_start} || 0,
			time_expire   => $quest->{time_expire} || 0,
			missions_list => \@missions,
		};
	}

	my $data = $self->{recvPacketParser}->reconstruct({
		switch => 'quest_all_list',
		quests => \@quests,
	});
	my $quest_switch = $self->{recvPacketParser}{packet_lut}{quest_all_list} || '';
	if ($quest_switch eq '02B1' || !$quest_switch) {
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'quest_all_mission',
			quests => \@quests,
		});
	}
	$client->send($data) if length($data) > 0;
}

sub send_guild_info {
	my ($self, $client, $char) = @_;
	$char ||= $Globals::char;
	return unless $char && $char->{guildID};

	my $data = $self->{recvPacketParser}->reconstruct({
		switch         => 'guild_name',
		guildID        => $char->{guildID},
		emblemID       => $char->{guild}{emblem} || 0,
		mode           => $char->{guild}{mode} || 0,
		is_master      => $char->{guild}{is_master} || 0,
		interSID       => $char->{guild}{interSID} || pack('V', 0),
		guildName      => stringToBytes($char->{guild}{name} // ''),
		master_char_id => $char->{guild}{master_char_id} || pack('V', 0),
	});
	if ($char->{guild}{notice_subject} || $char->{guild}{notice}) {
		$data .= $self->{recvPacketParser}->reconstruct({
			switch  => 'guild_notice',
			subject => stringToBytes($char->{guild}{notice_subject} // ''),
			notice  => stringToBytes($char->{guild}{notice} // ''),
		});
	}
	$client->send($data) if length($data) > 0;
}

sub send_pet {
	my ($self, $client) = @_;
	return unless defined $pet{ID};

	my $data = '';
	$data .= $self->{recvPacketParser}->reconstruct({
		switch => 'pet_info2',
		type   => 0,
		ID     => $pet{ID},
		value  => 0,
	});
	$data .= $self->{recvPacketParser}->reconstruct({
		switch => 'pet_info2',
		type   => 5,
		ID     => $pet{ID},
		value  => 0x64,
	});
	$data .= $self->{recvPacketParser}->reconstruct({
		switch     => 'pet_info',
		name       => stringToBytes($pet{name} // ''),
		renameflag => $pet{renameflag} || 0,
		level      => $pet{level} || 0,
		hungry     => $pet{hungry} || 0,
		friendly   => $pet{friendly} || 0,
		accessory  => $pet{accessory} || 0,
		type       => $pet{type} || 0,
	});
	$client->send($data) if length($data) > 0;
}

sub send_party_list {
	my ($self, $client, $char) = @_;
	return unless $char->{party} && $char->{party}{joined};

	my @members;
	my $hp_data = '';
	my $num = 0;
	foreach my $ID (@partyUsersID) {
		next if !defined($ID) || !$char->{party}{users}{$ID};
		my $member = $char->{party}{users}{$ID};
		if (!$member->{admin}) {
			$num++;
		}
		push @members, {
			ID     => $ID,
			GID    => $member->{GID} || 0,
			name   => stringToBytes($member->{name} // ''),
			map    => $member->{map} // '',
			admin  => $member->{admin} ? 1 : 0,
			online => $member->{online} ? 1 : 0,
			jobID  => $member->{jobID} || 0,
			lv     => $member->{lv} || 0,
		};
		if (defined $member->{hp_max}) {
			$hp_data .= $self->{recvPacketParser}->reconstruct({
				switch => 'party_hp_info',
				ID     => $ID,
				hp     => $member->{hp} || 0,
				hp_max => $member->{hp_max} || 0,
			});
		}
	}

	my $data = $self->{recvPacketParser}->reconstruct({
		switch     => 'party_users_info',
		party_name => stringToBytes($char->{party}{name} // ''),
		members    => \@members,
	});
	$data .= $hp_data;
	$client->send($data) if length($data) > 0;
}

sub send_vendors {
	my ($self, $client) = @_;
	my $data = '';
	foreach my $ID (@venderListsID) {
		next if !defined($ID) || !$venderLists{$ID};
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'vender_found',
			ID     => $ID,
			title  => stringToBytes($venderLists{$ID}{title} // ''),
		});
	}
	$client->send($data) if length($data) > 0;
}

sub send_chatrooms {
	my ($self, $client) = @_;
	my $data = '';
	foreach my $ID (@chatRoomsID) {
		next if !defined($ID) || !$chatRooms{$ID} || !$chatRooms{$ID}{ownerID};
		$data .= $self->{recvPacketParser}->reconstruct({
			switch    => 'chat_info',
			len       => 0,
			ownerID   => $chatRooms{$ID}{ownerID},
			ID        => $ID,
			limit     => $chatRooms{$ID}{limit} || 0,
			num_users => $chatRooms{$ID}{num_users} || 0,
			public    => $chatRooms{$ID}{public} || 0,
			title     => stringToBytes($chatRooms{$ID}{title} // ''),
		});
	}
	$client->send($data) if length($data) > 0;
}

sub send_ground_skills {
	my ($self, $client) = @_;
	my $data = '';
	foreach my $ID (@skillsID) {
		next if !defined($ID) || !$spells{$ID};
		$data .= $self->{recvPacketParser}->reconstruct({
			switch      => 'area_spell',
			ID          => $ID,
			sourceID    => $spells{$ID}{sourceID},
			x           => $spells{$ID}{pos}{x} || 0,
			y           => $spells{$ID}{pos}{y} || 0,
			type        => $spells{$ID}{type} || 0,
			range       => $spells{$ID}{range} || 0,
			isVisible   => $spells{$ID}{fail} ? 0 : 1,
			scribbleLen => 0,
			scribbleMsg => '',
		});
	}
	$client->send($data) if length($data) > 0;
}

sub send_friends_list {
	my ($self, $client) = @_;
	my $entry_size = ($Globals::packetParser && $Globals::packetParser->{friendListEntrySize}) || $self->{recvPacketParser}{friendListEntrySize} || 32;
	my @friends;
	my $friendOnlineMsg = '';

	foreach my $ID (@friendsID) {
		next if !defined($ID) || !$friends{$ID};
		push @friends, {
			accountID => $friends{$ID}{accountID},
			charID    => $friends{$ID}{charID},
			name      => stringToBytes($friends{$ID}{name} // ''),
		};
		if ($friends{$ID}{online}) {
			$friendOnlineMsg .= $self->{recvPacketParser}->reconstruct({
				switch          => 'friend_logon',
				friendAccountID => $friends{$ID}{accountID},
				friendCharID    => $friends{$ID}{charID},
				isNotOnline     => 0,
				name            => stringToBytes($friends{$ID}{name} // ''),
			});
		}
	}

	my $data = $self->{recvPacketParser}->reconstruct({
		switch     => 'friend_list',
		entry_size => $entry_size,
		friends    => \@friends,
	});
	$client->send($data) if length($data) > 0;
	$client->send($friendOnlineMsg) if length($friendOnlineMsg) > 0;
}
sub send_pets {
	my ($self, $client) = @_;
	my $data = undef;
	foreach my $pet (@{$petsList->getItems()}) {
		my $coords = '';
		shiftPack(\$coords, $pet->{pos_to}{x}, 10);
		shiftPack(\$coords, $pet->{pos_to}{y}, 10);
		shiftPack(\$coords, $pet->{look}{body}, 4);
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'actor_exists',
			walk_speed => $pet->{walk_speed} * 1000,
			coords => $coords,
			map { $_ => $pet->{$_} } qw(object_type ID type hair_style lv)
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_monsters {
	my ($self, $client) = @_;
	my $data = undef;
	foreach my $monster (@{$monstersList->getItems()}) {
		my $coords = '';
		shiftPack(\$coords, $monster->{pos_to}{x}, 10);
		shiftPack(\$coords, $monster->{pos_to}{y}, 10);
		shiftPack(\$coords, $monster->{look}{body}, 4);
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'actor_exists',
			walk_speed => $monster->{walk_speed} * 1000,
			coords => $coords,
			map { $_ => $monster->{$_} } qw(object_type ID opt1 opt2 option type lv)
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_npcs {
	my ($self, $client) = @_;
	my $data = undef;
	foreach my $npc (@{$npcsList->getItems()}) {
		my $coords = '';
		shiftPack(\$coords, $npc->{pos}{x}, 10);
		shiftPack(\$coords, $npc->{pos}{y}, 10);
		shiftPack(\$coords, $npc->{look}{body}, 4);
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'actor_exists',
			coords => $coords,
			map { $_ => $npc->{$_} } qw(object_type ID opt1 opt2 option type)
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_portals {
	my ($self, $client) = @_;
	# Send portals info
	my $data = '';
	foreach my $portal (@{$portalsList->getItems()}) {
		my $coords = '';
		shiftPack(\$coords, $portal->{pos}{x}, 10);
		shiftPack(\$coords, $portal->{pos}{y}, 10);
		shiftPack(\$coords, 0, 4);
		$data .= $self->{recvPacketParser}->reconstruct({
			switch => 'actor_exists',
			coords => $coords,
			map { $_ => $portal->{$_} } qw(object_type ID type)
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_ground_items {
	my ($self, $client) = @_;
	# Send info about items on the ground
	my $data = '';
	foreach my $ID (@itemsID) {
		next if !defined($ID) || !$items{$ID};
		$data .= $self->{recvPacketParser}->reconstruct({
			switch     => 'item_exists',
			ID         => $ID,
			nameID     => $items{$ID}{nameID} || 0,
			identified => 1,
			x          => $items{$ID}{pos}{x} || 0,
			y          => $items{$ID}{pos}{y} || 0,
			amount     => $items{$ID}{amount} || 0,
			subx       => 0,
			suby       => 0,
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_sit {
	my ($self, $client) = @_;
	# '08C8' => ['actor_action', 'a4 a4 a4 V3 x v C V', [qw(sourceID targetID tick src_speed dst_speed damage div type dual_wield_damage)]],
	$client->send($self->{recvPacketParser}->reconstruct({
			switch => 'actor_action',
			sourceID => $client->{session}{accountID},
			targetID => pack("V", 0),
			tick => pack("V", 9999),
			src_speed => 0,
			dst_speed => 0,
			damage => 0,
			div => 0,
			type => Network::PacketParser::ACTION_SIT,
			dual_wield_damage => 0
		}));
}

sub send_welcome {
	my ($self, $client) = @_;
	if (!$config{XKore_silent}) {
		$client->send($self->{recvPacketParser}->reconstruct({
			switch => 'system_chat',
			message => $Settings::welcomeText,
		}));
	}
}

sub send_player_info {
	my ($self, $client, $char) = @_;
	my $parser = $self->{recvPacketParser};
	my $data = '';

	# Send skill information
	my @skills;
	foreach my $ID (@skillsID) {
		next unless defined $ID && $char->{skills}{$ID};
		push @skills, {
			ID         => $char->{skills}{$ID}{ID} || 0,
			targetType => $char->{skills}{$ID}{targetType} || 0,
			lv         => $char->{skills}{$ID}{lv} || 0,
			sp         => $char->{skills}{$ID}{sp} || 0,
			range      => $char->{skills}{$ID}{range} || 0,
			up         => $char->{skills}{$ID}{up} || 0,
			lv2        => $char->{skills}{$ID}{lv2} || 0,
			handle     => $ID,
		};
	}
	$client->send($parser->reconstruct({
		switch => 'skills_list',
		skills => \@skills,
	}));

	# Send weapon/shield appearance
	$client->send($parser->reconstruct({
		switch => 'sprite_change',
		ID     => $char->{ID},
		type   => 2,
		value1 => $char->{weapon} || 0,
		value2 => $char->{shield} || 0,
	}));

	# Send attack range
	$client->send($parser->reconstruct({
		switch => 'attack_range',
		type   => $char->{attack_range} || 0,
	}));

	# More stats
	$data  = $self->_reconstruct_stat_info(0,  ($char->{walk_speed} || 0) * 1000);	# Walk speed
	$data .= $self->_reconstruct_stat_info(5,  $char->{hp} || 0);			# Current HP
	$data .= $self->_reconstruct_stat_info(6,  $char->{hp_max} || 0);		# Max HP
	$data .= $self->_reconstruct_stat_info(7,  $char->{sp} || 0);			# Current SP
	$data .= $self->_reconstruct_stat_info(8,  $char->{sp_max} || 0);		# Max SP
	$data .= $self->_reconstruct_stat_info(12, $char->{points_skill} || 0);		# Skill points left
	$data .= $self->_reconstruct_stat_info(24, ($char->{weight} || 0) * 10);	# Current weight
	$data .= $self->_reconstruct_stat_info(25, ($char->{weight_max} || 0) * 10);	# Max weight
	$data .= $self->_reconstruct_stat_info(53, $char->{attack_delay} || 0);		# Attack speed
	$client->send($data);

	# Player stats.
	$client->send($parser->reconstruct({
		switch           => 'stats_info',
		points_free      => $char->{points_free} || 0,
		str              => $char->{str} || 0,
		points_str       => $char->{points_str} || 0,
		agi              => $char->{agi} || 0,
		points_agi       => $char->{points_agi} || 0,
		vit              => $char->{vit} || 0,
		points_vit       => $char->{points_vit} || 0,
		int              => $char->{int} || 0,
		points_int       => $char->{points_int} || 0,
		dex              => $char->{dex} || 0,
		points_dex       => $char->{points_dex} || 0,
		luk              => $char->{luk} || 0,
		points_luk       => $char->{points_luk} || 0,
		attack           => $char->{attack} || 0,
		attack_bonus     => $char->{attack_bonus} || 0,
		attack_magic_min => $char->{attack_magic_min} || 0,
		attack_magic_max => $char->{attack_magic_max} || 0,
		def              => $char->{def} || 0,
		def_bonus        => $char->{def_bonus} || 0,
		def_magic        => $char->{def_magic} || 0,
		def_magic_bonus  => $char->{def_magic_bonus} || 0,
		hit              => $char->{hit} || 0,
		flee             => $char->{flee} || 0,
		flee_bonus       => $char->{flee_bonus} || 0,
		critical         => $char->{critical} || 0,
		stance           => 0,
		manner           => 0,
	}));

	# Base stat info (str, agi, vit, int, dex, luk) this time with bonus
	$data  = $parser->reconstruct({ switch => 'stat_info2', type => 13, val => $char->{str} || 0, val2 => $char->{str_bonus} || 0 });
	$data .= $parser->reconstruct({ switch => 'stat_info2', type => 14, val => $char->{agi} || 0, val2 => $char->{agi_bonus} || 0 });
	$data .= $parser->reconstruct({ switch => 'stat_info2', type => 15, val => $char->{vit} || 0, val2 => $char->{vit_bonus} || 0 });
	$data .= $parser->reconstruct({ switch => 'stat_info2', type => 16, val => $char->{int} || 0, val2 => $char->{int_bonus} || 0 });
	$data .= $parser->reconstruct({ switch => 'stat_info2', type => 17, val => $char->{dex} || 0, val2 => $char->{dex_bonus} || 0 });
	$data .= $parser->reconstruct({ switch => 'stat_info2', type => 18, val => $char->{luk} || 0, val2 => $char->{luk_bonus} || 0 });
	$client->send($data);

	# Make the character face the correct direction
	$client->send($parser->reconstruct({
		switch => 'actor_look_at',
		ID     => $char->{ID},
		head   => $char->{look}{head} || 0,
		body   => $char->{look}{body} || 0,
	}));

	# Send status info
	$data = $parser->reconstruct({
		switch => 'character_status',
		ID     => $char->{ID},
		opt1   => $char->{opt1} || 0,
		opt2   => $char->{opt2} || 0,
		option => $char->{option} || 0,
		stance => $char->{stance} || 0,
	});

	if ($RunOnce) {
		foreach my $ID (keys %{$char->{statuses}}) {
			while (my ($statusID, $statusName) = each %statusHandle) {
				if ($ID eq $statusName) {
					if ($statusID == 673) {
						# for Cart active
						$data .= $parser->reconstruct({
							switch   => 'actor_status_active',
							type     => $statusID,
							ID       => $char->{ID},
							flag     => 1,
							total    => 9999,
							tick     => 9999,
							unknown1 => $char->cart->type || 0,
							unknown2 => 0,
							unknown3 => 0,
						});
					} elsif ($statusID == 622) {
						# sit
						$data .= $parser->reconstruct({
							switch   => 'actor_status_active',
							type     => $statusID,
							ID       => $char->{ID},
							flag     => 1,
							total    => 9999,
							tick     => 9999,
							unknown1 => 1,
							unknown2 => 0,
							unknown3 => 0,
						});
						$self->send_sit($client);
					} else {
						$data .= $parser->reconstruct({
							switch   => 'actor_status_active',
							type     => $statusID,
							ID       => $char->{ID},
							flag     => 1,
							total    => 9999,
							tick     => 9999,
							unknown1 => 0,
							unknown2 => 0,
							unknown3 => 0,
						});
					}
				}
			}
		}
	}

	$client->send($data) if (length($data) > 0);

	if ($char->{dead}) {
		$client->send($parser->reconstruct({
			switch => 'actor_died_or_disappeared',
			ID     => $char->{ID},
			type   => 1,
		}));
	}

	# Send spirit sphere and exp information
	$data = '';
	if ($char->{spirits}) {
		$data .= $parser->reconstruct({
			switch   => 'revolving_entity',
			sourceID => $char->{ID},
			entity   => $char->{spirits},
		});
	}
	$data .= $self->_reconstruct_exp_info(1,  $char->{exp} || 0);
	$data .= $self->_reconstruct_exp_info(22, $char->{exp_max} || 0);
	$data .= $self->_reconstruct_exp_info(2,  $char->{exp_job} || 0);
	$data .= $self->_reconstruct_exp_info(23, $char->{exp_job_max} || 0);
	$client->send($data) if length($data) > 0;

	# Send Hotkeys
	if ($char->{hotkeys} && ref $char->{hotkeys}{tabs} eq 'HASH' && keys %{$char->{hotkeys}{tabs}}) {
		my $rotate = $char->{hotkeys}{rotate} || 0;
		foreach my $tab (sort { $a <=> $b } keys %{$char->{hotkeys}{tabs}}) {
			my $list = $char->{hotkeys}{tabs}{$tab};
			next unless ref $list eq 'ARRAY' && @$list;
			$client->send($parser->reconstruct({
				switch       => 'hotkeys',
				rotate       => $rotate,
				tab          => $tab,
				hotkeys_list => $list,
			}));
		}
	} elsif ($hotkeyList && @{$hotkeyList}) {
		$client->send($parser->reconstruct({
			switch       => 'hotkeys',
			rotate       => ($char->{hotkeys} && $char->{hotkeys}{rotate}) || 0,
			tab          => 0,
			hotkeys_list => $hotkeyList,
		}));
	}

	# Send info about surrounding players
	$data = '';
	foreach my $player (@{$playersList->getItems()}) {
		my $coords = '';
		shiftPack(\$coords, $player->{pos_to}{x}, 10);
		shiftPack(\$coords, $player->{pos_to}{y}, 10);
		shiftPack(\$coords, $player->{look}{body}, 4);
		my $act = $player->{dead} ? 1 : ($player->{sitting} ? 2 : 0);
		$data .= $parser->reconstruct({
			switch        => 'actor_exists',
			object_type   => $player->{object_type} || 0,
			ID            => $player->{ID},
			charID        => $player->{charID} || pack('V', 0),
			walk_speed    => ($player->{walk_speed} || 0) * 1000,
			opt1          => $player->{opt1} || 0,
			opt2          => $player->{opt2} || 0,
			option        => $player->{option} || 0,
			type          => $player->{jobID} || 0,
			hair_style    => $player->{hair_style} || 0,
			weapon        => $player->{weapon} || 0,
			shield        => $player->{shield} || 0,
			lowhead       => $player->{headgear}{low} || 0,
			tophead       => $player->{headgear}{top} || 0,
			midhead       => $player->{headgear}{mid} || 0,
			hair_color    => $player->{hair_color} || 0,
			clothes_color => $player->{clothes_color} || 0,
			head_dir      => $player->{look}{head} || 0,
			costume       => $player->{costume} || 0,
			guildID       => $player->{guildID} || pack('V', 0),
			emblemID      => $player->{emblemID} || 0,
			manner        => $player->{manner} || 0,
			opt3          => $player->{opt3} || 0,
			stance        => $player->{stance} || 0,
			sex           => $player->{sex} || 0,
			coords        => $coords,
			xSize         => $player->{xSize} || 0,
			ySize         => $player->{ySize} || 0,
			act           => $act,
			state         => $act,
			lv            => $player->{lv} || 0,
			font          => $player->{font} || 0,
			maxHP         => $player->{hp_max} || 0,
			HP            => $player->{hp} || 0,
			isBoss        => $player->{isBoss} || 0,
			opt4          => $player->{opt4} || 0,
			name          => stringToBytes($player->{name} // ''),
		});
	}
	$client->send($data) if (length($data) > 0);
}

sub send_inventory {
	my ($self, $client, $char) = @_;
	my $parser = $self->{recvPacketParser};
	my $use_item_list = ($parser->{packet_lut}{item_list_start} || '') eq '0B08'
		|| ($parser->{packet_lut}{item_list_stackable} || '') =~ /^(?:0B09|0B0A|0B39)$/
		|| ($parser->{packet_lut}{item_list_nonstackable} || '') =~ /^(?:0B0A|0B39)$/;

	# Send cart information including the items
	if (!$client->{session}{dummy} && $char->cartActive && $RunOnce) {
		$client->send($parser->reconstruct({
			switch     => 'cart_info',
			items      => $char->cart->items || 0,
			items_max  => $char->cart->items_max || 0,
			weight     => ($char->cart->{weight} || 0) * 10,
			weight_max => ($char->cart->{weight_max} || 0) * 10,
		}));

		my @stackable;
		my @nonstackable;
		my $i = 0;
		foreach my $item (@{$char->cart->getItems()}) {
			$item->{ID} = pack('v', $i++) unless defined $item->{ID} && length($item->{ID}) == 2;
			if ($item->{type} <= 3 || $item->{type} == 6 || $item->{type} == 10 || $item->{type} == 16 || $item->{type} == 17 || $item->{type} == 19) {
				push @stackable, $item;
			} else {
				push @nonstackable, $item;
			}
		}

		if ($use_item_list && exists $parser->{packet_list}{'0B08'}) {
			$client->send($parser->reconstruct({ switch => 'item_list_start', len => 0, type => 1, name => '' }));
			$client->send($parser->reconstruct({ switch => 'item_list_stackable', type => 1, items => \@stackable })) if @stackable;
			$client->send($parser->reconstruct({ switch => 'item_list_nonstackable', type => 1, items => \@nonstackable })) if @nonstackable;
			$client->send($parser->reconstruct({ switch => 'item_list_end', type => 1, flag => 0 }));
		} else {
			$client->send($parser->reconstruct({ switch => 'cart_items_stackable', items => \@stackable })) if @stackable;
			$client->send($parser->reconstruct({ switch => 'cart_items_nonstackable', items => \@nonstackable })) if @nonstackable;
		}
	}

	# Sort items into stackable and non-stackable
	if (UNIVERSAL::isa($char, 'Actor::You')) {
		my @stackable;
		my @nonstackable;
		foreach my $item (@{$char->inventory->getItems()}) {
			if ($item->{type} <= 3 || $item->{type} == 6 || $item->{type} == 10 || $item->{type} == 16 || $item->{type} == 17 || $item->{type} == 19) {
				push @stackable, $item;
			} else {
				push @nonstackable, $item;
			}
		}

		if ($use_item_list && exists $parser->{packet_list}{'0B08'}) {
			$client->send($parser->reconstruct({ switch => 'item_list_start', len => 0, type => 0, name => '' }));
			$client->send($parser->reconstruct({ switch => 'item_list_stackable', type => 0, items => \@stackable })) if @stackable;
			$client->send($parser->reconstruct({ switch => 'item_list_nonstackable', type => 0, items => \@nonstackable })) if @nonstackable;
			$client->send($parser->reconstruct({ switch => 'item_list_end', type => 0, flag => 0 }));
		} else {
			$client->send($parser->reconstruct({ switch => 'inventory_items_stackable', items => \@stackable }));
			$client->send($parser->reconstruct({ switch => 'inventory_items_nonstackable', items => \@nonstackable }));
		}
	}

	# Send equipped arrow information
	if ($char->{arrow}) {
		$client->send($parser->reconstruct({
			switch => 'arrow_equipped',
			ID     => $char->{arrow},
		}));
	}
}

sub send_equip_switch {
	my ($self, $client, $char) = @_;
	return unless $char && ref $char->{eqswitch_entries} eq 'ARRAY' && @{$char->{eqswitch_entries}};
	return unless exists $self->{recvPacketParser}{packet_list}{'0A9B'};

	$client->send($self->{recvPacketParser}->reconstruct({
		switch  => 'equip_switch_log',
		entries => $char->{eqswitch_entries},
	}));
}

sub send_map_property {
	my ($self, $client) = @_;
	return unless $field && ref $field->{map_property} eq 'HASH' && $field->{map_property}{switch};

	my $mp = $field->{map_property};
	$client->send($self->{recvPacketParser}->reconstruct({
		switch     => $mp->{switch},
		type       => $mp->{type} || 0,
		info_table => $mp->{info_table} // pack('V', 0),
	}));
}

sub send_player_configs {
	my ($self, $client, $char) = @_;
	my $parser = $self->{recvPacketParser};
	return unless $char;

	if (defined $char->{denyPartyInvites}) {
		$client->send($parser->reconstruct({
			switch => 'party_allow_invite',
			type   => $char->{denyPartyInvites} ? 1 : 0,
		}));
	}

	if (defined $char->{show_eq}) {
		$client->send($parser->reconstruct({
			switch => 'show_eq_msg_self',
			type   => $char->{show_eq} ? 1 : 0,
		}));
	}

	if (ref $char->{misc_config} eq 'HASH') {
		foreach my $type (sort { $a <=> $b } keys %{$char->{misc_config}}) {
			$client->send($parser->reconstruct({
				switch => 'misc_config_reply',
				type   => $type,
				flag   => $char->{misc_config}{$type} || 0,
			}));
		}
	}

	if (defined $char->{unread_rodex}) {
		$client->send($parser->reconstruct({
			switch => 'unread_rodex',
			show   => $char->{unread_rodex} ? 1 : 0,
		}));
	}
}

sub send_slaves {
	my ($self, $client, $char) = @_;
	my $parser = $self->{recvPacketParser};
	return unless $char;

	if ($char->{homunculus} && $char->{homunculus}{ID}) {
		my $hom = $char->{homunculus};
		if ($hom->{name}) {
			$client->send($parser->reconstruct({
				switch => 'homunculus_property',
				%{$hom},
				name   => stringToBytes($hom->{name}),
			}));
		}
		if (ref $hom->{slave_skillsID} eq 'ARRAY' && @{$hom->{slave_skillsID}}) {
			my @skills = map {
				my $s = $hom->{skills}{$_};
				$s ? { %{$s}, handle => $_ } : ();
			} @{$hom->{slave_skillsID}};
			$client->send($parser->reconstruct({
				switch => '0235',
				skills => \@skills,
			})) if @skills;
		}
	}

	if ($char->{mercenary} && $char->{mercenary}{ID}) {
		my $merc = $char->{mercenary};
		if ($merc->{name}) {
			$client->send($parser->reconstruct({
				switch => 'mercenary_init',
				%{$merc},
				name   => stringToBytes($merc->{name}),
			}));
		}
		if (ref $merc->{slave_skillsID} eq 'ARRAY' && @{$merc->{slave_skillsID}}) {
			my @skills = map {
				my $s = $merc->{skills}{$_};
				$s ? { %{$s}, handle => $_ } : ();
			} @{$merc->{slave_skillsID}};
			$client->send($parser->reconstruct({
				switch => '029D',
				skills => \@skills,
			})) if @skills;
		}
	}

	if ($char->{elemental} && $char->{elemental}{ID}) {
		my $elem = $char->{elemental};
		$client->send($parser->reconstruct({
			switch => 'elemental_info',
			ID     => $elem->{ID},
			hp     => $elem->{hp} || 0,
			hp_max => $elem->{hp_max} || 0,
			sp     => $elem->{sp} || 0,
			sp_max => $elem->{sp_max} || 0,
		}));
	}
}

sub send_avoid_sprite_error_hack {
	my ($self, $client, $char) = @_;
	my $data = $self->{recvPacketParser}->reconstruct({
		switch => 'character_status',
		ID     => $char->{ID},
		opt1   => $char->{opt1} || 0,
		opt2   => $char->{opt2} || 0,
		option => $char->{option} || 0,
		stance => $char->{stance} || 0,
	});
	$client->send($data);
}

sub map_login {
	my ($self, $args, $client) = @_;
	# maybe sessionstore should store sessionID as bytes?
	my $session = $self->{sessionStore}->get(unpack('V', $args->{sessionID}));

	unless (
		$session && $session->{accountID} eq $args->{accountID}
		# maybe sessionstore should store sessionID as bytes?
		&& pack('V', $session->{sessionID}) eq $args->{sessionID}
		&& $session->{sex} == $args->{sex}
		&& $session->{charID} eq $args->{charID}
		&& $session->{state} eq 'About to load map'
	) {
		$client->close();

	} else {
		$self->{sessionStore}->remove($session);
		$client->{session} = $session;

		if (exists $self->{recvPacketParser}{packet_lut}{define_check}) {
			$client->send($self->{recvPacketParser}->reconstruct({
				switch => 'define_check',
				result => Network::Receive::ServerType0::DEFINE__BROADCASTING_SPECIAL_ITEM_OBTAIN | Network::Receive::ServerType0::DEFINE__RENEWAL_ADD_2,
			}));
		}

		if (exists $self->{recvPacketParser}{packet_lut}{inventory_expansion_result}) {
			$client->send($self->{recvPacketParser}->reconstruct({
				switch => 'inventory_expansion_result',
				result => 0,
			}));
		}
	
		if (exists $self->{recvPacketParser}{packet_lut}{account_id}) {
			$client->send($self->{recvPacketParser}->reconstruct({
				switch => 'account_id',
				accountID => $args->{accountID},
			}));
		} elsif ($masterServer->{serverType} eq 'iRO_Classic') {
			$client->send($args->{accountID});
		} else {
			# BUGGY $client->send($args->{accountID});
		}

		my $charInfo = $self->getCharInfo($session);
		my $coords = '';
		shiftPack(\$coords, $charInfo->{x}, 10);
		shiftPack(\$coords, $charInfo->{y}, 10);
		shiftPack(\$coords, 0, 4);
		$client->send($self->{recvPacketParser}->reconstruct({
			switch => 'map_loaded',
			syncMapSync => int time,
			coords => $coords,
		}));
	}

	$args->{mangle} = 2;
}

sub restart {
	my ($self, $args, $client) = @_;
	# If they want to character select/respawn, kick them to the login screen
	# immediately (GM kick)
	$client->send(pack('C3', 0x81, 0, 15));

	$args->{mangle} = 2;
	$RunOnce = 1;
}

sub quit_request {
	my ($self, $args, $client) = @_;
	# Client wants to quit
	$client->send(pack('C*', 0x8B, 0x01, 0, 0));
	$args->{mangle} = 2;
	$RunOnce = 1;
}

sub sync {
	my ($self, $args, $client) = @_;
	# my $data = $self->{recvPacketParser}->reconstruct({
			# switch => 'received_sync',
			# time => getTickCount
		# });
	#$client->send($data);
	$args->{mangle} = 2;
}

sub request_cashitems {
	my ($self, $args, $client) = @_;
	$self->send_cash_list($client);
	$args->{mangle} = 2;
}

sub send_cash_list {
	my ($self, $client) = @_;
	# '08CA' => ['cashitem', 'v3 a*', [qw(len amount tabcode itemInfo)]],#-1
	return unless defined $cashShop{list};
	my $pack_string  = "v V";
	for (my $tab = 0; $tab < @{$cashShop{list}}; $tab++) {
		my $item_block;
		foreach my $item (@{$cashShop{list}[$tab]}) {
			$item_block .= pack($pack_string, $item->{item_id}, $item->{price});
			$self->send_cash_tab($client, $tab, \$item_block) if (length($item_block) >= (6*64));
		}
		# send current tab
		# max tab size: 392 total and 384 item_block
		$self->send_cash_tab($client, $tab, \$item_block);
	}
}

sub send_cash_tab {
	my ($self, $client, $tab_code, $item_block) = @_;
	my $data = $self->{recvPacketParser}->reconstruct({
		switch => 'cash_shop_list',
		len => 8+length($$item_block),
		tabcode => $tab_code,
		amount => length($$item_block)/6,
		itemInfo => $$item_block
	});
	$$item_block = undef;
	$client->send($data) if (length($data) > 0);
}

# Not sure what these are, but don't let it get to the RO server.
sub less_effect {
	my ($self, $args, $client) = @_;
	$args->{mangle} = 2;
}

sub guild_check {
	my ($self, $args, $client) = @_;
	$args->{mangle} = 2;
}

sub guild_info_request {
	my ($self, $args, $client) = @_;
	$args->{mangle} = 2;
}

1;

