# systemd-timers-lib.pl
# Functions for managing systemd timers, for both the system service
# manager and per-user service managers.

BEGIN { push(@INC, ".."); };
use WebminCore;
use POSIX ();
use IO::Handle;
&init_config();
require "$module_root_directory/timers-core.pl";

our (%config, %gconfig, %text, %in, $module_root_directory, $module_name);

our $SYSTEM_DIR = '/etc/systemd/system';
our $MODULE_MARKER = '# Created by the Webmin systemd-timers module';
our $OVERRIDE_NAME = 'override.conf';
our @VENDOR_USER_DIRS = ('/etc/systemd/user', '/usr/local/lib/systemd/user',
			 '/usr/lib/systemd/user', '/lib/systemd/user');

############################################################################
# Environment
############################################################################

# systemd_version() -> major version number, eg. 252
sub systemd_version
{
if (!defined($main::systemd_version_cache)) {
	my $out = &backquote_command("systemctl --version 2>/dev/null");
	$main::systemd_version_cache = $out =~ /systemd\s+(\d+)/ ? $1 : 0;
	}
return $main::systemd_version_cache;
}

# timer_supported(option) -> true if this host's systemd knows the option
sub timer_supported
{
my ($opt) = @_;
return &timer_option_supported($opt, &systemd_version());
}

############################################################################
# Scopes: "system" or "user:<name>"
############################################################################

# parse_scope(scope) -> { type => 'system' } or
#                       { type => 'user', user => name, uid, gid, home }
# Calls error() for an unknown or disallowed user.
sub parse_scope
{
my ($scope) = @_;
$scope ||= 'system';
return { type => 'system', id => 'system' } if ($scope eq 'system');
$scope =~ /^user:(.+)$/ || &error($text{'scope_einvalid'});
my $name = $1;
&error($text{'scope_euser'}) if (!$config{'user_timers'});
my @u = getpwnam($name);
@u || &error(&text('scope_enouser', &html_escape($name)));
&error(&text('scope_eroot', &html_escape($name)))
	if ($u[2] < $config{'min_uid'} && $u[2] != 0);
return { type => 'user', id => "user:$u[0]", user => $u[0],
	 uid => $u[2], gid => $u[3], home => $u[7], uinfo => \@u };
}

# scope_label(&scope) -> "System" / "User phil"
sub scope_label
{
my ($s) = @_;
return $s->{'type'} eq 'system' ? $text{'scope_system'}
				 : &text('scope_user', $s->{'user'});
}

# list_scope_users() -> list of user names whose timers can be managed
sub list_scope_users
{
return ( ) if (!$config{'user_timers'});
my @rv;
setpwent();
while(my @u = getpwent()) {
	next if ($u[2] < $config{'min_uid'} || $u[2] >= 60000);
	next if ($u[8] =~ /(nologin|false)$/ && !-d "/run/user/$u[2]");
	if ($config{'user_timers'} == 2 ||
	    -d "/run/user/$u[2]" ||
	    &user_lingering($u[0]) ||
	    glob(quotemeta("$u[7]/.config/systemd/user")."/*.timer")) {
		push(@rv, $u[0]);
		}
	}
endpwent();
my %seen;
return sort { $a cmp $b } grep { !$seen{$_}++ } @rv;
}

# user_manager_running(&scope) -> true if the user's service manager runs
sub user_manager_running
{
my ($s) = @_;
return 1 if ($s->{'type'} eq 'system');
return -S "/run/user/$s->{'uid'}/systemd/private";
}

# user_lingering(name) -> true if lingering is enabled for the user
sub user_lingering
{
my ($name) = @_;
return -e "/var/lib/systemd/linger/$name";
}

# local_unit_dir(&scope) -> directory where this module writes unit files
sub local_unit_dir
{
my ($s) = @_;
return $s->{'type'} eq 'system' ? $SYSTEM_DIR
				: "$s->{'home'}/.config/systemd/user";
}

