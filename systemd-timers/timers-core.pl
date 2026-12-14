# timers-core.pl
# Pure-Perl helpers with no dependency on Webmin, so they can be unit tested
# in isolation. Human-readable strings come from the global %text hash
# (loaded from lang/en by Webmin, or by the test suite).

use strict;
use warnings;
no warnings 'once';
use Time::Local qw(timegm timelocal);

our %text;

# Timer directives that may be given several times. An empty assignment
# to any one of them resets all of them, calendar and monotonic alike
# (relevant for drop-in overrides).
our @TIMER_LIST_KEYS = qw(OnCalendar OnActiveSec OnBootSec OnStartupSec
			  OnUnitActiveSec OnUnitInactiveSec);
our @MONOTONIC_KEYS = qw(OnBootSec OnStartupSec OnActiveSec
			 OnUnitActiveSec OnUnitInactiveSec);

# Every [Timer] option with the systemd version that introduced it, in the
# order they are shown on the form.
our @TIMER_OPTIONS = (
	[ 'OnCalendar',          0,   'list'     ],
	[ 'OnBootSec',           0,   'list'     ],
	[ 'OnStartupSec',        0,   'list'     ],
	[ 'OnActiveSec',         0,   'list'     ],
	[ 'OnUnitActiveSec',     0,   'list'     ],
	[ 'OnUnitInactiveSec',   0,   'list'     ],
	[ 'Persistent',          212, 'bool'     ],
	[ 'AccuracySec',         209, 'timespan' ],
	[ 'RandomizedDelaySec',  229, 'timespan' ],
	[ 'FixedRandomDelay',    247, 'bool'     ],
	[ 'RandomizedOffsetSec', 258, 'timespan' ],
	[ 'OnClockChange',       242, 'bool'     ],
	[ 'OnTimezoneChange',    242, 'bool'     ],
	[ 'WakeSystem',          212, 'bool'     ],
	[ 'RemainAfterElapse',   229, 'bool'     ],
	[ 'DeferReactivation',   257, 'bool'     ],
	[ 'Unit',                0,   'string'   ],
	);

# timer_option_supported(name, systemd-version)
sub timer_option_supported
{
my ($name, $ver) = @_;
foreach my $o (@TIMER_OPTIONS) {
	return $ver >= $o->[1] if ($o->[0] eq $name);
	}
return 0;
}

############################################################################
# Unit file parsing and editing
#
# A parsed unit is a hashref { lines => [ entry, ... ] } where each entry is
#   { type => 'section', name => 'Timer', raw => '[Timer]' }
#   { type => 'key', section => 'Timer', key => 'OnCalendar',
#     value => 'daily', raw => "OnCalendar=daily" }
#   { type => 'other', section => ..., raw => '# comment' }
# 'raw' keeps the original text (including continuation lines) so untouched
# entries are written back exactly as they were.
############################################################################

