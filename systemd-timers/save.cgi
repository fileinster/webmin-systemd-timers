#!/usr/local/bin/perl
# Create or update a timer (and the service for its command)

require './systemd-timers-lib.pl';
our (%in, %text, %config);
&ReadParse();
&error_setup($text{'save_err'});

my $s = &parse_scope($in{'scope'});
&user_manager_running($s) || &error($text{'action_enotrunning'});
my $mode = $in{'mode'};
my ($t, $base);
if ($mode eq 'new') {
	$base = $in{'name'};
	$base =~ s/^\s+//; $base =~ s/\s+$//;
	$base =~ s/\.timer$//;
	&valid_timer_name($base) || &error($text{'save_ename'});
	&unit_exists($s, "$base.timer") &&
		&error(&text('save_eexists', &html_escape($base)));
	}
elsif ($mode eq 'edit' || $mode eq 'override') {
	$t = &get_timer($s, $in{'old'});
	$t || &error($text{'view_egone'});
	&timer_editable($t) eq $mode || &error($text{'edit_ereadonly'});
	$base = $t->{'base'};
	}
else {
	&error($text{'action_eaction'});
	}
my $name = "$base.timer";

############################################################################
# Validate the schedule
############################################################################
my %want;	# "Section/Key" => [ values ]
my $desc = $in{'desc'};
$desc =~ s/[\r\n]+/ /g;
$desc =~ s/^\s+//; $desc =~ s/\s+$//;
$want{'Unit/Description'} = $desc ne '' ? [ $desc ] : [ ];

my @idx = sort { $a <=> $b }
	  map { /^cal_preset_(\d+)$/ ? ($1) : () } keys %in;
my @cal;
my $n = 0;
foreach my $i (@idx) {
	$n++;
	my %f = map { $_ => $in{"cal_${_}_$i"} }
		    qw(preset every minute time mday month expr cron);
	$f{'days'} = [ split(/\0/, $in{"cal_days_$i"} || '') ];
	next if ($f{'preset'} eq 'custom' && $f{'expr'} !~ /\S/);
	my @exprs = &builder_to_calendars(\%f);
	@exprs || &error(&text('save_ecalrow', $n,
			$f{'preset'} eq 'cron' ? &html_escape(&cron_error()) :
			$text{'save_ecal_'.$f{'preset'}} || ''));
	foreach my $expr (@exprs) {
		my $r = &analyze_calendar($expr, 1);
		$r->{'error'} && &error(&text('save_ecal',
			&html_escape($expr), &html_escape($r->{'error'})));
		push(@cal, $expr);
		}
	}
$want{'Timer/OnCalendar'} = \@cal;

my $triggers = scalar(@cal);
foreach my $k (@MONOTONIC_KEYS) {
	my @v = grep { /\S/ } split(/\s*,\s*/, $in{$k} || '');
	foreach my $v (@v) {
		my $secs = &timespan_to_seconds($v);
		defined($secs) && $secs >= 0 ||
			&error(&text('save_espan', $text{'edit_'.$k},
				     &html_escape($v)));
		}
	$want{"Timer/$k"} = \@v;
	$triggers += @v;
	}

# Options. Booleans are only written when they differ from systemd's
# default, or were already set.
my $cur = $mode eq 'override' ? $t->{'base_effective'} :
	  $t ? $t->{'effective'} : { };
my %booldef = ( 'Persistent' => 0, 'WakeSystem' => 0,
		'RemainAfterElapse' => 1, 'FixedRandomDelay' => 0,
		'OnClockChange' => 0, 'OnTimezoneChange' => 0,
		'DeferReactivation' => 0 );
foreach my $k (sort keys %booldef) {
	next if (!&timer_supported($k));
	my $val = $in{$k} ? 1 : 0;
	if (exists($cur->{"Timer/$k"}) && @{$cur->{"Timer/$k"}} ||
	    $val != $booldef{$k}) {
		$want{"Timer/$k"} = [ $val ? 'yes' : 'no' ];
		}
	else {
		$want{"Timer/$k"} = [ ];
		}
	$triggers++ if ($val && ($k eq 'OnClockChange' ||
				 $k eq 'OnTimezoneChange'));
	}
$triggers || &error($text{'save_enotrigger'});

foreach my $k ('AccuracySec', 'RandomizedDelaySec', 'RandomizedOffsetSec') {
	next if (!&timer_supported($k));
	my $v = $in{$k};
	$v =~ s/^\s+//; $v =~ s/\s+$//;
	if ($v ne '') {
		defined(&timespan_to_seconds($v)) ||
			&error(&text('save_espan', $text{'edit_'.$k},
				     &html_escape($v)));
		}
	$want{"Timer/$k"} = $v ne '' ? [ $v ] : [ ];
	}

