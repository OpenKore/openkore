use strict;
use warnings;

for my $file (qw(XS/Bitmap.xs XS/Icon.xs)) {
	open my $in, '<', $file or die "$file: $!";
	local $/;
	my $source = <$in>;
	close $in;
	$source =~ s{(#if WXPERL_W_VERSION_LT\( 3, 3, )1( \)\s+void\s+(?:GetHandlers|wxIcon::SetDepth)\()}{${1}0$2}
		or die "Unsupported WxPerl source: $file\n";
	open my $out, '>', $file or die "$file: $!";
	print {$out} $source;
	close $out or die "$file: $!";
}

my $file = 'ext/propgrid/cpp/propgrid_compat.h';
open my $in, '<', $file or die "$file: $!";
local $/;
my $source = <$in>;
close $in;
$source =~ s/^#define wxPGFlags wxPGPropertyFlags\s*$//m
	or die "Unsupported WxPerl source: $file\n";
$source .= "\n#if WXPERL_W_VERSION_LT( 3, 3, 1 )\n#define wxPGFlags wxPGPropertyFlags\n#endif\n";
open my $out, '>', $file or die "$file: $!";
print {$out} $source;
close $out or die "$file: $!";

$file = 'ext/propgrid/cpp/propgrid_constants.cpp';
open $in, '<', $file or die "$file: $!";
$source = <$in>;
close $in;
$source =~ s/return n;/return static_cast<double>(n);/
	or die "Unsupported WxPerl source: $file\n";
open $out, '>', $file or die "$file: $!";
print {$out} $source;
close $out or die "$file: $!";