# unit_parse(text) -> unit
sub unit_parse
{
my ($data) = @_;
$data = '' if (!defined($data));
my @src = split(/\r?\n/, $data, -1);
pop(@src) if (@src && $src[$#src] eq '');	# trailing newline
my @lines;
my $section = '';
for (my $i = 0; $i < @src; $i++) {
	my $l = $src[$i];
	if ($l =~ /^\s*[#;]/ || $l =~ /^\s*$/) {
		push(@lines, { type => 'other', section => $section,
			       raw => $l });
		}
	elsif ($l =~ /^\s*\[([^\]]+)\]\s*$/) {
		$section = $1;
		push(@lines, { type => 'section', name => $section,
			       raw => $l });
		}
	elsif ($l =~ /^\s*([A-Za-z0-9_\-\.]+)\s*=\s*(.*)$/) {
		my ($k, $v) = ($1, $2);
		my $raw = $l;
		# Backslash-newline continuation joins lines with a space
		while ($v =~ /\\$/ && $i+1 < @src) {
			$v =~ s/\\$//;
			$i++;
			$raw .= "\n".$src[$i];
			next if ($src[$i] =~ /^\s*[#;]/);
			$v .= ' '.$src[$i];
			}
		$v =~ s/\s+$//;
		push(@lines, { type => 'key', section => $section,
			       key => $k, value => $v, raw => $raw });
		}
	else {
		push(@lines, { type => 'other', section => $section,
			       raw => $l });
		}
	}
return { lines => \@lines };
}

# unit_serialize(unit) -> text
sub unit_serialize
{
my ($unit) = @_;
my $out = join("\n", map { $_->{'raw'} } @{$unit->{'lines'}});
return $out eq '' ? '' : $out."\n";
}

# unit_sections(unit) -> list of section names, in order
sub unit_sections
{
my ($unit) = @_;
return map { $_->{'name'} }
	   grep { $_->{'type'} eq 'section' } @{$unit->{'lines'}};
}

# unit_raw_values(unit, section, key) -> every assignment, including empty
# resets, in file order
sub unit_raw_values
{
my ($unit, $sect, $key) = @_;
return map { $_->{'value'} }
	   grep { $_->{'type'} eq 'key' && $_->{'section'} eq $sect &&
		  $_->{'key'} eq $key } @{$unit->{'lines'}};
}

# unit_get_values(unit, section, key) -> effective list of values, applying
# systemd's "empty assignment resets the list" rule
sub unit_get_values
{
my @rv;
foreach my $v (unit_raw_values(@_)) {
	if ($v eq '') { @rv = (); }
	else { push(@rv, $v); }
	}
return @rv;
}

# unit_get_value(unit, section, key) -> last value, or undef if not set
sub unit_get_value
{
my @v = unit_raw_values(@_);
return @v ? $v[$#v] : undef;
}

# unit_set_values(unit, section, key, value, ...)
# Replaces every assignment of key in section with the given values, at the
# position of the first existing assignment. With no values the key is
# removed. The section is created if needed.
sub unit_set_values
{
my ($unit, $sect, $key, @vals) = @_;
my $lines = $unit->{'lines'};
my @new = map { { type => 'key', section => $sect, key => $key,
		  value => $_, raw => "$key=$_" } } @vals;
my $first;
for (my $i = 0; $i < @$lines; $i++) {
	my $e = $lines->[$i];
	next if ($e->{'type'} ne 'key' || $e->{'section'} ne $sect ||
		 $e->{'key'} ne $key);
	if (!defined($first)) {
		$first = $i;
		}
	splice(@$lines, $i--, 1);
	}
if (defined($first)) {
	splice(@$lines, $first, 0, @new);
	return;
	}
return if (!@new);

# Insert after the last key of the section
my ($sidx, $last);
for (my $i = 0; $i < @$lines; $i++) {
	my $e = $lines->[$i];
	if ($e->{'type'} eq 'section') {
		last if (defined($sidx));
		$sidx = $i if ($e->{'name'} eq $sect);
		}
	elsif (defined($sidx) && $e->{'type'} eq 'key') {
		$last = $i;
		}
	}
if (defined($sidx)) {
	splice(@$lines, defined($last) ? $last+1 : $sidx+1, 0, @new);
	}
else {
	# New section at the end, separated by a blank line
	if (@$lines && $lines->[$#$lines]->{'raw'} !~ /^\s*$/) {
		push(@$lines, { type => 'other', section => '', raw => '' });
		}
	push(@$lines, { type => 'section', name => $sect,
			raw => "[$sect]" }, @new);
	}
}

# unit_set_value(unit, section, key, value)
# Sets a single value; an undef or empty value removes the key.
sub unit_set_value
{
my ($unit, $sect, $key, $val) = @_;
unit_set_values($unit, $sect, $key,
		defined($val) && $val ne '' ? ($val) : ());
}

# unit_effective(unit, ...) -> merged view of a unit and its drop-ins, as
# a hashref of "Section/Key" => [ values ]. Later files override earlier
# ones; empty assignments reset lists.
sub unit_effective
{
my (@units) = @_;
my %rv;
my %trigger = map { ("Timer/$_", 1) } @TIMER_LIST_KEYS;
foreach my $u (@units) {
	foreach my $e (@{$u->{'lines'}}) {
		next if ($e->{'type'} ne 'key');
		my $k = $e->{'section'}.'/'.$e->{'key'};
		if ($e->{'value'} eq '' && $trigger{$k}) {
			# Resets every trigger, not just this one
			$rv{$_} = [ ] foreach (keys %trigger);
			}
		elsif ($e->{'value'} eq '') {
			$rv{$k} = [ ];
			}
		else {
			push(@{$rv{$k}}, $e->{'value'});
			}
		}
	}
return \%rv;
}

# unit_apply_override(unit, &base, section, key, is-list, value, ...)
# Updates a drop-in override so that the effective setting of key becomes
# the given values, given the base (vendor) effective settings as returned
# by unit_effective. Assignments equal to the base are removed again.
sub unit_apply_override
{
my ($unit, $base, $sect, $key, $islist, @want) = @_;
my @b = @{$base->{"$sect/$key"} || []};
@b = ( $b[$#b] ) if (!$islist && @b);
if (join("\0", @b) eq join("\0", @want)) {
	unit_set_values($unit, $sect, $key);
	}
elsif ($islist) {
	unit_set_values($unit, $sect, $key, (@b ? ('') : ()), @want);
	}
else {
	unit_set_values($unit, $sect, $key, @want ? $want[$#want] : '');
	}
}

# unit_apply_trigger_override(unit, &base, &want)
# Like unit_apply_override, for the timer's triggers (OnCalendar and the
# monotonic On*Sec settings) as a group. want maps each trigger key to its
# list of values. Because an empty assignment to any trigger resets them
# all, an override that changes any trigger resets the lot and then lists
# every wanted trigger.
sub unit_apply_trigger_override
{
my ($unit, $base, $want) = @_;
my $same = 1;
foreach my $k (@TIMER_LIST_KEYS) {
	my @b = @{$base->{"Timer/$k"} || []};
	my @w = @{$want->{$k} || []};
	$same = 0 if (join("\0", @b) ne join("\0", @w));
	}
my $hadany = grep { @{$base->{"Timer/$_"} || []} } @TIMER_LIST_KEYS;
foreach my $k (@TIMER_LIST_KEYS) {
	unit_set_values($unit, 'Timer', $k);
	}
return if ($same);
my $first = 1;
foreach my $k (@TIMER_LIST_KEYS) {
	my @w = @{$want->{$k} || []};
	next if (!@w);
	unit_set_values($unit, 'Timer', $k, ($first && $hadany ? ('') : ()), @w);
	$first = 0;
	}
if ($first && $hadany) {
	# Every trigger was removed
	unit_set_values($unit, 'Timer', 'OnCalendar', '');
	}
}

# unit_is_empty(unit) -> true if the unit has no assignments at all
sub unit_is_empty
{
my ($unit) = @_;
return !grep { $_->{'type'} eq 'key' } @{$unit->{'lines'}};
}

# env_encode(name, value) -> value for an Environment= line
sub env_encode
{
my ($n, $v) = @_;
my $s = "$n=$v";
$s =~ s/\\/\\\\/g;
$s =~ s/"/\\"/g;
$s =~ s/%/%%/g;
return '"'.$s.'"';
}

# env_decode(environment-line-value) -> list of [ name, value ]
sub env_decode
{
my ($line) = @_;
my @rv;
my @words;
while ($line =~ /\S/) {
	$line =~ s/^\s+//;
	if ($line =~ s/^"((?:[^"\\]|\\.)*)"//) {
		push(@words, $1);
		}
	elsif ($line =~ s/^'((?:[^'\\]|\\.)*)'//) {
		push(@words, $1);
		}
	elsif ($line =~ s/^(\S+)//) {
		push(@words, $1);
		}
	else {
		last;
		}
	}
foreach my $w (@words) {
	$w =~ s/\\(.)/$1/g;
	$w =~ s/%%/%/g;
	push(@rv, [ $1, $2 ]) if ($w =~ /^([^=]+)=(.*)$/s);
	}
return @rv;
}

############################################################################
# Names
############################################################################

# valid_timer_name(name) -> 1 if usable as a unit base name
sub valid_timer_name
{
my ($n) = @_;
return 0 if (!defined($n) || $n eq '' || length($n) > 240);
return 0 if ($n !~ /^[A-Za-z0-9:_.\-\\]+$/);
return 0 if ($n =~ /^[\-.]/ || $n =~ /\.\./);
return 1;
}

# unit_base(name) -> name without .timer/.service suffix
sub unit_base
{
my ($n) = @_;
$n =~ s/\.(timer|service)$//;
return $n;
}

############################################################################
# Time spans and timestamps
############################################################################

our %TIMESPAN_UNITS = (
	'usec' => 0.000001, 'us' => 0.000001, "\x{b5}s" => 0.000001,
	'msec' => 0.001, 'ms' => 0.001,
	'seconds' => 1, 'second' => 1, 'sec' => 1, 's' => 1, '' => 1,
	'minutes' => 60, 'minute' => 60, 'min' => 60, 'm' => 60,
	'hours' => 3600, 'hour' => 3600, 'hr' => 3600, 'h' => 3600,
	'days' => 86400, 'day' => 86400, 'd' => 86400,
	'weeks' => 604800, 'week' => 604800, 'w' => 604800,
	'months' => 2629800, 'month' => 2629800, 'M' => 2629800,
	'years' => 31557600, 'year' => 31557600, 'y' => 31557600,
	);

# timespan_to_seconds(string) -> seconds (may be fractional), or undef if
# the string is not a valid systemd time span. "infinity" returns -1.
sub timespan_to_seconds
{
my ($s) = @_;
return undef if (!defined($s));
$s =~ s/^\s+//; $s =~ s/\s+$//;
return undef if ($s eq '');
return -1 if ($s eq 'infinity');
my $total = 0;
my $matched = 0;
while ($s ne '') {
	$s =~ s/^(\d+(?:\.\d+)?)\s*([A-Za-z\x{b5}]*)\s*// || return undef;
	my ($n, $u) = ($1, $2);
	return undef if (!exists($TIMESPAN_UNITS{$u}));
	$total += $n * $TIMESPAN_UNITS{$u};
	$matched++;
	}
return $matched ? $total : undef;
}

# seconds_to_timespan(seconds) -> compact systemd-style span, eg. "1h 30min"
sub seconds_to_timespan
{
my ($secs) = @_;
return '0' if (!$secs || $secs <= 0);
my @parts;
foreach my $u ([ 'y', 31557600 ], [ 'month', 2629800 ], [ 'w', 604800 ],
	       [ 'd', 86400 ], [ 'h', 3600 ], [ 'min', 60 ], [ 's', 1 ]) {
	if ($secs >= $u->[1]) {
		my $n = int($secs / $u->[1]);
		push(@parts, $n.$u->[0]);
		$secs -= $n * $u->[1];
		}
	}
if ($secs > 0.0005 && @parts < 2) {
	push(@parts, int($secs*1000+0.5).'ms');
	}
return join(' ', @parts) || '0';
}

# describe_duration(seconds) -> human text, eg. "1 hour 30 minutes"
sub describe_duration
{
my ($secs) = @_;
$secs = int($secs + 0.5);
return text_n('dur_seconds', 0) if ($secs <= 0);
my @parts;
foreach my $u ([ 'days', 86400 ], [ 'hours', 3600 ],
	       [ 'minutes', 60 ], [ 'seconds', 1 ]) {
	next if ($secs < $u->[1]);
	my $n = int($secs / $u->[1]);
	push(@parts, text_n('dur_'.$u->[0], $n));
	$secs -= $n * $u->[1];
	last if (@parts == 2);
	}
return join(' ', @parts);
}

# relative_time(epoch, [now]) -> "in 3 hours" / "5 minutes ago"
sub relative_time
{
my ($t, $now) = @_;
$now ||= time();
my $d = $t - $now;
my $abs = abs($d);
my $span;
if ($abs < 60) {
	return $text{'rel_now'};
	}
elsif ($abs < 3600) {
	$span = text_n('dur_minutes', int($abs/60));
	}
elsif ($abs < 86400) {
	my $h = int($abs/3600);
	my $m = int(($abs % 3600)/60);
	$span = text_n('dur_hours', $h);
	$span .= ' '.text_n('dur_minutes', $m) if ($h < 6 && $m);
	}
elsif ($abs < 86400*60) {
	my $dd = int($abs/86400);
	my $h = int(($abs % 86400)/3600);
	$span = text_n('dur_days', $dd);
	$span .= ' '.text_n('dur_hours', $h) if ($dd < 3 && $h);
	}
else {
	$span = text_n('dur_months', int($abs/2629800));
	}
return $d > 0 ? textf('rel_future', $span) : textf('rel_past', $span);
}

# text_n(key, n) -> singular/plural form "key_1" or "key_n" with $1 = n
sub text_n
{
my ($key, $n) = @_;
my $t = $n == 1 ? $text{$key.'_1'} : $text{$key.'_n'};
$t = "$n $key" if (!defined($t));
$t =~ s/\$1/$n/g;
return $t;
}

# textf(key, arg, ...) -> text with $1, $2.. substituted (like Webmin's
# &text, but usable without Webmin)
sub textf
{
my ($key, @args) = @_;
my $t = defined($text{$key}) ? $text{$key} : $key;
$t =~ s/\$(\d+)/defined($args[$1-1]) ? $args[$1-1] : ''/ge;
return $t;
}

# parse_systemd_timestamp(string) -> epoch or undef
# Accepts "Mon 2026-12-14 23:00:00 UTC" (as printed by systemctl and
# systemd-analyze). Times in UTC are converted exactly; any other zone is
# assumed to be the local zone of this host.
sub parse_systemd_timestamp
{
my ($s) = @_;
return undef if (!defined($s) || $s eq '' || $s eq 'n/a' || $s eq '0');
$s =~ /(\d{4})-(\d\d)-(\d\d)\s+(\d\d):(\d\d):(\d\d)(?:\.\d+)?\s*(\S*)/ ||
	return undef;
my @t = ($6, $5, $4, $3, $2-1, $1);
my $rv = eval { $7 eq 'UTC' || $7 eq 'GMT' ? timegm(@t) : timelocal(@t) };
return $rv;
}

# parse_systemctl_show(text) -> list of hashrefs, one per unit
sub parse_systemctl_show
{
my ($out) = @_;
my @rv;
my $cur;
foreach my $l (split(/\r?\n/, $out)) {
	if ($l eq '') {
		push(@rv, $cur) if ($cur && %$cur);
		$cur = undef;
		next;
		}
	my ($k, $v) = split(/=/, $l, 2);
	next if (!defined($v));
	$cur ||= { };
	# Some properties (eg. TimersCalendar) repeat, once per value
	$cur->{$k} = exists($cur->{$k}) ? $cur->{$k}."\n".$v : $v;
	}
push(@rv, $cur) if ($cur && %$cur);
return @rv;
}

# parse_analyze_calendar(output) -> list of results for each expression:
# { original, normalized, next => [ epoch, ... ], error }
sub parse_analyze_calendar
{
my ($out) = @_;
my @rv;
my $cur;
my $have_utc;
foreach my $l (split(/\r?\n/, $out)) {
	if ($l =~ /^\s*Original form:\s*(.*)$/) {
		$cur = { original => $1, next => [ ] };
		push(@rv, $cur);
		$have_utc = 0;
		}
	elsif ($l =~ /Failed to parse calendar specification '(.*)':\s*(.*)$/){
		push(@rv, { original => $1, error => $2, next => [ ] });
		$cur = undef;
		}
	elsif ($l =~ /^\s*Normalized form:\s*(.*)$/ &&
	       (!$cur || defined($cur->{'normalized'}))) {
		# The original form is omitted when it is already normalized
		$cur = { original => $1, normalized => $1, next => [ ] };
		push(@rv, $cur);
		}
	elsif (!$cur) {
		next;
		}
	elsif ($l =~ /^\s*Normalized form:\s*(.*)$/) {
		$cur->{'normalized'} = $1;
		}
	elsif ($l =~ /^\s*(Next elapse|Iter\.\s*#\d+|Iteration\s*#\d+):\s*(.+)$/) {
		my $t = parse_systemd_timestamp($2);
		push(@{$cur->{'next'}}, $t) if (defined($t));
		$have_utc = 0;
		}
	elsif ($l =~ /^\s*\(in UTC\):\s*(.+)$/) {
		# Exact UTC value is preferred over the local one
		my $t = parse_systemd_timestamp($1);
		$cur->{'next'}->[$#{$cur->{'next'}}] = $t
			if (defined($t) && @{$cur->{'next'}});
		}
	}
return @rv;
}

############################################################################
# Commands
#
# Commands typed by the user are run through a shell, so pipes, redirects
# and multiple lines work as they would in a terminal. They are stored as
#   ExecStart=/bin/sh -c '<escaped command>'
# where the escaping protects the text from systemd's own parsing:
# backslash and quote escapes, % specifiers and $ variable expansion.
############################################################################

# encode_shell_command(command, shell) -> ExecStart value
sub encode_shell_command
{
my ($cmd, $shell) = @_;
$shell ||= '/bin/sh';
$cmd =~ s/\r//g;
$cmd =~ s/^\s+//; $cmd =~ s/\s+$//;
$cmd =~ s/\\/\\\\/g;
$cmd =~ s/'/\\'/g;
$cmd =~ s/\n/\\n/g;
$cmd =~ s/\t/\\t/g;
$cmd =~ s/%/%%/g;
$cmd =~ s/\$/\$\$/g;
return "$shell -c '$cmd'";
}

# decode_shell_command(execstart, shell) -> original command, or undef if
# the ExecStart line was not written by encode_shell_command
sub decode_shell_command
{
my ($exec, $shell) = @_;
$shell ||= '/bin/sh';
return undef if (!defined($exec));
$exec =~ /^\Q$shell\E -c '((?:[^'\\]|\\.)*)'$/s || return undef;
my $c = $1;
my %esc = ( 'n' => "\n", 't' => "\t", '\\' => '\\', "'" => "'",
	    '"' => '"' );
$c =~ s/\\(.)/exists($esc{$1}) ? $esc{$1} : $1/ge;
$c =~ s/%%/%/g;
$c =~ s/\$\$/\$/g;
return $c;
}

############################################################################
# Calendar schedules: the friendly builder and descriptions
############################################################################

our @WEEKDAYS = qw(Mon Tue Wed Thu Fri Sat Sun);

# builder_to_calendar(&fields) -> calendar expression, or undef if the
# fields are incomplete. Fields:
#   preset  : minutes | hourly | daily | weekly | monthly | yearly | custom
#   every   : N minutes (minutes)
#   minute  : minute past the hour (hourly)
#   time    : HH:MM (daily, weekly, monthly, yearly)
#   days    : arrayref of Mon..Sun (weekly)
#   mday    : 1..31 or "last" (monthly, yearly)
#   month   : 1..12 (yearly)
#   expr    : raw expression (custom)
sub builder_to_calendar
{
my ($f) = @_;
my $p = $f->{'preset'} || 'custom';
if ($p eq 'custom') {
	my $e = defined($f->{'expr'}) ? $f->{'expr'} : '';
	$e =~ s/^\s+//; $e =~ s/\s+$//;
	return $e eq '' ? undef : $e;
	}
if ($p eq 'minutes') {
	my $n = $f->{'every'};
	return undef if (!defined($n) || $n !~ /^\d+$/ || $n < 1 || $n > 59);
	return $n == 1 ? '*-*-* *:*:00' : "*-*-* *:00/$n:00";
	}
if ($p eq 'hourly') {
	my $m = defined($f->{'minute'}) ? $f->{'minute'} : 0;
	return undef if ($m !~ /^\d+$/ || $m > 59);
	return sprintf('*-*-* *:%02d:00', $m);
	}
my $time = defined($f->{'time'}) ? $f->{'time'} : '';
$time =~ /^\s*(\d{1,2}):(\d{2})\s*$/ || return undef;
my ($hh, $mm) = ($1, $2);
return undef if ($hh > 23 || $mm > 59);
my $t = sprintf('%02d:%02d:00', $hh, $mm);
if ($p eq 'daily') {
	return "*-*-* $t";
	}
if ($p eq 'weekly') {
	my %want = map { $_, 1 } @{$f->{'days'} || []};
	my @d = grep { $want{$_} } @WEEKDAYS;
	return undef if (!@d);
	return join(',', @d)." *-*-* $t";
	}
my $md = defined($f->{'mday'}) ? $f->{'mday'} : '';
my $dpart;
if ($md eq 'last') {
	$dpart = '~01';
	}
elsif ($md =~ /^\d+$/ && $md >= 1 && $md <= 31) {
	$dpart = sprintf('-%02d', $md);
	}
else {
	return undef;
	}
if ($p eq 'monthly') {
	return "*-*$dpart $t";
	}
if ($p eq 'yearly') {
	my $mo = $f->{'month'};
	return undef if (!defined($mo) || $mo !~ /^\d+$/ || $mo < 1 ||
			 $mo > 12);
	return sprintf('*-%02d', $mo)."$dpart $t";
	}
return undef;
}

# builder_to_calendars(&fields) -> list of calendar expressions. Like
# builder_to_calendar, but a cron line can need two expressions (cron runs
# when either the day of month or the weekday matches, systemd needs
# both). Returns an empty list if the fields are incomplete or invalid;
# for cron lines $CRON_ERROR then says why.
sub builder_to_calendars
{
my ($f) = @_;
if (($f->{'preset'} || '') eq 'cron') {
	return cron_to_calendar($f->{'cron'});
	}
my $e = builder_to_calendar($f);
return defined($e) ? ($e) : ();
}

our $CRON_ERROR;

# cron_error() -> why the last cron line could not be converted, if it
# could not
sub cron_error
{
return $CRON_ERROR;
}

our %CRON_FIELDS = (
	'minute' => [ 0, 59 ], 'hour' => [ 0, 23 ], 'mday' => [ 1, 31 ],
	'month' => [ 1, 12 ], 'wday' => [ 0, 7 ] );
our @CRON_MONTHS = qw(jan feb mar apr may jun jul aug sep oct nov dec);
our @CRON_DAYS = qw(sun mon tue wed thu fri sat);
our %CRON_SPECIAL = (
	'@yearly' => '0 0 1 1 *', '@annually' => '0 0 1 1 *',
	'@monthly' => '0 0 1 * *', '@weekly' => '0 0 * * 0',
	'@daily' => '0 0 * * *', '@midnight' => '0 0 * * *',
	'@hourly' => '0 * * * *' );

# cron_to_calendar(cron-line) -> list of equivalent calendar expressions,
# or an empty list with $CRON_ERROR set
sub cron_to_calendar
{
my ($line) = @_;
$CRON_ERROR = undef;
$line = '' if (!defined($line));
$line =~ s/^\s+//; $line =~ s/\s+$//;
if ($line eq '') {
	$CRON_ERROR = $text{'cron_eempty'};
	return ();
	}
if ($line =~ /^@/) {
	if (lc($line) eq '@reboot') {
		$CRON_ERROR = $text{'cron_ereboot'};
		return ();
		}
	$line = $CRON_SPECIAL{lc($line)};
	if (!$line) {
		$CRON_ERROR = $text{'cron_especial'};
		return ();
		}
	}
my @f = split(/\s+/, $line);
if (@f != 5) {
	$CRON_ERROR = textf('cron_efields', scalar(@f));
	return ();
	}
my %v;
my @names = ('minute', 'hour', 'mday', 'month', 'wday');
for (my $i = 0; $i < 5; $i++) {
	my $r = cron_field($names[$i], $f[$i]);
	if (!$r) {
		$CRON_ERROR = textf('cron_efield', $f[$i],
				    $text{'cron_'.$names[$i]});
		return ();
		}
	$v{$names[$i]} = $r;
	}

my $time = cron_fmt($v{'hour'}).':'.cron_fmt($v{'minute'}).':00';
my $date = '*-'.cron_fmt($v{'month'}).'-'.cron_fmt($v{'mday'});
my $mdayall = $v{'mday'}->{'all'};
my $wdayall = $v{'wday'}->{'all'};
my $dow;
if (!$wdayall) {
	# Weekdays in systemd's order, Monday first, with ranges
	my %on = map { ($_ % 7, 1) } @{$v{'wday'}->{'values'}};
	my @order = (1, 2, 3, 4, 5, 6, 0);
	my @parts;
	for (my $i = 0; $i < 7; $i++) {
		next if (!$on{$order[$i]});
		my $j = $i;
		$j++ while ($j+1 < 7 && $on{$order[$j+1]});
		my ($a, $b) = map { ucfirst($CRON_DAYS[$order[$_]]) } ($i, $j);
		push(@parts, $j - $i >= 2 ? "$a..$b" :
			     $j > $i ? "$a,$b" : $a);
		$i = $j;
		}
	$dow = join(',', @parts);
	}
if ($mdayall || $wdayall) {
	return (($dow ? "$dow " : '')."$date $time");
	}
# Both restricted: cron runs if either matches
my $anyday = '*-'.cron_fmt($v{'month'}).'-*';
return ("$date $time", "$dow $anyday $time");
}

# cron_field(name, text) -> { all => 1 } or { values => [ ... ],
# step => n, start => n } for a cron field, or undef if invalid
sub cron_field
{
my ($name, $t) = @_;
my ($min, $max) = @{$CRON_FIELDS{$name}};
my @names = $name eq 'month' ? @CRON_MONTHS :
	    $name eq 'wday' ? @CRON_DAYS : ();
my $base = $name eq 'month' ? 1 : 0;
$t = lc($t);
for (my $i = 0; $i < @names; $i++) {
	$t =~ s/\b$names[$i]\b/$i+$base/ge;
	}
return { all => 1 } if ($t eq '*');
if ($t =~ /^\*\/(\d+)$/ && $1 > 0) {
	# Every n, from the start of the range
	return { values => [ map { $min + $_*$1 }
			     (0 .. int(($max-$min)/$1)) ],
		 start => $min, step => $1 };
	}
my %vals;
foreach my $item (split(/,/, $t)) {
	$item =~ /^(\*|\d+)(?:-(\d+))?(?:\/(\d+))?$/ || return undef;
	my ($a, $b, $step) = ($1, $2, $3);
	return undef if (defined($step) && $step < 1);
	if ($a eq '*') {
		return undef if (defined($b));
		($a, $b) = ($min, $max);
		}
	# "5/10" means every 10 starting from 5
	$b = defined($b) ? $b : defined($step) ? $max : $a;
	$step ||= 1;
	return undef if ($a < $min || $b > $max || $a > $b);
	for (my $n = $a; $n <= $b; $n += $step) {
		$vals{$n} = 1;
		}
	}
return undef if (!%vals);
if ($name eq 'wday' && $vals{7}) {
	delete($vals{7});
	$vals{0} = 1;
	}
my @v = sort { $a <=> $b } keys %vals;
# Every weekday is the same as any weekday
return { all => 1 } if ($name eq 'wday' && @v == 7);
return { values => \@v };
}

# cron_fmt(&field) -> systemd form of a cron field: *, 00/15, 01..05, 1,15
sub cron_fmt
{
my ($f) = @_;
return '*' if ($f->{'all'});
return sprintf('%02d/%d', $f->{'start'}, $f->{'step'}) if ($f->{'step'});
my @v = @{$f->{'values'}};
my @parts;
for (my $i = 0; $i < @v; $i++) {
	my $j = $i;
	$j++ while ($j+1 < @v && $v[$j+1] == $v[$j] + 1);
	if ($j - $i >= 2) {
		push(@parts, sprintf('%02d..%02d', $v[$i], $v[$j]));
		}
	else {
		push(@parts, map { sprintf('%02d', $v[$_]) } ($i .. $j));
		}
	$i = $j;
	}
return join(',', @parts);
}

# calendar_to_builder(expr) -> &fields for the builder, recognising the
# expressions builder_to_calendar produces (plus common shorthands).
# Anything else comes back as preset "custom".
sub calendar_to_builder
{
my ($e) = @_;
my $orig = $e;
$e = '' if (!defined($e));
$e =~ s/^\s+//; $e =~ s/\s+$//;
my %short = ( 'minutely' => '*-*-* *:*:00', 'hourly' => '*-*-* *:00:00',
	      'daily' => '*-*-* 00:00:00',
	      'monthly' => '*-*-01 00:00:00',
	      'weekly' => 'Mon *-*-* 00:00:00',
	      'yearly' => '*-01-01 00:00:00',
	      'annually' => '*-01-01 00:00:00' );
$e = $short{$e} if ($short{$e});
my $custom = { preset => 'custom', expr => $orig };
my $dow;
if ($e =~ /^([A-Za-z,]+)\s+(.*)$/) {
	($dow, $e) = ($1, $2);
	my @d = split(/,/, $dow);
	foreach my $d (@d) {
		return $custom if (!grep { $_ eq $d } @WEEKDAYS);
		}
	$dow = \@d;
	}
my ($date, $time) = $e =~ /^(\S+)\s+(\S+)$/ ? ($1, $2) : ('*-*-*', $e);
$date = "*-$date" if ($date =~ /^[^-~]+[-~][^-~]+$/);
# Time: HH:MM[:SS]
my @tp = split(/:/, $time);
return $custom if (@tp < 2 || @tp > 3);
my ($h, $m, $s) = (@tp, '00');
$s = '00' if (!defined($s));
return $custom if ($s ne '00' && $s ne '0');
if ($date eq '*-*-*' && !$dow && $h eq '*') {
	return { preset => 'minutes', every => 1 } if ($m eq '*');
	return { preset => 'minutes', every => int($1) }
		if ($m =~ /^0*\/(\d+)$/ && $1 >= 1 && $1 <= 59);
	return { preset => 'hourly', minute => int($m) }
		if ($m =~ /^\d+$/ && $m <= 59);
	return $custom;
	}
return $custom if ($h !~ /^\d+$/ || $m !~ /^\d+$/ || $h > 23 || $m > 59);
my $hhmm = sprintf('%02d:%02d', $h, $m);
if ($date eq '*-*-*') {
	return { preset => 'weekly', days => $dow, time => $hhmm } if ($dow);
	return { preset => 'daily', time => $hhmm };
	}
return $custom if ($dow);
if ($date =~ /^\*-\*-(\d+)$/ && $1 >= 1 && $1 <= 31) {
	return { preset => 'monthly', mday => int($1), time => $hhmm };
	}
if ($date eq '*-*~01' || $date eq '*-*~1') {
	return { preset => 'monthly', mday => 'last', time => $hhmm };
	}
if ($date =~ /^\*-(\d+)-(\d+)$/ && $1 >= 1 && $1 <= 12 &&
    $2 >= 1 && $2 <= 31) {
	return { preset => 'yearly', month => int($1), mday => int($2),
		 time => $hhmm };
	}
if ($date =~ /^\*-(\d+)~0?1$/ && $1 >= 1 && $1 <= 12) {
	return { preset => 'yearly', month => int($1), mday => 'last',
		 time => $hhmm };
	}
return $custom;
}

# describe_calendar(normalized-expression) -> plain-language description,
# or undef if the expression is too unusual to describe reliably.
# Expects the normalized form printed by "systemd-analyze calendar".
sub describe_calendar
{
my ($e) = @_;
return undef if (!defined($e));
my $tz = '';
if ($e =~ s/\s+(UTC|[A-Za-z]+\/[A-Za-z_\/\-]+)$//) {
	$tz = ' '.textf('cal_tz', $1);
	}
my ($dow, $date, $time);
if ($e =~ /^(\S+)\s+(\S+)\s+(\S+)$/) {
	($dow, $date, $time) = ($1, $2, $3);
	}
elsif ($e =~ /^(\S+)\s+(\S+)$/) {
	($date, $time) = ($1, $2);
	}
else {
	return undef;
	}
my ($h, $m, $s) = split(/:/, $time);
return undef if (!defined($s));
return undef if ($s ne '00');

# Which days
my $days;
if ($dow) {
	$days = describe_weekdays($dow);
	return undef if (!$days);
	}
my $datedesc;
if ($date eq '*-*-*') {
	$datedesc = undef;
	}
elsif ($date =~ /^\*-\*-(\d\d)$/) {
	$datedesc = textf('cal_monthday', ordinal(int($1)));
	}
elsif ($date =~ /^\*-\*-(01|08|15|22)\.\.(07|14|21|28)$/ && $2 - $1 == 6 &&
       (my $first = $1) && $dow && $dow =~ /^[A-Z][a-z]{2}$/) {
	# eg. "Sat *-*-01..07" is the first Saturday of the month
	my %idx = map { $WEEKDAYS[$_], $_ } (0..6);
	$datedesc = textf('cal_nthday', $text{'nth_'.(($first+6)/7)},
			  $text{'day_'.$idx{$dow}});
	$days = undef;
	}
elsif ($date =~ /^\*-\*~01$/) {
	$datedesc = $text{'cal_lastday'};
	}
elsif ($date =~ /^\*-(\d\d)-(\d\d)$/ && $1 >= 1 && $1 <= 12) {
	$datedesc = textf('cal_yearday', $text{'month_'.int($1)}, int($2));
	}
elsif ($date =~ /^\*-(\d\d)~01$/ && $1 >= 1 && $1 <= 12) {
	$datedesc = textf('cal_yearlast', $text{'month_'.int($1)});
	}
else {
	return undef;
	}

# Which times
my $timedesc;
my $freq;	# frequent schedules read better with the frequency first
if ($h eq '*' && $m eq '*') {
	$freq = $text{'cal_everymin'};
	}
elsif ($h eq '*' && $m =~ /^00\/(\d+)$/) {
	$freq = textf('cal_everynmin', int($1));
	}
elsif ($h eq '*' && $m eq '00') {
	$freq = $text{'cal_everyhour'};
	}
elsif ($h eq '*' && $m =~ /^\d\d$/) {
	$freq = textf('cal_everyhourat', int($m));
	}
elsif ($h =~ /^00\/(\d+)$/ && (my $hrs = $1) && $m =~ /^\d\d$/) {
	$freq = textf('cal_everynhours', int($hrs));
	$freq .= ' '.textf('cal_pastthehour', int($m)) if ($m ne '00');
	}
elsif ($h =~ /^(\d\d)\.\.(\d\d)$/ && (my @hr = ($1, $2)) &&
       $m =~ /^\d\d$/) {
	$freq = textf('cal_hourrange', "$hr[0]:$m", "$hr[1]:$m");
	}
elsif ($h =~ /^\d\d(,\d\d)*$/ && $m =~ /^\d\d(,\d\d)*$/) {
	my @times;
	foreach my $hh (split(/,/, $h)) {
		foreach my $mm (split(/,/, $m)) {
			push(@times, "$hh:$mm");
			}
		}
	return undef if (@times > 6);
	$timedesc = textf('cal_at', join_list(@times));
	}
else {
	return undef;
	}

my $rv;
if (defined($freq)) {
	$rv = $freq;
	$rv .= ', '.$days if ($days);
	$rv .= ', '.$datedesc if ($datedesc);
	}
elsif ($datedesc) {
	$rv = ucfirst($datedesc);
	$rv .= ' '.textf('cal_if', $days) if ($days);
	$rv .= ' '.$timedesc;
	}
elsif ($days) {
	$rv = ucfirst($days).' '.$timedesc;
	}
else {
	$rv = $text{'cal_everyday'}.' '.$timedesc;
	}
return $rv.$tz;
}

# describe_weekdays("Mon..Fri" / "Sat,Sun" / ...) -> text or undef
sub describe_weekdays
{
my ($dow) = @_;
my %idx = map { $WEEKDAYS[$_], $_ } (0..6);
my %on;
foreach my $p (split(/,/, $dow)) {
	if ($p =~ /^(\w+)\.\.(\w+)$/) {
		return undef if (!exists($idx{$1}) || !exists($idx{$2}));
		for (my $i = $idx{$1}; ; $i = ($i+1) % 7) {
			$on{$i} = 1;
			last if ($i == $idx{$2});
			}
		}
	elsif (exists($idx{$p})) {
		$on{$idx{$p}} = 1;
		}
	else {
		return undef;
		}
	}
my $key = join('', map { $on{$_} ? 1 : 0 } (0..6));
return $text{'cal_weekdays'} if ($key eq '1111100');
return $text{'cal_weekends'} if ($key eq '0000011');
return $text{'cal_everyday'} if ($key eq '1111111');
my @names = map { $text{'day_'.$_} } grep { $on{$_} } (0..6);
return textf('cal_ondays', join_list(@names));
}

# join_list(a, b, c) -> "a, b and c"
sub join_list
{
my @l = @_;
return '' if (!@l);
return $l[0] if (@l == 1);
my $last = pop(@l);
return join(', ', @l).' '.$text{'cal_and'}.' '.$last;
}

# ordinal(n) -> "1st", "2nd", ...
sub ordinal
{
my ($n) = @_;
my $sfx = 'th';
if ($n % 100 < 11 || $n % 100 > 13) {
	$sfx = $n % 10 == 1 ? 'st' : $n % 10 == 2 ? 'nd' :
	       $n % 10 == 3 ? 'rd' : 'th';
	}
return $text{'ordinal_fmt'} ? textf('ordinal_fmt', $n) : $n.$sfx;
}

1;