# unit_origin(&scope, path) -> local | vendor | runtime | none
sub unit_origin
{
my ($s, $path) = @_;
return 'none' if (!$path);
return 'runtime' if ($path =~ /^\/run\//);
my $ld = &local_unit_dir($s);
return 'local' if ($path =~ /^\Q$ld\E\/[^\/]+$/);
return 'vendor';
}

############################################################################
# Running commands
############################################################################

# systemctl_command(&scope, args) -> shell command
sub systemctl_command
{
my ($s, $args) = @_;
if ($s->{'type'} eq 'system') {
	return "LC_ALL=C systemctl --no-pager $args";
	}
my $env = "env LC_ALL=C XDG_RUNTIME_DIR=/run/user/$s->{'uid'} ".
	  "systemctl --user --no-pager $args";
# Already running as that user (eg. a non-root Webmin)
return $env if ($< == $s->{'uid'});
return "runuser -u ".quotemeta($s->{'user'})." -- $env";
}

# run_systemctl(&scope, args) -> (exit-status, stdout, stderr)
sub run_systemctl
{
my ($s, $args) = @_;
my ($out, $err) = ('', '');
my $rv = &execute_command(&systemctl_command($s, $args), undef,
			  \$out, \$err, 0, 1);
return ($rv, $out, $err);
}

# systemctl_or_error(&scope, args, error-prefix)
sub systemctl_or_error
{
my ($s, $args, $prefix) = @_;
my ($rv, $out, $err) = &run_systemctl($s, $args);
if ($rv) {
	&error(($prefix ? $prefix.' : ' : '').
	       "<pre>".&html_escape($err || $out)."</pre>");
	}
return $out;
}

# daemon_reload(&scope)
sub daemon_reload
{
my ($s) = @_;
&systemctl_or_error($s, "daemon-reload", $text{'err_reload'});
}

# unit_args(name, ...) -> quoted unit names for a command line
sub unit_args
{
return join(' ', map { quotemeta($_) } @_);
}

############################################################################
# Listing and inspecting timers
############################################################################

our @TIMER_PROPS = qw(Id Description LoadState ActiveState SubState
		      UnitFileState FragmentPath DropInPaths Triggers
		      NextElapseUSecRealtime NextElapseUSecMonotonic
		      LastTriggerUSec Result TimersCalendar TimersMonotonic);
our @SERVICE_PROPS = qw(Id Description LoadState ActiveState SubState Result
			ExecMainStatus ExecMainCode ExecMainStartTimestamp
			ExecMainExitTimestamp FragmentPath DropInPaths User
			UnitFileState);

# show_units(&scope, &props, unit, ...) -> hashref of unit name => props
sub show_units
{
my ($s, $props, @units) = @_;
return { } if (!@units);
my %rv;
local $ENV{'TZ'} = 'UTC';	# timestamps are parsed as UTC
# Ask in batches, to keep command lines short
while(my @batch = splice(@units, 0, 100)) {
	my ($ok, $out, $err) = &run_systemctl($s,
		"show -p ".join(',', @$props)." ".&unit_args(@batch));
	foreach my $u (&parse_systemctl_show($out)) {
		$rv{$u->{'Id'}} = $u if ($u->{'Id'});
		}
	}
return \%rv;
}

# list_timer_names(&scope) -> list of timer unit names (without templates)
sub list_timer_names
{
my ($s) = @_;
my %names;
if (&user_manager_running($s)) {
	my ($rv, $out) = &run_systemctl($s,
		"list-unit-files --type=timer --no-legend");
	foreach my $l (split(/\n/, $out)) {
		$names{$1} = 1 if ($l =~ /^\s*(\S+\.timer)\s/);
		}
	($rv, $out) = &run_systemctl($s,
		"list-units --type=timer --all --no-legend --plain");
	foreach my $l (split(/\n/, $out)) {
		$names{$1} = 1 if ($l =~ /^\s*(\S+\.timer)\s/);
		}
	}
else {
	# Manager not running: look at the unit files directly
	foreach my $d (&local_unit_dir($s), @VENDOR_USER_DIRS) {
		foreach my $f (glob(quotemeta($d)."/*.timer")) {
			$f =~ s/^.*\///;
			$names{$f} = 1;
			}
		}
	}
return sort { lc($a) cmp lc($b) } grep { !/@\.timer$/ } keys %names;
}

# list_timers(&scope) -> list of timer hashrefs (see timer_from_props)
sub list_timers
{
my ($s) = @_;
my @names = &list_timer_names($s);
if (!&user_manager_running($s)) {
	return map { &timer_from_files($s, $_) } @names;
	}
local $ENV{'TZ'} = 'UTC';	# exact timestamps
my $tprops = &show_units($s, \@TIMER_PROPS, @names);
my %svcnames;
foreach my $t (values %$tprops) {
	$svcnames{$t->{'Triggers'}} = 1 if ($t->{'Triggers'});
	}
my $sprops = &show_units($s, \@SERVICE_PROPS, keys %svcnames);
my @rv;
foreach my $n (@names) {
	next if (!$tprops->{$n});
	push(@rv, &timer_from_props($s, $tprops->{$n},
		$sprops->{$tprops->{$n}->{'Triggers'} || ''}));
	}
return @rv;
}

# get_timer(&scope, name) -> timer hashref, or undef if it does not exist.
# Includes the parsed unit files.
sub get_timer
{
my ($s, $name) = @_;
$name .= '.timer' if ($name !~ /\.timer$/);
my $t;
if (&user_manager_running($s)) {
	local $ENV{'TZ'} = 'UTC';
	my $tp = &show_units($s, \@TIMER_PROPS, $name)->{$name};
	return undef if (!$tp || $tp->{'LoadState'} eq 'not-found');
	my $sp = $tp->{'Triggers'} ?
		&show_units($s, \@SERVICE_PROPS, $tp->{'Triggers'})
			->{$tp->{'Triggers'}} : undef;
	$t = &timer_from_props($s, $tp, $sp);
	}
else {
	$t = &timer_from_files($s, $name);
	return undef if (!$t->{'path'});
	}
&load_timer_files($s, $t);
return $t;
}

# timer_from_props(&scope, &timer-props, &service-props) -> timer hashref
sub timer_from_props
{
my ($s, $p, $sp) = @_;
my $t = { 'name' => $p->{'Id'},
	  'base' => &unit_base($p->{'Id'}),
	  'scope' => $s->{'id'},
	  'desc' => $p->{'Description'},
	  'load' => $p->{'LoadState'},
	  'active' => $p->{'ActiveState'},
	  'sub' => $p->{'SubState'},
	  'unitfile' => $p->{'UnitFileState'},
	  'path' => $p->{'LoadState'} eq 'masked' ? undef
						 : $p->{'FragmentPath'},
	  'dropins' => [ split(/\s+/, $p->{'DropInPaths'} || '') ],
	  'service' => $p->{'Triggers'},
	  'result' => $p->{'Result'},
	  'running' => 1,
	};
$t->{'desc'} = '' if ($t->{'desc'} eq $t->{'name'});
$t->{'origin'} = &unit_origin($s, $t->{'path'});
$t->{'origin'} = 'masked' if ($t->{'load'} eq 'masked');
$t->{'override'} = &override_path($s, $t->{'name'});
$t->{'overridden'} = grep { $_ eq $t->{'override'} } @{$t->{'dropins'}};

# Next run: the earliest of the realtime and monotonic elapse times
my @next;
my $rt = &parse_systemd_timestamp($p->{'NextElapseUSecRealtime'});
push(@next, $rt) if ($rt);
my $mono = $p->{'NextElapseUSecMonotonic'};
if (defined($mono) && $mono ne '' && $mono ne '0' && $mono ne 'infinity') {
	my $secs = $mono =~ /^\d+$/ ? $mono/1000000
				    : &timespan_to_seconds($mono);
	push(@next, time() - &monotonic_now() + $secs) if ($secs);
	}
@next = sort { $a <=> $b } @next;
$t->{'next'} = $next[0] if ($t->{'active'} eq 'active');
$t->{'last'} = &parse_systemd_timestamp($p->{'LastTriggerUSec'});

# Schedules as the service manager understands them
$t->{'calendar'} = [ ];
foreach my $c (split(/\n/, $p->{'TimersCalendar'} || '')) {
	push(@{$t->{'calendar'}}, $1)
		if ($c =~ /OnCalendar=(.*?)\s*;\s*next_elapse/);
	}
$t->{'monotonic'} = [ ];
foreach my $m (split(/\n/, $p->{'TimersMonotonic'} || '')) {
	if ($m =~ /\{\s*(On\w+)USec=(.*?)\s*;/) {
		push(@{$t->{'monotonic'}}, [ $1.'Sec', $2 ]);
		}
	}

# What happened the last time the service ran
if ($sp) {
	$t->{'service_desc'} = $sp->{'Description'};
	$t->{'service_path'} = $sp->{'FragmentPath'};
	$t->{'service_load'} = $sp->{'LoadState'};
	$t->{'service_origin'} = &unit_origin($s, $sp->{'FragmentPath'});
	$t->{'service_user'} = $sp->{'User'};
	my $start = &parse_systemd_timestamp($sp->{'ExecMainStartTimestamp'});
	my $end = &parse_systemd_timestamp($sp->{'ExecMainExitTimestamp'});
	$t->{'run_start'} = $start;
	$t->{'run_end'} = $end;
	if ($sp->{'ActiveState'} eq 'activating' ||
	    $sp->{'ActiveState'} eq 'active' &&
	    $sp->{'SubState'} eq 'running' ||
	    $sp->{'ActiveState'} eq 'deactivating') {
		$t->{'status'} = 'running';
		}
	elsif ($sp->{'ActiveState'} eq 'failed' ||
	       $sp->{'Result'} && $sp->{'Result'} ne 'success') {
		$t->{'status'} = 'failed';
		$t->{'status_detail'} = $sp->{'Result'};
		$t->{'exit_status'} = $sp->{'ExecMainStatus'};
		}
	elsif ($start) {
		$t->{'status'} = 'success';
		}
	else {
		$t->{'status'} = 'never';
		}
	}
return $t;
}

# timer_from_files(&scope, name) -> timer hashref built from unit files only,
# for user managers that are not running
sub timer_from_files
{
my ($s, $name) = @_;
my $path;
foreach my $d (&local_unit_dir($s), @VENDOR_USER_DIRS) {
	if (-r "$d/$name") {
		$path = "$d/$name";
		last;
		}
	}
my $t = { 'name' => $name, 'base' => &unit_base($name),
	  'scope' => $s->{'id'}, 'path' => $path,
	  'origin' => &unit_origin($s, $path), 'running' => 0,
	  'dropins' => [ ], 'calendar' => [ ], 'monotonic' => [ ] };
$t->{'override'} = &override_path($s, $name);
if (-r $t->{'override'}) {
	push(@{$t->{'dropins'}}, $t->{'override'});
	$t->{'overridden'} = 1;
	}
if ($path) {
	my @docs = (&read_unit($path),
		    map { &read_unit($_) } @{$t->{'dropins'}});
	my $eff = &unit_effective(@docs);
	$t->{'desc'} = ($eff->{'Unit/Description'} || [])->[-1] || '';
	$t->{'calendar'} = $eff->{'Timer/OnCalendar'} || [];
	foreach my $k (@MONOTONIC_KEYS) {
		push(@{$t->{'monotonic'}}, map { [ $k, $_ ] }
			@{$eff->{"Timer/$k"} || []});
		}
	my $u = ($eff->{'Timer/Unit'} || [])->[-1];
	$t->{'service'} = $u || $t->{'base'}.'.service';
	$t->{'unitfile'} = -e &local_unit_dir($s).
			   "/timers.target.wants/$name" ? 'enabled' : '';
	}
return $t;
}

# monotonic_now() -> seconds on the monotonic clock, which systemd uses for
# timers relative to boot. Unlike /proc/uptime, it stops while the system
# is suspended.
sub monotonic_now
{
my $t = eval { require Time::HiRes;
	       Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) };
return $t if ($t);
my $u = &read_file_contents('/proc/uptime');
return $u =~ /^([\d.]+)/ ? $1 : 0;
}

# override_path(&scope, unit) -> path of this module's drop-in override
sub override_path
{
my ($s, $unit) = @_;
return &local_unit_dir($s)."/$unit.d/$OVERRIDE_NAME";
}

# read_unit(path) -> parsed unit (empty if missing)
sub read_unit
{
my ($path) = @_;
return &unit_parse(-r $path ? &read_file_contents($path) : '');
}

# load_timer_files(&scope, &timer)
# Reads the unit files of a timer and its service, and works out what the
# form should show.
sub load_timer_files
{
my ($s, $t) = @_;
$t->{'doc'} = $t->{'path'} ? &read_unit($t->{'path'}) : &unit_parse('');
$t->{'dropin_docs'} = [ map { &read_unit($_) } @{$t->{'dropins'}} ];
$t->{'effective'} = &unit_effective($t->{'doc'}, @{$t->{'dropin_docs'}});
# Base for overrides: everything except our own override file
$t->{'base_effective'} = &unit_effective($t->{'doc'},
	map { &read_unit($_) }
	grep { $_ ne $t->{'override'} } @{$t->{'dropins'}});
$t->{'created_by_module'} = $t->{'doc'}->{'lines'}->[0] &&
	$t->{'doc'}->{'lines'}->[0]->{'raw'} eq $MODULE_MARKER;

# The service it triggers
my $svc = $t->{'service'} || $t->{'base'}.'.service';
$t->{'service'} = $svc;
my $spath = $t->{'service_path'};
if (!$spath) {
	foreach my $d (&local_unit_dir($s),
		       $s->{'type'} eq 'system' ?
			('/usr/local/lib/systemd/system',
			 '/usr/lib/systemd/system', '/lib/systemd/system')
			: @VENDOR_USER_DIRS) {
		if (-r "$d/$svc") { $spath = "$d/$svc"; last; }
		}
	$t->{'service_path'} = $spath;
	$t->{'service_origin'} = &unit_origin($s, $spath);
	}
if ($spath && -r $spath) {
	$t->{'service_doc'} = &read_unit($spath);
	my @dropins = glob(quotemeta(&local_unit_dir($s)."/$svc.d")."/*.conf");
	$t->{'service_effective'} = &unit_effective($t->{'service_doc'},
		map { &read_unit($_) } @dropins);
	$t->{'service_created_by_module'} =
		$t->{'service_doc'}->{'lines'}->[0] &&
		$t->{'service_doc'}->{'lines'}->[0]->{'raw'} eq $MODULE_MARKER;
	my @exec = @{$t->{'service_effective'}->{'Service/ExecStart'} || []};
	$t->{'exec'} = \@exec;
	if (@exec == 1) {
		$t->{'command'} = &decode_shell_command($exec[0],
							$config{'shell'});
		}
	}
}

# timer_editable(&timer) -> 'edit' (file can be changed in place),
# 'override' (changes go into a drop-in) or '' (read-only)
sub timer_editable
{
my ($t) = @_;
return 'edit' if ($t->{'origin'} eq 'local');
return 'override' if ($t->{'origin'} eq 'vendor');
return '';
}

# service_editable(&timer) -> true if the form may change the service
sub service_editable
{
my ($t) = @_;
return $t->{'service_origin'} eq 'local' &&
       ($t->{'service_created_by_module'} || defined($t->{'command'}));
}

# list_services(&scope) -> list of service names a timer can trigger
sub list_services
{
my ($s) = @_;
return ( ) if (!&user_manager_running($s));
my %names;
my ($rv, $out) = &run_systemctl($s,
	"list-unit-files --type=service --no-legend");
foreach my $l (split(/\n/, $out)) {
	next if ($l !~ /^\s*(\S+\.service)\s+(\S+)/);
	next if ($1 =~ /@\.service$/ || $2 eq 'masked' || $2 eq 'alias');
	$names{$1} = 1;
	}
return sort { lc($a) cmp lc($b) } keys %names;
}

# unit_exists(&scope, unit) -> true if a unit file with this name exists
sub unit_exists
{
my ($s, $unit) = @_;
if (&user_manager_running($s)) {
	my ($rv, $out) = &run_systemctl($s,
		"show -p LoadState,FragmentPath ".&unit_args($unit));
	my ($p) = &parse_systemctl_show($out);
	return $p && $p->{'LoadState'} ne 'not-found' &&
	       ($p->{'FragmentPath'} || $p->{'LoadState'} eq 'masked');
	}
return -e &local_unit_dir($s)."/$unit";
}

############################################################################
# Schedules
############################################################################

# analyze_calendar(expression, [iterations]) -> hashref with
# { normalized, next => [ epochs ], error, description }
sub analyze_calendar
{
my ($expr, $iter) = @_;
$iter ||= 5;
my $cmd = "LC_ALL=C systemd-analyze calendar";
$cmd .= " --iterations=$iter" if (&systemd_version() >= 242);
my ($out, $err) = ('', '');
&execute_command("$cmd ".quotemeta($expr), undef, \$out, \$err, 0, 1);
my ($r) = &parse_analyze_calendar($out."\n".$err);
$r ||= { error => $err || $text{'cal_einvalid'}, next => [ ] };
if (!$r->{'error'} && $r->{'normalized'}) {
	$r->{'description'} = &describe_calendar($r->{'normalized'});
	}
return $r;
}

# describe_schedule(&timer) -> list of plain-language schedule lines
sub describe_schedule
{
my ($t) = @_;
my @rv;
foreach my $c (@{$t->{'calendar'}}) {
	push(@rv, &describe_calendar($c) || $c);
	}
foreach my $m (@{$t->{'monotonic'}}) {
	push(@rv, &describe_monotonic($m->[0], $m->[1]));
	}
return @rv;
}

# describe_monotonic(key, span) -> eg. "15 minutes after boot"
sub describe_monotonic
{
my ($k, $v) = @_;
my $secs = &timespan_to_seconds($v);
my $d = defined($secs) && $secs >= 0 ? &describe_duration($secs) : $v;
return &text('mono_'.$k, $d);
}

############################################################################
# Writing files
############################################################################

# run_as_user(&scope, &code) -> undef on success, or an error message.
# Runs code in a child process with the user's identity, so files in their
# home directory are never written with root privileges.
sub run_as_user
{
my ($s, $code) = @_;
my ($r, $w);
pipe($r, $w) || return "pipe failed : $!";
STDOUT->flush();
my $pid = fork();
return "fork failed : $!" if (!defined($pid));
if (!$pid) {
	close($r);
	my $ok = eval {
		my @groups = ($s->{'gid'});
		setgrent();
		while(my @g = getgrent()) {
			push(@groups, $g[2])
				if (grep { $_ eq $s->{'user'} }
					 split(/\s+/, $g[3]));
			}
		endgrent();
		if ($< != $s->{'uid'}) {
			POSIX::setgid($s->{'gid'});
			$) = join(' ', $s->{'gid'}, @groups);
			POSIX::setuid($s->{'uid'});
			}
		die "Failed to switch to user $s->{'user'}\n"
			if ($< != $s->{'uid'} || $> != $s->{'uid'});
		umask(022);
		$code->();
		1;
		};
	print $w ($@ || 'Unknown error') if (!$ok);
	close($w);
	POSIX::_exit($ok ? 0 : 1);
	}
close($w);
my $msg = join('', <$r>);
close($r);
waitpid($pid, 0);
return $? ? ($msg || 'Unknown error') : undef;
}

