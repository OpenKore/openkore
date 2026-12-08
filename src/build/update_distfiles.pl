#!/usr/bin/env perl
#########################################################################
#  OpenKore - Update Distfiles across distribution directories
#
#  Cross-platform script (Windows, Linux, macOS) that synchronizes each
#  directory's Distfiles with the files present on disk:
#    - Removes entries whose files no longer exist on disk
#    - Adds new files on disk (excluding dotfiles, build artifacts, and
#      gitignored files)
#########################################################################
use strict;
use warnings;
use FindBin qw($RealBin);
use File::Spec;
use File::Temp qw(tempfile);
use Getopt::Long qw(:config no_ignore_case);

my %OPT = (
	check   => 0,
	dry_run => 0,
	sort    => 0,
	verbose => 0,
	help    => 0,
);

GetOptions(
	'check'     => \$OPT{check},
	'dry-run|n' => \$OPT{dry_run},
	'sort'      => \$OPT{sort},
	'verbose|v' => \$OPT{verbose},
	'help|h'    => \$OPT{help},
) or die "Try '$0 --help' for usage.\n";

if ($OPT{help}) {
	print <<"USAGE";
Usage: perl src/build/update_distfiles.pl [options] [dir ...]

Synchronize Distfiles for all directories listed in makedist.sh (or only the
specified directories). Works on Windows, Linux, and macOS.

Options:
  --check       Exit with status 1 if any Distfiles needs updating (no writes)
  --dry-run, -n Preview additions and removals without modifying Distfiles
  --sort        Sort entries alphabetically in updated Distfiles
  --verbose, -v Print per-file additions and removals
  --help, -h    Show this help message
USAGE
	exit 0;
}

my $NO_WRITE = ($OPT{check} || $OPT{dry_run}) ? 1 : 0;
my $REPO_ROOT = File::Spec->rel2abs(File::Spec->catdir($RealBin, '..', '..'));

my %BUILD_META_FILES = map { $_ => 1 } qw(
	Distfiles
	makedist.sh
	SConstruct
	SConscript
);

my %RUNTIME_EXCLUDED_FILES = map { $_ => 1 } qw(
	errors.txt
	DUMP.txt
	config.log
	benchmark-results.txt
);

sub is_excluded_candidate {
	my ($name) = @_;

	return 1 if $BUILD_META_FILES{$name};
	return 1 if $RUNTIME_EXCLUDED_FILES{$name};
	return 1 if $name =~ /^\./;          # dotfiles (.gitignore, .DS_Store, .sconsign.dblite, etc.)
	return 1 if $name =~ /~$/;           # editor backups
	return 1 if $name =~ /\.(?:exe|dll|so|dylib|bundle|o|os|obj|a|lib|exp|pdb|pyc|pyo|wxparargs|zip|tar\.(?:gz|bz2|xz)|bak|orig|rej|tmp|swp|log)$/i;
	return 0;
}

sub read_makedist_dirs {
	my ($makedist_path) = @_;
	open my $fh, '<', $makedist_path or die "Cannot open $makedist_path: $!\n";

	my @dirs;
	my $in_dirs = 0;
	while (my $line = <$fh>) {
		$line =~ s/\r?\n$//;
		if (!$in_dirs) {
			if ($line =~ /^\s*DIRS=\((.*)$/) {
				$in_dirs = 1;
				my $rest = $1;
				$rest =~ s/#.*$//;
				for my $tok (split /\s+/, $rest) {
					next if $tok eq '' || $tok eq ')';
					push @dirs, $tok;
				}
				last if $line =~ /\)/;
			}
		} else {
			if ($line =~ /^\s*\)/) {
				last;
			}
			$line =~ s/#.*$//;
			for my $tok (split /\s+/, $line) {
				push @dirs, $tok if $tok ne '';
			}
		}
	}
	close $fh;

	die "Could not find DIRS=(...) in $makedist_path\n" unless @dirs;
	return @dirs;
}

sub normalize_rel_dir {
	my ($dir) = @_;
	$dir =~ s{\\}{/}g;
	$dir =~ s{^\./}{};
	$dir =~ s{/+$}{};
	return $dir eq '' ? '.' : $dir;
}