############################################################################
# Validate what to run, and write the service if needed
############################################################################
my ($svcname, $svcdoc, $svcpath);
if ($mode ne 'override') {
	if ($in{'svcmode'} eq 'existing') {
		$svcname = $in{'service'};
		$svcname || &error($text{'save_enoservice'});
		$svcname =~ /^[A-Za-z0-9:_.\-\\@]+\.service$/ &&
		    &unit_exists($s, $svcname) ||
			&error(&text('save_eservice', &html_escape($svcname)));
		}
	else {
		# Service with a command
		if ($t && &service_editable($t)) {
			$svcname = $t->{'service'};
			$svcpath = $t->{'service_path'};
			$svcdoc = $t->{'service_doc'};
			}
		else {
			$svcname = "$base.service";
			&unit_exists($s, $svcname) &&
				&error(&text('save_esvcexists',
					     &html_escape($svcname)));
			$svcpath = &local_unit_dir($s)."/$svcname";
			$svcdoc = &unit_parse("$MODULE_MARKER\n[Unit]\n\n".
					      "[Service]\nType=oneshot\n");
			}
		my $cmd = $in{'command'};
		$cmd =~ s/\r//g;
		$cmd =~ /\S/ || &error($text{'save_ecommand'});

		my %svc;
		$svc{'ExecStart'} = [ &encode_shell_command($cmd,
							    $config{'shell'}) ];
		if ($s->{'type'} eq 'system') {
			my $u = $in{'svc_user'};
			$u =~ s/^\s+//; $u =~ s/\s+$//;
			!$u || defined(getpwnam($u)) ||
				&error(&text('save_euser', &html_escape($u)));
			$svc{'User'} = $u ne '' && $u ne 'root' ? [ $u ] : [ ];
			my $g = $in{'svc_group'};
			$g =~ s/^\s+//; $g =~ s/\s+$//;
			!$g || defined(getgrnam($g)) ||
				&error(&text('save_egroup', &html_escape($g)));
			$svc{'Group'} = $g ne '' ? [ $g ] : [ ];
			}
		my $wd = $in{'workdir'};
		$wd =~ s/^\s+//; $wd =~ s/\s+$//;
		!$wd || $wd =~ /^-?\// || $wd eq '~' ||
			&error($text{'save_eworkdir'});
		$svc{'WorkingDirectory'} = $wd ne '' ? [ $wd ] : [ ];
		my @env;
		foreach my $l (split(/\r?\n/, $in{'env'})) {
			next if ($l !~ /\S/);
			$l =~ s/^\s+//;
			$l =~ /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/ ||
				&error(&text('save_eenv', &html_escape($l)));
			push(@env, &env_encode($1, $2));
			}
		$svc{'Environment'} = \@env;
		my $to = $in{'timeout'};
		$to =~ s/^\s+//; $to =~ s/\s+$//;
		!$to || defined(&timespan_to_seconds($to)) ||
			&error(&text('save_espan', $text{'edit_timeout'},
				     &html_escape($to)));
		$svc{'TimeoutStartSec'} = $to ne '' ? [ $to ] : [ ];
		$in{'nice'} eq '' || $in{'nice'} =~ /^-?\d+$/ &&
		    $in{'nice'} >= -20 && $in{'nice'} <= 19 ||
			&error($text{'save_enice'});
		$svc{'Nice'} = $in{'nice'} ne '' ? [ $in{'nice'} ] : [ ];

		&unit_set_value($svcdoc, 'Unit', 'Description',
				$desc ne '' ? $desc
					    : &text('save_svcdesc', $name));
		foreach my $k (sort keys %svc) {
			&unit_set_values($svcdoc, 'Service', $k,
					 @{$svc{$k}});
			}
		}
	$want{'Timer/Unit'} = $svcname eq "$base.service" ? [ ]
							  : [ $svcname ];
	}

############################################################################
# Write the files
############################################################################
my $path;
if ($mode eq 'override') {
	$path = $t->{'override'};
	my $doc = &read_unit($path);
	my %trigger = map { $_, 1 } @TIMER_LIST_KEYS;
	&unit_apply_trigger_override($doc, $t->{'base_effective'},
		{ map { $_ => $want{"Timer/$_"} } @TIMER_LIST_KEYS });
	foreach my $k (sort keys %want) {
		my ($sect, $key) = split(/\//, $k, 2);
		next if ($sect eq 'Timer' && $trigger{$key});
		&unit_apply_override($doc, $t->{'base_effective'}, $sect, $key,
				     0, @{$want{$k}});
		}
	if (&unit_is_empty($doc)) {
		&delete_unit_file($s, $path) if (-e $path);
		}
	else {
		&write_unit_file($s, $path, &unit_serialize($doc));
		}
	}
else {
	my $doc;
	if ($t) {
		$doc = $t->{'doc'};
		$path = $t->{'path'};
		}
	else {
		$doc = &unit_parse("$MODULE_MARKER\n[Unit]\n\n[Timer]\n\n".
				   "[Install]\nWantedBy=timers.target\n");
		$path = &local_unit_dir($s)."/$name";
		}
	foreach my $k (sort keys %want) {
		my ($sect, $key) = split(/\//, $k, 2);
		&unit_set_values($doc, $sect, $key, @{$want{$k}});
		}
	if ($svcdoc) {
		&write_unit_file($s, $svcpath, &unit_serialize($svcdoc));
		}
	&write_unit_file($s, $path, &unit_serialize($doc));
	}

&daemon_reload($s);
if (!$t) {
	if ($in{'enable'}) {
		&systemctl_or_error($s, "enable --now ".&unit_args($name),
				    $text{'save_eenable'});
		}
	}
elsif ($t->{'active'} eq 'active') {
	# Apply the new schedule
	&systemctl_or_error($s, "restart ".&unit_args($name),
			    $text{'save_erestart'});
	}

&log_action($t ? 'modify' : 'create', $s, $name,
	    { 'service' => $svcname, 'clone' => $in{'clone'} });
&redirect(&scope_url("view.cgi", $s, 'name' => $name,
		     'msg' => $t ? 'saved' : 'created'));