# write_unit_file(&scope, path, content)
sub write_unit_file
{
my ($s, $path, $content) = @_;
my $dir = $path;
$dir =~ s/\/[^\/]+$//;
if ($s->{'type'} eq 'system') {
	&make_dir($dir, 0755, 1) if (!-d $dir);
	&lock_file($path);
	&open_lock_tempfile(my $fh, ">$path");
	&print_tempfile($fh, $content);
	&close_tempfile($fh);
	&unlock_file($path);
	}
else {
	my $err = &run_as_user($s, sub {
		require File::Path;
		File::Path::make_path($dir) if (!-d $dir);
		my $tmp = "$path.webmin-tmp.$$";
		open(my $fh, '>', $tmp) || die "Failed to write $tmp : $!\n";
		print $fh $content;
		close($fh) || die "Failed to write $tmp : $!\n";
		rename($tmp, $path) || die "Failed to rename $tmp : $!\n";
		});
	&error(&text('err_write', &html_escape($path), &html_escape($err)))
		if ($err);
	}
}

# delete_unit_file(&scope, path) - also removes the directory if empty
sub delete_unit_file
{
my ($s, $path) = @_;
my $dir = $path;
$dir =~ s/\/[^\/]+$//;
if ($s->{'type'} eq 'system') {
	&unlink_logged($path) if (-e $path || -l $path);
	rmdir($dir) if ($dir =~ /\.d$/);
	}
else {
	my $err = &run_as_user($s, sub {
		unlink($path) if (-e $path || -l $path);
		rmdir($dir) if ($dir =~ /\.d$/);
		});
	&error(&text('err_delete', &html_escape($path), &html_escape($err)))
		if ($err);
	}
}

