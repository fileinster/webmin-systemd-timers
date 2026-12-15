#!/usr/bin/perl
# Time spans, timestamps and relative times
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/lib.pl";

my %spans = ( '30' => 30, '30s' => 30, '15min' => 900, '2h' => 7200,
	      '1d' => 86400, '1h 30min' => 5400, '1h30min' => 5400,
	      '1w' => 604800, '500ms' => 0.5, '2 hours' => 7200,
	      '1.5h' => 5400, 'infinity' => -1 );
foreach my $s (sort keys %spans) {
	is(timespan_to_seconds($s), $spans{$s}, "timespan $s");
	}
foreach my $bad ('', 'abc', '5 parsecs', '1h foo', '-5min') {
	is(timespan_to_seconds($bad), undef, "invalid timespan '$bad'");
	}

is(seconds_to_timespan(5400), '1h 30min', 'format 1h 30min');
is(seconds_to_timespan(86400), '1d', 'format 1d');
is(describe_duration(5400), '1 hour 30 minutes', 'describe 1h30');
is(describe_duration(60), '1 minute', 'describe 1 minute');
is(describe_duration(0), '0 seconds', 'describe zero');

my $now = 1_800_000_000;
is(relative_time($now + 30, $now), 'just now', 'just now');
is(relative_time($now + 300, $now), 'in 5 minutes', 'future minutes');
is(relative_time($now - 7200, $now), '2 hours ago', 'past hours');
is(relative_time($now + 86400*2 + 3600*3, $now), 'in 2 days 3 hours',
   'days and hours');

is(parse_systemd_timestamp('Mon 2026-12-14 23:00:00 UTC'), 1797289200,
   'UTC timestamp');
is(parse_systemd_timestamp('n/a'), undef, 'n/a timestamp');
is(parse_systemd_timestamp(''), undef, 'empty timestamp');

my @show = parse_systemctl_show(<<'OUT');
Id=a.timer
TimersCalendar={ OnCalendar=*-*-* 00:00:00 ; next_elapse=x }
TimersCalendar={ OnCalendar=Mon *-*-* 06:00:00 ; next_elapse=y }

Id=b.timer
Description=Has = sign
OUT
is(scalar(@show), 2, 'two units in show output');
like($show[0]->{'TimersCalendar'}, qr/00:00:00.*\n.*06:00:00/,
     'repeated properties are kept');
is($show[1]->{'Description'}, 'Has = sign', 'value with equals sign');

my @cal = parse_analyze_calendar(<<'OUT');
  Original form: daily
Normalized form: *-*-* 00:00:00
    Next elapse: Tue 2026-12-15 00:00:00 CET
       (in UTC): Mon 2026-12-14 23:00:00 UTC
       From now: 10h left
   Iteration #2: Wed 2026-12-16 00:00:00 CET
       (in UTC): Tue 2026-12-15 23:00:00 UTC
       From now: 1 day 10h left
Failed to parse calendar specification 'bogus': Invalid argument
Normalized form: *-*-01 00:00:00
    Next elapse: Fri 2027-01-01 00:00:00 CET
       (in UTC): Thu 2026-12-31 23:00:00 UTC
OUT
is(scalar(@cal), 3, 'three calendar results');
is($cal[2]->{'normalized'}, '*-*-01 00:00:00',
   'result without an original form line');
is_deeply($cal[2]->{'next'}, [ 1798758000 ], 'its next elapse');
is($cal[0]->{'normalized'}, '*-*-* 00:00:00', 'normalized form');
is_deeply($cal[0]->{'next'}, [ 1797289200, 1797375600 ],
	  'next elapses use exact UTC');
is($cal[1]->{'error'}, 'Invalid argument', 'error reported');

done_testing();