sub find_gitignored_paths {
	my ($repo_root, $rel_paths) = @_;
	return () unless @$rel_paths;
	return () unless -e File::Spec->catfile($repo_root, '.git');

	my ($in_fh, $in_path)   = tempfile('distfiles-in-XXXXXX', TMPDIR => 1, UNLINK => 1);
	my ($out_fh, $out_path) = tempfile('distfiles-out-XXXXXX', TMPDIR => 1, UNLINK => 1);
	close $out_fh;

	binmode $in_fh;
	for my $p (@$rel_paths) {
		print {$in_fh} "$p\0";
	}
	close $in_fh;

	my $null_dev = File::Spec->devnull();
	open my $saved_in,  '<&', \*STDIN  or die "Cannot dup STDIN: $!\n";
	open my $saved_out, '>&', \*STDOUT or die "Cannot dup STDOUT: $!\n";
	open my $saved_err, '>&', \*STDERR or die "Cannot dup STDERR: $!\n";

	my $rc = -1;
	eval {
		open STDIN,  '<', $in_path  or die "Cannot redirect STDIN: $!\n";
		open STDOUT, '>', $out_path or die "Cannot redirect STDOUT: $!\n";
		open STDERR, '>', $null_dev or die "Cannot redirect STDERR: $!\n";
		$rc = system('git', '-C', $repo_root, 'check-ignore', '--stdin', '-z');
	};
	my $err = $@;

	open STDIN,  '<&', $saved_in;
	open STDOUT, '>&', $saved_out;
	open STDERR, '>&', $saved_err;
	close $saved_in;
	close $saved_out;
	close $saved_err;

	die $err if $err;
	return () if $rc == -1;
	my $exit_code = $rc >> 8;
	return () unless ($exit_code == 0 || $exit_code == 1);

	open my $res_fh, '<:raw', $out_path or return ();
	local $/ = "\0";
	my %ignored;
	while (my $line = <$res_fh>) {
		chomp $line;
		$line =~ s{\\}{/}g;
		$ignored{$line} = 1 if $line ne '';
	}
	close $res_fh;
	return %ignored;
}

sub read_distfiles_raw {
	my ($path) = @_;
	return (exists => 0, eol => "\n", trailing_eol => 1, lines => [], entries => []) unless -f $path;

	open my $fh, '<:raw', $path or die "Cannot read $path: $!\n";
	local $/;
	my $raw = <$fh>;
	close $fh;
	$raw = '' unless defined $raw;

	my $eol = ($raw =~ /\r\n/) ? "\r\n" : "\n";
	my $trailing_eol = ($raw eq '' || $raw =~ /\n\z/) ? 1 : 0;

	my @raw_lines = split /\r?\n/, $raw, -1;
	pop @raw_lines while @raw_lines && $raw_lines[-1] =~ /^\s*$/;

	my @entries;
	my %seen;
	for my $line (@raw_lines) {
		my $trimmed = $line;
		$trimmed =~ s/^\s+|\s+$//g;
		next if $trimmed eq '';
		next if $seen{$trimmed}++;
		push @entries, $trimmed;
	}

	return (
		exists       => 1,
		eol          => $eol,
		trailing_eol => $trailing_eol,
		lines        => \@raw_lines,
		entries      => \@entries,
	);
}

sub list_directory_files {
	my ($abs_dir) = @_;
	opendir my $dh, $abs_dir or die "Cannot open directory $abs_dir: $!\n";
	my @files;
	while (my $entry = readdir $dh) {
		next if $entry eq '.' || $entry eq '..';
		my $full = File::Spec->catfile($abs_dir, $entry);
		next unless -f $full;
		push @files, $entry;
	}
	closedir $dh;
	return sort { lc($a) cmp lc($b) || $a cmp $b } @files;
}

my @target_dirs = @ARGV
	? map { normalize_rel_dir($_) } @ARGV
	: map { normalize_rel_dir($_) } read_makedist_dirs(File::Spec->catfile($REPO_ROOT, 'makedist.sh'));