# editable_files(&timer) -> list of [ id, path, label ] of files that the
# raw editor may change
sub editable_files
{
my ($t) = @_;
my @rv;
if ($t->{'origin'} eq 'local') {
	push(@rv, [ 'timer', $t->{'path'}, $text{'file_timer'} ]);
	}
elsif ($t->{'origin'} eq 'vendor') {
	push(@rv, [ 'override', $t->{'override'}, $text{'file_override'} ]);
	}
if ($t->{'service_origin'} && $t->{'service_origin'} eq 'local' &&
    $t->{'service_path'}) {
	push(@rv, [ 'service', $t->{'service_path'}, $text{'file_service'} ]);
	}
return @rv;
}

# check_unit_syntax(text) -> error message or undef
sub check_unit_syntax
{
my ($data) = @_;
my $u = &unit_parse($data);
my $n = 0;
my $sect;
foreach my $e (@{$u->{'lines'}}) {
	$n++;
	if ($e->{'type'} eq 'section') {
		$sect = $e->{'name'};
		}
	elsif ($e->{'type'} eq 'key' && !$sect) {
		return &text('file_enosect', &html_escape($e->{'raw'}));
		}
	elsif ($e->{'type'} eq 'other' && $e->{'raw'} =~ /\S/ &&
	       $e->{'raw'} !~ /^\s*[#;]/) {
		return &text('file_eline', &html_escape($e->{'raw'}));
		}
	}
return undef;
}

# verify_units(&scope, &files) -> (ok, output)
# Checks unit files with systemd-analyze verify, using copies in a
# temporary directory. files maps a unit name to its new contents.
sub verify_units
{
my ($s, $files) = @_;
return (1, '') if ($s->{'type'} ne 'system' ||
		   !&has_command('systemd-analyze'));
my $dir = &transname();
&make_dir($dir, 0700);
my @paths;
foreach my $n (sort keys %$files) {
	&write_file_contents("$dir/$n", $files->{$n});
	push(@paths, "$dir/$n") if ($n !~ /\.service$/ || keys(%$files) == 1);
	}
my ($out, $err) = ('', '');
my $rv = &execute_command("LC_ALL=C systemd-analyze verify ".
			  join(' ', map { quotemeta($_) } @paths),
			  undef, \$out, \$err, 0, 1);
&unlink_file($dir);
my $msg = $out.$err;
$msg =~ s/\Q$dir\E\///g;
return (!$rv, $msg);
}

############################################################################
# Logs
############################################################################

# get_logs(&scope, service, lines) -> log text
sub get_logs
{
my ($s, $svc, $lines) = @_;
$lines ||= 100;
my $cmd = "LC_ALL=C journalctl --no-pager -o short-iso -n ".int($lines)." ";
if ($s->{'type'} eq 'system') {
	$cmd .= "-u ".quotemeta($svc);
	}
else {
	# Not --user-unit, which also matches on the caller's own UID
	my $uid = int($s->{'uid'});
	my $q = quotemeta($svc);
	$cmd .= "_UID=$uid _SYSTEMD_USER_UNIT=$q + _UID=$uid USER_UNIT=$q";
	}
my ($out, $err) = ('', '');
&execute_command($cmd, undef, \$out, \$err, 0, 1);
return $out.$err;
}

############################################################################
# UI helpers
############################################################################

# scope_url(cgi, &scope|scope-id, param => value, ...) -> URL
sub scope_url
{
my ($cgi, $s, %params) = @_;
$params{'scope'} = ref($s) ? $s->{'id'} : $s;
return $cgi.'?'.join('&', map { &urlize($_).'='.&urlize($params{$_}) }
			      sort keys %params);
}

# status_badge(&timer) -> HTML describing whether the timer is on or off
sub status_badge
{
my ($t) = @_;
my ($label, $color);
if (!$t->{'running'}) {
	($label, $color) = ($text{'state_unknown'}, '#777');
	}
elsif ($t->{'load'} eq 'masked') {
	($label, $color) = ($text{'state_masked'}, '#a33');
	}
elsif ($t->{'active'} eq 'active') {
	($label, $color) = ($text{'state_active'}, '#2a7d2a');
	}
elsif ($t->{'active'} eq 'failed') {
	($label, $color) = ($text{'state_failed'}, '#c00');
	}
else {
	($label, $color) = ($text{'state_inactive'}, '#777');
	}
return "<span style='color:$color;font-weight:bold'>".
       &html_escape($label)."</span>";
}

# boot_label(&timer) -> "Starts at boot" / "Not started at boot" / ...
sub boot_label
{
my ($t) = @_;
my $u = $t->{'unitfile'} || '';
return $text{'boot_enabled'} if ($u =~ /^enabled/);
return $text{'boot_static'} if ($u eq 'static' || $u eq 'indirect' ||
				 $u eq 'generated' || $u eq 'transient');
return $text{'boot_masked'} if ($u =~ /^masked/);
return $text{'boot_disabled'};
}

# result_html(&timer) -> HTML describing the result of the last run
sub result_html
{
my ($t) = @_;
my $st = $t->{'status'} || '';
my $when = $t->{'run_end'} || $t->{'run_start'} || $t->{'last'};
my $ago = $when ? &html_escape(&relative_time($when)) : '';
if ($st eq 'running') {
	return "<span style='color:#06c'>".$text{'result_running'}."</span>";
	}
elsif ($st eq 'failed') {
	my $d = $t->{'status_detail'} eq 'exit-code' ?
		&text('result_exit', &html_escape($t->{'exit_status'})) :
		&html_escape($t->{'status_detail'});
	return "<span style='color:#c00'>&#10007; ".$text{'result_failed'}.
	       " ($d)</span>".($ago ? "<br><small>$ago</small>" : "");
	}
elsif ($st eq 'success') {
	return "<span style='color:#2a7d2a'>&#10003; ".
	       $text{'result_success'}."</span>".
	       ($ago ? "<br><small>$ago</small>" : "");
	}
elsif ($t->{'last'}) {
	return $ago;
	}
return "<span style='color:#777'>".$text{'result_never'}."</span>";
}

# when_html(epoch) -> relative time with the exact date as a tooltip
sub when_html
{
my ($t) = @_;
return "<span style='color:#777'>-</span>" if (!$t);
return "<span title='".&html_escape(&date_plain($t))."'>".
       &html_escape(&relative_time($t))."</span>";
}

# origin_label(&timer) -> HTML describing where the timer comes from
sub origin_label
{
my ($t) = @_;
my $o = $t->{'origin'};
my $l = $text{'origin_'.$o} || $o;
$l = $text{'origin_vendor_override'} if ($o eq 'vendor' && $t->{'overridden'});
return $l;
}

# date_html(epoch) -> date for display. Some themes return HTML from
# make_date, so it is not escaped.
sub date_html
{
my ($t) = @_;
return &make_date($t);
}

# date_plain(epoch) -> date as plain text, eg. for tooltips
sub date_plain
{
my ($t) = @_;
my $d = &make_date($t);
$d =~ s/<[^>]*>//g;
return &html_unescape($d) if (defined(&html_unescape));
return $d;
}

# alert_box(message, class) -> HTML alert, on any Webmin version
sub alert_box
{
my ($msg, $class) = @_;
return &ui_alert_box($msg, $class) if (defined(&ui_alert_box));
my $c = $class eq 'danger' ? '#c00' : $class eq 'warn' ? '#a60' : '#06c';
return "<div style='border-left:4px solid $c;padding:6px 10px;".
       "margin:8px 0'>$msg</div>\n";
}

# is_true(systemd-boolean) -> 1 or 0
sub is_true
{
my ($v) = @_;
return defined($v) && $v =~ /^(1|yes|y|true|t|on)$/i ? 1 : 0;
}

# timespan_input(name, value, placeholder) -> text box that is checked as
# the user types
sub timespan_input
{
my ($name, $value, $ph) = @_;
return &ui_textbox($name, $value, 15, 0, undef,
		   "placeholder='".&quote_escape($ph)."' ".
		   "oninput='stCheckSpan(this)'").
       " <span class='st-span' id='span_$name'>".
       &html_escape(&timespan_hint($value))."</span>";
}

# timespan_hint(value) -> text shown beside a time span box
sub timespan_hint
{
my ($v) = @_;
return '' if (!defined($v) || $v !~ /\S/);
my @parts;
foreach my $p (split(/\s*,\s*/, $v)) {
	my $secs = &timespan_to_seconds($p);
	return $text{'span_invalid'} if (!defined($secs));
	push(@parts, $secs < 0 ? $text{'span_infinity'}
			       : &describe_duration($secs));
	}
return '= '.join(', ', @parts);
}

# calendar_row_html(index, expression, [template]) -> HTML for one row of
# the schedule builder
sub calendar_row_html
{
my ($i, $expr, $tmpl) = @_;
my $f = defined($expr) ? &calendar_to_builder($expr)
		       : { 'preset' => 'daily', 'time' => '03:00' };
my $p = $f->{'preset'};
my $show = sub {
	my @for = @_;
	return " data-for='".join(' ', @for)."'".
	       ((grep { $_ eq $p } @for) ? "" : " style='display:none'");
	};
my $ch = "onchange='stCalendarChanged(this)'";
my $in = "oninput='stCalendarChanged(this)'";

my $rv = "<div class='st-calrow' data-idx='$i' style='margin-bottom:10px;".
	 ($tmpl ? "display:none" : "")."'".($tmpl ? " id='caltemplate'" : "").
	 ">";
$rv .= &ui_select("cal_preset_$i", $p,
	[ map { [ $_, $text{'preset_'.$_} ] }
	  qw(minutes hourly daily weekly monthly yearly cron custom) ],
	1, 0, 0, 0, $ch);

# Every N minutes
$rv .= "<span".$show->('minutes')."> ".
       &ui_select("cal_every_$i", $f->{'every'} || 15,
		  [ map { [ $_, &text_n('dur_minutes', $_) ] }
		    (1, 2, 3, 5, 10, 15, 20, 30) ], 1, 0, 1, 0, $ch).
       "</span>";

# Hourly at minute M
$rv .= "<span".$show->('hourly')."> ".$text{'builder_atminute'}." ".
       &ui_select("cal_minute_$i", $f->{'minute'} || 0,
		  [ map { [ $_, sprintf(':%02d', $_) ] } (0 .. 59) ],
		  1, 0, 1, 0, $ch).
       "</span>";

# Weekdays
$rv .= "<span".$show->('weekly')."> ".$text{'builder_on'}." ";
my %days = map { $_, 1 } @{$f->{'days'} || [ 'Mon' ]};
for (my $d = 0; $d < 7; $d++) {
	my $dn = $WEEKDAYS[$d];
	$rv .= &ui_checkbox("cal_days_$i", $dn, $text{'dayshort_'.$d},
			    $days{$dn}, $ch);
	}
$rv .= "</span>";

# Day of month (and month, for yearly)
$rv .= "<span".$show->('yearly')."> ".$text{'builder_on'}." ".
       &ui_select("cal_month_$i", $f->{'month'} || 1,
		  [ map { [ $_, $text{'month_'.$_} ] } (1 .. 12) ],
		  1, 0, 1, 0, $ch)."</span>";
$rv .= "<span".$show->('monthly', 'yearly')."> ".$text{'builder_day'}." ".
       &ui_select("cal_mday_$i", $f->{'mday'} || 1,
		  [ (map { [ $_, &ordinal($_) ] } (1 .. 31)),
		    [ 'last', $text{'builder_last'} ] ], 1, 0, 1, 0, $ch).
       "</span>";

# Time of day
$rv .= "<span".$show->('daily', 'weekly', 'monthly', 'yearly')."> ".
       $text{'builder_at'}." ".
       &ui_textbox("cal_time_$i", $f->{'time'} || '03:00', 6, 0, 5,
		   "placeholder='HH:MM' $in").
       "</span>";

# Cron line, converted to calendar expressions when saved
$rv .= "<span".$show->('cron')."> ".
       &ui_textbox("cal_cron_$i", $f->{'cron'}, 30, 0, undef,
		   "placeholder='".$text{'builder_cron_ph'}."' ".
		   "style='font-family:monospace' $in").
       "</span>";

# Raw expression
$rv .= "<span".$show->('custom')."> ".
       &ui_textbox("cal_expr_$i", $p eq 'custom' ? $f->{'expr'} : '', 40, 0,
		   undef, "placeholder='".$text{'builder_expr_ph'}."' $in").
       "</span>";

$rv .= " ".&ui_button($text{'builder_remove'}, undef, 0,
		      "onClick='stRemoveCalendar(this); return false;' ".
		      "title='".&quote_escape($text{'builder_remove'})."'");

# Preview of when it will run
my $preview = '';
if (!$tmpl) {
	$preview = &calendar_preview_for($f);
	}
$rv .= "<div class='st-preview' style='margin:4px 0 0 4px'>".
       $preview."</div>";
$rv .= "</div>\n";
return $rv;
}

# calendar_preview_for(&builder-fields) -> preview HTML for one schedule row
sub calendar_preview_for
{
my ($f) = @_;
my @exprs = &builder_to_calendars($f);
if (!@exprs) {
	return &calendar_preview_html(undef,
		$f->{'preset'} eq 'cron' ? &cron_error() : undef);
	}
my @r = map { &analyze_calendar($_) } @exprs;
my ($bad) = grep { $_->{'error'} } @r;
return &calendar_preview_html($bad) if ($bad);
return &calendar_preview_html($r[0], undef, $f->{'preset'} eq 'cron')
	if (@r == 1);

# Two expressions from one cron line: merge them
my %next = map { $_ => 1 } map { @{$_->{'next'}} } @r;
my @n = sort { $a <=> $b } keys %next;
@n = @n[0..4] if (@n > 5);
my $desc = join(' '.$text{'cal_or'}.' ',
		map { lcfirst($_->{'description'} || $_->{'normalized'}) } @r);
return &calendar_preview_html({ 'description' => ucfirst($desc),
				'normalized' => join(', ', map {
					$_->{'normalized'} } @r),
				'next' => \@n }, undef, 1);
}

# calendar_preview_html(&analyze-result, [error], [converted])
# -> HTML describing a schedule
sub calendar_preview_html
{
my ($r, $err, $converted) = @_;
return "<small style='color:#c00'>&#10007; ".
       &html_escape($err || $text{'cal_eincomplete'})."</small>"
	if (!$r);
if ($r->{'error'}) {
	return "<small style='color:#c00'>&#10007; ".
	       &text('cal_einvalid2', &html_escape($r->{'error'}))."</small>";
	}
my $rv = "<small>&#10003; <b>".
	 &html_escape($r->{'description'} || $r->{'normalized'})."</b>";
if ($converted) {
	$rv .= " <span style='color:#777'>".$text{'cal_converted'}." <tt>".
	       &html_escape($r->{'normalized'})."</tt></span>";
	}
elsif ($r->{'description'}) {
	$rv .= " <tt style='color:#777'>".&html_escape($r->{'normalized'}).
	       "</tt>";
	}
my @n = @{$r->{'next'}};
if (@n) {
	$rv .= "<br>".$text{'cal_nextruns'}." ".
	       join(", ", map { &date_html(($_)) } @n);
	}
else {
	$rv .= "<br>".$text{'cal_nonext'};
	}
return $rv."</small>";
}

# schedule_javascript() -> <script> block for the edit form
sub schedule_javascript
{
my $js = &read_file_contents("$module_root_directory/schedule.js");
my $base = ($gconfig{'webprefix'} || '')."/$module_name/";
$base =~ s/[^A-Za-z0-9_\-\.\/]//g;
return "<script type='text/javascript'>\nvar stBase = '$base';\n".
       "$js\n</script>\n";
}

# log_action(action, &scope, name, [&details])
sub log_action
{
my ($action, $s, $name, $details) = @_;
my %p = %{$details || {}};
$p{'scope'} = $s->{'id'};
&webmin_log($action, 'timer', $name, \%p);
}

1;
