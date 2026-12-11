#########################################################################
#  OpenKore - X-Kore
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
package Network::XKore;

use strict;
use base qw(Exporter);
use Exporter;
use IO::Socket::INET;
use Socket qw(inet_aton);
use Time::HiRes qw(time usleep);
use Exception::Class ('Network::XKore::CannotStart');

use Modules 'register';
use Globals;
use Log qw(message error debug);
use Network;
use Network::Send ();
use Utils qw(dataWaiting timeOut);
use Translation;
use Misc qw(chatLog);
use Network::MessageTokenizer;

use constant IS_WINDOWS => ($^O eq 'MSWin32');

BEGIN {
    if (IS_WINDOWS) {
        require Win32;
        Win32->import();
        require Utils::Win32;
        Utils::Win32->import();
    }
}

my $currentClientKey = 0;

##
# Network::XKore->new()
#
# Initialize X-Kore mode. Throws Network::XKore::CannotStart on error.
sub new {
	my $class = shift;
	my $port = $config{XKore_port} || 2350;
	my $addr = $config{XKore_listenIp} || 'localhost';
	my $self = bless {}, $class;

	undef $@;
	$self->{server} = new IO::Socket::INET->new(
		Listen		=> 5,
		LocalAddr	=> $addr,
		LocalPort	=> $port,
		Proto		=> 'tcp');
	if (!$self->{server}) {
		Network::XKore::CannotStart->throw(error => TF("Unable to start the X-Kore server.\n" .
			"Make sure no other servers are running on port %s.\n", $port));
	}

	message TF("Listening on %s:%s\n", $addr, $port), "startup";
	$self->{incomingPackets} = "";
	$self->{serverPackets} = "";
	$self->{clientPackets} = "";

	$masterServer = $masterServers{$config{master}};
	$packetParser = Network::Receive->create($self, $masterServer->{serverType});
	$messageSender = Network::Send->create($self, $masterServer->{serverType});
	$clientPacketHandler = Network::ClientReceive->new;

	$self->{tokenizer} = new Network::MessageTokenizer($self->getRecvPackets());
	$self->{kore_map_changed_hook} = Plugins::addHook('packet/map_changed', \&kore_map_changed, $self);

	message T("X-Kore mode intialized.\n"), "startup";

	return $self;
}

sub version {
	return 1;
}

sub DESTROY {
	my $self = shift;

	close($self->{client});
}

######################
## Server Functions ##
######################

sub serverAlive {
	return $_[0]->{client} && $_[0]->{client}->connected;
}

sub serverConnect {
	return undef;
}

sub serverPeerHost {
	return undef;
}

sub serverPeerPort {
	return undef;
}

sub serverRecv {
	my $self = shift;
	$self->recv();

	return undef unless length($self->{serverPackets});

	my $packets = $self->{serverPackets};
	$self->{serverPackets} = "";

	return $packets;
}

sub serverSend {
	my $self = shift;
	my $msg = shift;
	Plugins::callHook('Network::serverSend/pre', {msg => \$msg});
	$self->{client}->send("S".pack("v", length($msg)).$msg) if ($self->serverAlive);
}

sub serverDisconnect {
	return undef;
}

sub serverAddress {
	return undef;
}

sub getState {
	return $conState;
}

sub setState {
	my ($self, $state) = @_;
	delete $self->{uninitializedCharacter} if $state != Network::IN_GAME_BUT_UNINITIALIZED;
	if ($conState != $state) {
		$conState = $state;
		Plugins::callHook('Network::stateChanged');
	}
}


######################
## Client Functions ##
######################

##
# $net->clientAlive()
# Returns: a boolean.
#
# Check whether the connection with the client is still alive.
sub clientAlive {
	return $_[0]->serverAlive();
}

##
# $net->clientConnect
#
# Not used with XKore mode 1
sub clientConnect {
	return undef;
}

##
# $net->clientPeerHost
#
sub clientPeerHost {
	return $_[0]->{client}->peerhost if ($_[0]->clientAlive);
	return undef;
}

##
# $net->clientPeerPort
#
sub clientPeerPort {
	return $_[0]->{client}->peerport if ($_[0]->clientAlive);
	return undef;
}

##
# $net->clientRecv()
# Returns: the message sent from the client (towards the server), or undef if there are no pending messages.
sub clientRecv {
	my $self = shift;
	$self->recv();

	return undef unless length($self->{clientPackets});

	my $packets = $self->{clientPackets};
	$self->{clientPackets} = "";

	return $packets;
}