my @all_candidates;
my %dir_disk_files;

for my $rel_dir (@target_dirs) {
	my $abs_dir = ($rel_dir eq '.')
		? $REPO_ROOT
		: File::Spec->catdir($REPO_ROOT, split m{/}, $rel_dir);

	if (!-d $abs_dir) {
		warn "Warning: directory does not exist, skipping: $rel_dir\n";
		next;
	}

	my @files = grep { !is_excluded_candidate($_) } list_directory_files($abs_dir);
	$dir_disk_files{$rel_dir} = \@files;
	for my $file (@files) {
		push @all_candidates, ($rel_dir eq '.' ? $file : "$rel_dir/$file");
	}
}

my %gitignored = find_gitignored_paths($REPO_ROOT, \@all_candidates);

my $updated_count = 0;
my $total_added = 0;
my $total_removed = 0;

for my $rel_dir (@target_dirs) {
	next unless exists $dir_disk_files{$rel_dir};

	my $abs_dir = ($rel_dir eq '.')
		? $REPO_ROOT
		: File::Spec->catdir($REPO_ROOT, split m{/}, $rel_dir);
	my $distfiles_path = File::Spec->catfile($abs_dir, 'Distfiles');

	my %info = read_distfiles_raw($distfiles_path);
	my @disk_files = grep {
		my $rel_path = ($rel_dir eq '.' ? $_ : "$rel_dir/$_");
		!$gitignored{$rel_path};
	} @{ $dir_disk_files{$rel_dir} };

	my %on_disk = map { $_ => 1 } @disk_files;
	my %existing_set;
	my @kept;
	my @removed;

	for my $entry (@{ $info{entries} }) {
		if (-f File::Spec->catfile($abs_dir, $entry)) {
			push @kept, $entry;
			$existing_set{$entry} = 1;
		} else {
			push @removed, $entry;
		}
	}

	my @added = grep { !$existing_set{$_} } @disk_files;
	my @final_entries = $OPT{sort}
		? sort { lc($a) cmp lc($b) || $a cmp $b } (@kept, @added)
		: (@kept, @added);

	my $order_changed = 0;
	if (@final_entries == @{ $info{entries} }) {
		for my $i (0 .. $#final_entries) {
			if ($final_entries[$i] ne $info{entries}[$i]) {
				$order_changed = 1;
				last;
			}
		}
	} else {
		$order_changed = 1;
	}

	next unless (@added || @removed || $order_changed || !$info{exists});

	$updated_count++;
	$total_added += scalar @added;
	$total_removed += scalar @removed;

	my $label = ($rel_dir eq '.') ? 'Distfiles' : "$rel_dir/Distfiles";
	print(($NO_WRITE ? "[would update] " : "[updated] ") . "$label (+" . scalar(@added) . " / -" . scalar(@removed) . ")\n");
	if ($OPT{verbose} || $NO_WRITE) {
		print "  + $_\n" for @added;
		print "  - $_\n" for @removed;
	}

	next if $NO_WRITE;

	my @out_lines;
	if (!$OPT{sort} && $info{exists}) {
		my %removed_set = map { $_ => 1 } @removed;
		my %seen_out;
		for my $line (@{ $info{lines} }) {
			my $trimmed = $line;
			$trimmed =~ s/^\s+|\s+$//g;
			if ($trimmed eq '') {
				push @out_lines, '';
				next;
			}
			next if $removed_set{$trimmed};
			next if $seen_out{$trimmed}++;
			push @out_lines, $trimmed;
		}
		push @out_lines, @added;
	} else {
		@out_lines = @final_entries;
	}

	my $eol = $info{eol};
	my $content = join($eol, @out_lines);
	$content .= $eol if @out_lines && $info{trailing_eol};

	open my $out, '>:raw', $distfiles_path or die "Cannot write $distfiles_path: $!\n";
	print {$out} $content;
	close $out;
}

print "Summary: $updated_count Distfiles " . ($NO_WRITE ? 'need update' : 'updated') . " (+$total_added added, -$total_removed removed).\n";

if ($OPT{check} && $updated_count > 0) {
	exit 1;
}
exit 0;
