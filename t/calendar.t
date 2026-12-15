#!/usr/bin/perl
# The schedule builder and plain-language descriptions
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/lib.pl";

# Builder fields -> expression -> builder fields round trips
my @cases = (
	[ { preset => 'minutes', every => 15 }, '*-*-* *:00/15:00' ],
	[ { preset => 'minutes', every => 1 }, '*-*-* *:*:00' ],
	[ { preset => 'hourly', minute => 5 }, '*-*-* *:05:00' ],
	[ { preset => 'daily', time => '03:30' }, '*-*-* 03:30:00' ],
	[ { preset => 'weekly', days => [ 'Mon', 'Fri' ], time => '09:00' },
	  'Mon,Fri *-*-* 09:00:00' ],
	[ { preset => 'monthly', mday => 1, time => '00:00' },
	  '*-*-01 00:00:00' ],
	[ { preset => 'monthly', mday => 'last', time => '23:00' },
	  '*-*~01 23:00:00' ],
	[ { preset => 'yearly', month => 12, mday => 25, time => '08:15' },
	  '*-12-25 08:15:00' ],
	);
foreach my $c (@cases) {
	my ($f, $expr) = @$c;
	is(builder_to_calendar($f), $expr, "build $f->{'preset'} -> $expr");
	is_deeply(calendar_to_builder($expr), $f, "parse $expr");
	}

is(builder_to_calendar({ preset => 'weekly', days => [ 'Fri', 'Mon' ],
			 time => '9:00' }),
   'Mon,Fri *-*-* 09:00:00', 'days are put in order, hour padded');
is(builder_to_calendar({ preset => 'custom', expr => ' Sat 4:00 ' }),
   'Sat 4:00', 'custom trimmed');
foreach my $bad ({ preset => 'daily', time => '25:00' },
		 { preset => 'daily', time => 'noon' },
		 { preset => 'weekly', days => [ ], time => '09:00' },
		 { preset => 'monthly', mday => 32, time => '09:00' },
		 { preset => 'yearly', mday => 1, time => '09:00' },
		 { preset => 'custom', expr => '  ' },
		 { preset => 'minutes', every => 0 }) {
	is(builder_to_calendar($bad), undef, "incomplete $bad->{'preset'}");
	}

# Shorthands and other user input are recognised where possible
is_deeply(calendar_to_builder('daily'), { preset => 'daily', time => '00:00' },
	  'daily shorthand');
is_deeply(calendar_to_builder('hourly'), { preset => 'hourly', minute => 0 },
	  'hourly shorthand');
is_deeply(calendar_to_builder('Mon..Fri 9:00'),
	  { preset => 'custom', expr => 'Mon..Fri 9:00' },
	  'ranges stay custom');
is_deeply(calendar_to_builder('*:0/10'),
	  { preset => 'minutes', every => 10 }, 'short every-10-minutes');
is_deeply(calendar_to_builder('*-*-* 12:00:30'),
	  { preset => 'custom', expr => '*-*-* 12:00:30' },
	  'seconds stay custom');

# Descriptions of normalized forms
my %desc = (
	'*-*-* 00:00:00'           => 'Every day at 00:00',
	'*-*-* 03:30:00'           => 'Every day at 03:30',
	'*-*-* 09,17:00:00'        => 'Every day at 09:00 and 17:00',
	'*-*-* *:00/15:00'         => 'Every 15 minutes',
	'*-*-* *:*:00'             => 'Every minute',
	'*-*-* *:00:00'            => 'Every hour, on the hour',
	'*-*-* *:30:00'            => 'Every hour at 30 minutes past',
	'*-*-* 00/6:00:00'         => 'Every 6 hours',
	'Mon..Fri *-*-* 08:30:00'  => 'On weekdays at 08:30',
	'Sat,Sun *-*-* 10:00:00'   => 'On weekends at 10:00',
	'Mon,Wed,Fri *-*-* 07:00:00' =>
		'On Monday, Wednesday and Friday at 07:00',
	'Mon *-*-* 00:00:00'       => 'On Monday at 00:00',
	'*-*-01 00:00:00'          => 'On the 1st of every month at 00:00',
	'*-*~01 23:00:00'          => 'On the last day of every month at 23:00',
	'*-12-25 08:00:00'         => 'Every year on December 25 at 08:00',
	'Mon..Fri *-*-* *:00/30:00' => 'Every 30 minutes, on weekdays',
	'*-*-* 09:00:00 Europe/London' =>
		'Every day at 09:00 (Europe/London time)',
	'Sat *-*-01..07 04:00:00'  =>
		'On the first Saturday of every month at 04:00',
	'Mon *-*-15..21 09:00:00'  =>
		'On the third Monday of every month at 09:00',
	'*-*-* 07..23:30:00'       => 'Every hour from 07:30 to 23:30',
	'Sat *-*-02..08 04:00:00'  => undef,
	'2027-01-01 00:00:00'      => undef,
	'*-*-* 12:00:30'           => undef,
	);
foreach my $e (sort keys %desc) {
	is(describe_calendar($e), $desc{$e}, "describe $e");
	}

# Every expression the builder produces is valid for systemd
SKIP: {
	skip 'systemd-analyze not available', scalar(@cases)
		if (system('systemd-analyze --version >/dev/null 2>&1') != 0);
	foreach my $c (@cases) {
		my $out = `systemd-analyze calendar '$c->[1]' 2>&1`;
		my ($r) = parse_analyze_calendar($out);
		ok($r && !$r->{'error'} && $r->{'normalized'},
		   "systemd accepts $c->[1]");
		}
	}

done_testing();