##
# $net->clientSend(msg)
# msg: A scalar to be sent to the RO client
#
sub clientSend {
	my $self = shift;
	my $msg = shift;

	my $switch = uc(unpack("H2", substr($msg, 1, 1))) . uc(unpack("H2", substr($msg, 0, 1)));
	if ($switch eq "02AE" && !($self->getState() == Network::IN_GAME_BUT_UNINITIALIZED && $self->{uninitializedCharacter})) { #initialize_message_id_encryption
		$msg = "";
	}

	$self->{client}->send("R".pack("v", length($msg)).$msg) if ($self->clientAlive);
}

sub clientDisconnect {
	return undef;
}

#######################
## Utility Functions ##
#######################

##
# $net->injectSync()
#
# Send a keep-alive packet to the injected DLL.
sub injectSync {
	my $self = shift;
	$self->{client}->send("K" . pack("v", 0)) if ($self->serverAlive);
}

##
# $net->checkConnection()
#
# Handles any connection issues. Based on the current situation, this function may
# re-connect to the RO server, disconnect, do nothing, etc.
#
# This function is meant to be run in the Kore main loop.
sub checkConnection {
	my $self = shift;

	if ($timeout{play}{time} && timeOut($timeout{play}) && $conState ==5) {
		$self->setState(Network::NOT_CONNECTED);
		error T("Timeout on Map Server, "), "connection";
		Plugins::callHook('disconnected');
		if ($config{dcOnDisconnect}) {
			error T("Auto disconnecting on Disconnect!\n");
			chatLog("k", T("*** You disconnected, auto disconnect! ***\n"));
			$quit = 1;
		} else {
			error "waiting actions for the Ragnarok Online client\n";
		}
	}

	return if ($self->serverAlive);

	# (Re-)initialize X-Kore if necessary
	$self->setState(Network::NOT_CONNECTED);
	my $pid;
	# Wait until the RO client has started

	my $loop = $config{XKore_lookForProcess} ? 1 : 0;
	my @list;

	message TF("Please start the Ragnarok Online client (%s)\n", $config{XKore_exeName}), "startup";
	Plugins::callHook('XKore_start');
	while ($loop && IS_WINDOWS) {
		undef @list;
		my @z = Utils::Win32::listProcesses();

		foreach (@z) {
			if (lc($_->{'exe'}) eq lc($config{XKore_exeName})) {
				push @list, {exe => $_->{'exe'}, pid => $_->{'pid'}};
			}
		}

		if (@list == 0) {
			# no process, wait for start
			usleep 20000;
			next;
		}

		# automatically attach if one process found and config allows it
		if (@list == 1 && $config{XKore_autoAttachIfOneExe}) {
			$pid = $list[0]->{'pid'};
			message TF("Ragnarok Online client found, pid = %i\n", $pid), "startup";

			$loop = 0;
			last;
		}

		# several exes, make choice
		message T("Found Ragnarok Online client(s), select one: (enter to rescan, quit to quit)\n"), "startup";
		my $qr;
		my $i = 0;
		foreach (@list) {
			$qr = $qr . TF("[%i] pid = %i (%s)\n", $i, $_->{'pid'}, $_->{'exe'});
			$i++;
		}
		my $input = $interface->query($qr, title => "Select Ragnarok Online client");
		if ($input eq "quit") {
			$quit = 1;
			$loop = 0;
			last;
		} elsif ($input eq "r" || !defined($input) || $input eq '' || $input !~ /^\d+$/) {
			next;
		} else {
			if ($input < 0 || $input >= @list) {
				error TF("Please enter a number between 0 and %i\n", @list - 1);
					next;
			}
			$pid = $list[$input]->{'pid'};
			message TF("Selected pid = %i\n", $pid), "startup";
			$loop = 0;
			last;
		}
	}

	return if $quit;

	sleep 1;

	# Inject DLL
	if($config{XKore_injectDLL}) {
		if (!$self->inject($pid)) {
			# Failed to inject
			$interface->errorDialog($@);
			exit 1;
		}
	}

	# Patch client
	$self->hackClient($pid) if ($config{XKore_bypassBotDetection});

	# Wait until the RO client has connected to us
	$self->waitForClient;
	message T("You can login with the Ragnarok Online client now.\n"), "startup";
	$timeout{'injectSync'}{'time'} = time;
}

