# Shared test setup: loads the pure-Perl core and the English strings,
# without needing Webmin.
use strict;
use warnings;
use FindBin;

our %text;
my $mod = "$FindBin::Bin/../systemd-timers";
open(my $fh, '<', "$mod/lang/en") || die "lang/en: $!";
while (<$fh>) {
	chomp;
	next if (/^#/ || !/=/);
	my ($k, $v) = split(/=/, $_, 2);
	$text{$k} = $v;
	}
close($fh);
require "$mod/timers-core.pl";

1;
