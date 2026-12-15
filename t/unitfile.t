#!/usr/bin/perl
# Parsing and editing systemd unit files
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/lib.pl";

my $src = <<'UNIT';
# A comment that must survive
[Unit]
Description=Nightly backup

[Timer]
OnCalendar=daily
OnCalendar=Mon 12:00
Persistent=true
ExecStartPre=/bin/foo \
  --bar
; another comment
Custom=kept

[Install]
WantedBy=timers.target
UNIT

my $u = unit_parse($src);
is(unit_serialize($u), $src, 'round trip is exact');
is_deeply([ unit_sections($u) ], [ 'Unit', 'Timer', 'Install' ], 'sections');
is_deeply([ unit_get_values($u, 'Timer', 'OnCalendar') ],
	  [ 'daily', 'Mon 12:00' ], 'list values');
is(unit_get_value($u, 'Timer', 'Persistent'), 'true', 'scalar value');
is(unit_get_value($u, 'Timer', 'ExecStartPre'), '/bin/foo    --bar',
   'continuation lines are joined');
is(unit_get_value($u, 'Timer', 'Missing'), undef, 'missing key');

# Replacing a list keeps its position and other lines
unit_set_values($u, 'Timer', 'OnCalendar', '*-*-* 03:00:00');
my $out = unit_serialize($u);
like($out, qr/\[Timer\]\nOnCalendar=\*-\*-\* 03:00:00\nPersistent=true/,
     'list replaced in place');
like($out, qr/^# A comment that must survive/, 'comment kept');
like($out, qr/; another comment\nCustom=kept/, 'unknown keys kept');

# Removing
unit_set_values($u, 'Timer', 'Persistent');
unlike(unit_serialize($u), qr/Persistent/, 'key removed');

# Adding to an existing section goes after its last key
unit_set_value($u, 'Timer', 'AccuracySec', '1s');
like(unit_serialize($u), qr/Custom=kept\nAccuracySec=1s\n\n\[Install\]/,
     'new key appended to section');

# Adding a new section
unit_set_value($u, 'Service', 'Type', 'oneshot');
like(unit_serialize($u), qr/WantedBy=timers.target\n\n\[Service\]\nType=oneshot\n$/,
     'new section at end');

# Empty value removes
unit_set_value($u, 'Service', 'Type', '');
unlike(unit_serialize($u), qr/Type=/, 'empty value removes key');

# Empty document
my $e = unit_parse('');
unit_set_value($e, 'Timer', 'OnCalendar', 'daily');
is(unit_serialize($e), "[Timer]\nOnCalendar=daily\n", 'build from nothing');
ok(!unit_is_empty($e), 'not empty');
ok(unit_is_empty(unit_parse("# just a comment\n")), 'comment only is empty');

# Reset semantics and merging with drop-ins
my $vendor = unit_parse("[Timer]\nOnCalendar=daily\nPersistent=yes\n");
my $drop = unit_parse("[Timer]\nOnCalendar=\nOnCalendar=weekly\n".
		      "Persistent=no\n");
my $eff = unit_effective($vendor, $drop);
is_deeply($eff->{'Timer/OnCalendar'}, [ 'weekly' ], 'drop-in resets list');
is($eff->{'Timer/Persistent'}->[-1], 'no', 'drop-in overrides scalar');
is_deeply([ unit_get_values($drop, 'Timer', 'OnCalendar') ], [ 'weekly' ],
	  'empty assignment resets within one file');

# An empty assignment to any trigger resets all of them
my $mixed = unit_effective(unit_parse(
	"[Timer]\nOnCalendar=daily\nOnBootSec=5min\nOnUnitActiveSec=\n".
	"OnUnitActiveSec=1d\n"));
is_deeply($mixed->{'Timer/OnCalendar'}, [ ], 'trigger reset clears calendar');
is_deeply($mixed->{'Timer/OnBootSec'}, [ ], 'trigger reset clears others');
is_deeply($mixed->{'Timer/OnUnitActiveSec'}, [ '1d' ], 'later values kept');

# Overrides only contain differences from the vendor file
my $base = unit_effective($vendor);
my $ov = unit_parse('');
unit_apply_trigger_override($ov, $base, { 'OnCalendar' => [ 'Mon 04:00' ] });
unit_apply_override($ov, $base, 'Timer', 'Persistent', 0, 'yes');
unit_apply_override($ov, $base, 'Timer', 'AccuracySec', 0, '1s');
is(unit_serialize($ov),
   "[Timer]\nOnCalendar=\nOnCalendar=Mon 04:00\nAccuracySec=1s\n",
   'override resets triggers and skips unchanged values');
unit_apply_trigger_override($ov, $base, { 'OnCalendar' => [ 'daily' ] });
unlike(unit_serialize($ov), qr/OnCalendar/,
       'setting back to vendor value removes override');
unit_apply_override($ov, $base, 'Timer', 'Persistent', 0);
like(unit_serialize($ov), qr/^Persistent=$/m, 'clearing a scalar resets it');

# Changing one trigger of a vendor timer with several keeps the others
my $v2 = unit_parse("[Timer]\nOnStartupSec=5min\nOnUnitActiveSec=1d\n");
my $b2 = unit_effective($v2);
my $o2 = unit_parse('');
unit_apply_trigger_override($o2, $b2, { 'OnCalendar' => [ '*-*-* 05:00:00' ],
					'OnStartupSec' => [ '5min' ],
					'OnUnitActiveSec' => [ '2d' ] });
is(unit_serialize($o2),
   "[Timer]\nOnCalendar=\nOnCalendar=*-*-* 05:00:00\nOnStartupSec=5min\n".
   "OnUnitActiveSec=2d\n", 'one reset, then every trigger');
my $e2 = unit_effective($v2, $o2);
is_deeply([ map { @{$e2->{"Timer/$_"}} } qw(OnCalendar OnStartupSec
					   OnUnitActiveSec) ],
	  [ '*-*-* 05:00:00', '5min', '2d' ], 'merged result is as wanted');
my $o3 = unit_parse('');
unit_apply_trigger_override($o3, $b2, { });
is(unit_serialize($o3), "[Timer]\nOnCalendar=\n", 'removing every trigger');

done_testing();