##
# $net->inject(pid)
# pid: a process ID.
# Returns: 1 on success, 0 on failure.
#
# Inject NetRedirect.dll into an external process. On failure, $@ is set.
#
# This function is meant to be used internally only.
sub inject {
	my ($self, $pid) = @_;
	my $cwd = Win32::GetCwd();
	my $dllName = $config{XKore_dll} || 'NetRedirect.dll';
	my $dll;
	undef $@;
	foreach my $file ("$cwd\\src\\auto\\XSTools\\$dllName", "$cwd\\src\\auto\\XSTools\\win32\\$dllName", "$cwd\\$dllName") {
		if (-f $file) {
			$dll = $file;
			last;
		}
	}
	if (!$dll) {
		$@ = TF("Cannot find %s. Please check your installation.", $dllName);
		return 0;
	}
	if (Utils::Win32::InjectDLL($pid, $dll)) {
		return 1;
	} else {
		$@ = TF("Unable to inject %s",$dll);
		return undef;
	}
}

##
# $net->waitForClient()
# Returns: the socket which connects X-Kore to the client.
#
# Wait until the client has connected the X-Kore server.
#
# This function is meant to be used internally only.
sub waitForClient {
	my $self = shift;

	message T("Waiting for the Ragnarok Online client to connect to X-Kore..."), "startup";
	$self->{client} = $self->{server}->accept;
	$self->{incomingPackets} = '';
	$self->{serverPackets} = '';
	$self->{clientPackets} = '';
	delete $self->{connectionContext};
	$self->resetPacketState;
	# Translation Comment: Waiting for the Ragnarok Online client to connect to X-Kore...
	message " " . T("ready\n"), "startup";
	return $self->{client};
}

sub resetPacketState {
	my ($self) = @_;
	if ($incomingMessages) {
		$incomingMessages->clear;
		delete $incomingMessages->{nextMessageMightBeAccountID};
	}
	$outgoingClientMessages->clear if $outgoingClientMessages;
	$self->{tokenizer}->clear;
	$currentClientKey = 0;
	$messageSender->{encryption}->{crypt_key} = 0 if $messageSender && $messageSender->{encryption};
}

##
# $net->recv()
# Returns: Nothing
#
# Receive packets from the client. Then sort them into server-bound or client-bound;
#
# This is meant to be used internally only.
sub recv {
	my $self = shift;
	my $msg;

	return undef unless dataWaiting(\$self->{client});
	undef $@;
	eval {
		$self->{client}->recv($msg, 32 * 1024);
	};
	if (!defined $msg || length($msg) == 0 || $@) {
		delete $self->{client};
		return undef;
	}

	$self->{incomingPackets} .= $msg;

	while ($self->{incomingPackets} ne "") {
		# TCP can split both the three-byte header and its payload.
		last if (length($self->{incomingPackets}) < 3);

		my $type = substr($self->{incomingPackets}, 0, 1);
		my $len = unpack("v",substr($self->{incomingPackets}, 1, 2));

		last if (length($self->{incomingPackets}) < $len + 3);

		$msg = substr($self->{incomingPackets}, 3, $len);
		$self->{incomingPackets} = (length($self->{incomingPackets}) - $len - 3)?
			substr($self->{incomingPackets}, $len + 3, length($self->{incomingPackets}) - $len - 3)
			: "";
		if ($type eq "R") {
			if ($self->getState() == Network::IN_GAME_BUT_UNINITIALIZED && $self->{uninitializedCharacter}) {
				$self->clientSend($msg);
				next;
			}
			# Client-bound (or "from server") packets
			my $switch = uc(unpack("H2", substr($msg, 1, 1))) . uc(unpack("H2", substr($msg, 0, 1)));
			if (($switch eq "0071" || $switch eq "0092") && $currentClientKey && $messageSender->{encryption}->{crypt_key}) {
				$currentClientKey = $messageSender->{encryption}->{crypt_key_1};
				$messageSender->{encryption}->{crypt_key} = $messageSender->{encryption}->{crypt_key_1};
			}
			$self->{serverPackets} .= $msg;
		} elsif ($type eq "S") {
			# Server-bound (or "to server") packets
			if ($self->getState() == Network::IN_GAME_BUT_UNINITIALIZED && $self->{uninitializedCharacter}) {
				$self->serverSend($msg);
				$bytesSent += length($msg);
				next;
			}
			if($self->getState() eq Network::IN_GAME || $self->getState() eq Network::CONNECTED_TO_CHAR_SERVER) {
				$self->onClientData($msg);
				return undef;
			}
			$self->{clientPackets} .= $msg;
		} elsif ($type eq "C" && $len == 7 && ord(substr($msg, 0, 1)) == 1) {
			my ($address, $port) = unpack('x a4 n', $msg);
			my $changed = defined($self->{connectionContext}) && $self->{connectionContext} ne $msg;
			$self->{connectionContext} = $msg;
			if ($changed && $self->{uninitializedCharacter} && $masterServer && $port == $masterServer->{port} && $address eq inet_aton($masterServer->{ip})
				&& !(defined($map_ip) && defined($map_port) && $map_port == $port && inet_aton($map_ip) eq $address)) {
				$self->resetPacketState;
				$self->setState(Network::NOT_CONNECTED);
			}
		} elsif ($type eq "K") {
			# Keep-alive... useless.
		}
	}

	# Check if we need to send our sync
	if (timeOut($timeout{'injectSync'})) {
		$self->injectSync;
		$timeout{'injectSync'}{'time'} = time;
	}

	return 1;
}

##
# $net->hackClient(pid)
# pid: Process ID of a running (and official) Ragnarok Online client
#
# Hacks the client (non-nProtect GameGuard version) to remove bot detection.
# If the code is in the RO Client, it should find it fairly quick and patch, but
# if not it will spend a bit of time scanning through Ragnarok's memory. Perhaps
# there should be a config option to disable/enable this?
#
# Code Note: $original is a regexp match, and since 0x7C is '|', its escaped.
sub hackClient {
	my $self = shift;
	my $pid = shift;
	my $handle;

	my $pageSize = Utils::Win32::SystemInfo_PageSize();
	my $minAddr = Utils::Win32::SystemInfo_MinAppAddress();
	my $maxAddr = Utils::Win32::SystemInfo_MaxAppAddress();

	my $patchFind = pack('C*', 0x66, 0xA3) . '....'	# mov word ptr [xxxx], ax
		. pack('C*', 0xA0) . '....'		# mov al, byte ptr [xxxx]
		. pack('C*', 0x3C, 0x0A,		# cmp al, 0A
			0x66, 0x89, 0x0D) . '....';	# mov word ptr [xxxx], cx

	my $original = '\\' . pack('C*', 0x7C, 0x6D);	# jl 6D
							# (to be replaced by)
	my $patched = pack('C*', 0xEB, 0x6D);		# jmp 6D

	my $patchFind2 = pack('C*', 0xA1) . '....'	# mov eax, dword ptr [xxxx]
		. pack('C*', 0x8D, 0x4D, 0xF4,		# lea ecx, dword ptr [ebp+var_0C]
			0x51);				# push ecx


	$original = $patchFind . $original . $patchFind2;

	message T("Patching client to remove bot detection:\n"), "startup";

	# Open Ragnarok's process
	my $hnd = Utils::Win32::OpenProcess(0x638, $pid);

	# Loop through Ragnarok's memory
	my ($nextUpdate, $updateChar, $patchCount) = (0, '.', 0);
	for (my $i = $minAddr; $i < $maxAddr; $i += $pageSize) {
		# Status update...
		my $percent = int($i / ($maxAddr - $minAddr) * 100);
		if ($percent >= $nextUpdate) {
			if ($nextUpdate % 25 == 0) {
				if ($updateChar eq '.') {
					message $percent . '%';
				} else {
					message $updateChar . $percent . '%' . $updateChar;
				}
			} else {
				message $updateChar;
			}

			$updateChar = '.';
			$nextUpdate += 5;
		}

		# Ensure we can read/write the memory
		my $oldprot = Utils::Win32::VirtualProtectEx($hnd, $i, $pageSize, 0x40);

		if ($oldprot) {
			# Read the page
			my $data = Utils::Win32::ReadProcessMemory($hnd, $i, $pageSize);

			# Is the patched code in there?
			if ($data =~ m/($original)/) {
				# It is!
				my $matched = $1;

				# Generate the new code, based on the old.
				$patched = substr($matched, 0, length($patchFind)) . $patched;
				$patched = $patched . substr($matched, length($patchFind) + 2, length($patchFind2));

				# Patch the data
				$data =~ s/$original/$patched/;

				# Write the new code
				if (Utils::Win32::WriteProcessMemory($hnd, $i, $data)) {
					$updateChar = '*';
					$patchCount++;
				} else {
					$updateChar = '!';
				}
			}

		# Undo the protection change
		Utils::Win32::VirtualProtectEx($hnd, $i, $pageSize, $oldprot);
		}
	}
	message "\n";

	# Close Ragnarok's process
	Utils::Win32::CloseProcess($hnd);

	message TF("Client modified in %d places.\n", $patchCount), "startup";
}

#
# XKore::redirect([enabled])
# enabled: Whether you want to redirect (some) console messages to the RO client.
#
# Enable or disable console message redirection. Or, if $enabled is not given,
# returns whether message redirection is currently enabled.
#sub redirect {
#	my $arg = shift;
#	if ($arg) {
#		$redirect = $arg;
#	} else {
#		return $redirect;
#	}
#}

#sub redirectMessages {
#	my ($type, $domain, $level, $globalVerbosity, $message, $user_data) = @_;
#
#	return if ($type eq "debug" || $level > 0 || $conState != 5 || !$redirect);
#	return if ($domain =~ /^(connection|startup|pm|publicchat|guildchat|selfchat|emotion|drop|inventory|deal)$/);
#	return if ($domain =~ /^(attack|skill|list|info|partychat|npc)/);
#
#	$message =~ s/\n*$//s;
#	$message =~ s/\n/\\n/g;
#	main::sendMessage($messageSender, "k", $message);
#}
sub onClientData {
	my ($self, $msg) = @_;
	# A relay over TCP frames the client's bytes at read boundaries, so one packet
	# can span two S frames. Opt-in: holding bytes across frames trusts the packet
	# lengths in recvpackets, which per-frame handling does not depend on.
	if ($config{XKore_clientStream} && !$currentClientKey && !$messageSender->{encryption}->{crypt_key_3}) {
		$self->{tokenizer}->add($msg);
		$messageSender->forwardClientPacket($_) for $messageSender->process(
			$self->{tokenizer}, $clientPacketHandler
		);
		return;
	}
	my $additional_data;
	my $type;

	while (my $message = $self->{tokenizer}->readNext(\$type)) {
		$msg .= $message;
	}
	$self->decryptMessageID(\$msg);

	$msg = $self->{tokenizer}->slicePacket($msg, \$additional_data); # slice packet if needed

	$self->{tokenizer}->add($msg, 1);

	$messageSender->forwardClientPacket($_) for $messageSender->process(
		$self->{tokenizer}, $clientPacketHandler
	);

	$self->{tokenizer}->clear();

	if($additional_data) {
		$self->onClientData($additional_data);
	}
}

sub decryptMessageID {
	my ($self, $r_message) = @_;

	if(!$messageSender->{encryption}->{crypt_key} && $messageSender->{encryption}->{crypt_key_3}) {
		$currentClientKey = $messageSender->{encryption}->{crypt_key_1};
	} elsif(!$currentClientKey) {
		return;
	}

	my $messageID = unpack("v", $$r_message);

	# Saving Last Informations for Debug Log
	my $oldMID = $messageID;
	my $oldKey = ($currentClientKey >> 16) & 0x7FFF;

	# Calculating the Encryption Key
	$currentClientKey = ($currentClientKey * $messageSender->{encryption}->{crypt_key_3} + $messageSender->{encryption}->{crypt_key_2}) & 0xFFFFFFFF;

	# Xoring the Message ID
	$messageID = ($messageID ^ (($currentClientKey >> 16) & 0x7FFF)) & 0xFFFF;
	$$r_message = pack("v", $messageID) . substr($$r_message, 2);

	# Debug Log
	debug (sprintf("Decrypted MID : [%04X]->[%04X] / KEY : [0x%04X]->[0x%04X]\n", $oldMID, $messageID, $oldKey, ($currentClientKey >> 16) & 0x7FFF), "sendPacket", 0) if $config{debugPacket_sent};
}

sub getRecvPackets {
	return \%rpackets;
}

sub kore_map_changed {
	# Reset CryptKey when mapserver change
	if($currentClientKey && $messageSender->{encryption}->{crypt_key}) {
		debug (sprintf("Reseting Key in Map-Change: [0x%04X]->[0x%04X]\n", $currentClientKey, $messageSender->{encryption}->{crypt_key_1}));
		$currentClientKey = $messageSender->{encryption}->{crypt_key_1};
		$messageSender->{encryption}->{crypt_key} = $messageSender->{encryption}->{crypt_key_1};
	}
}

return 1;
