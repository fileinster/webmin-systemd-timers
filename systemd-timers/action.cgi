#!/usr/local/bin/perl
# Run, enable, disable, start, stop, mask, unmask or revert one timer,
# or enable lingering for a user

require './systemd-timers-lib.pl';
our (%in, %text);
&ReadParse();
&error_setup($text{'action_err'});

my $s = &parse_scope($in{'scope'});
my $a = $in{'action'};

if ($a eq 'linger') {
	$s->{'type'} eq 'user' || &error($text{'action_elinger'});
	my ($out, $err) = ('', '');
	&execute_command("loginctl enable-linger ".quotemeta($s->{'user'}),
			 undef, \$out, \$err) &&
		&error("<pre>".&html_escape($err || $out)."</pre>");
	# Give the user's service manager a moment to start
	for (my $i = 0; $i < 10 && !&user_manager_running($s); $i++) {
		select(undef, undef, undef, 0.5);
		}
	&log_action('linger', $s, $s->{'user'});
	&redirect(&scope_url("index.cgi", $s));
	exit;
	}

my $t = &get_timer($s, $in{'name'});
$t || &error($text{'view_egone'});
&user_manager_running($s) || &error($text{'action_enotrunning'});
my $name = $t->{'name'};
my $msg = $a;

if ($a eq 'run') {
	&systemctl_or_error($s, "start --no-block ".&unit_args($t->{'service'}));
	}
elsif ($a eq 'enable') {
	&systemctl_or_error($s, "enable --now ".&unit_args($name));
	}
elsif ($a eq 'disable') {
	&systemctl_or_error($s, "disable --now ".&unit_args($name));
	}
elsif ($a eq 'start') {
	&systemctl_or_error($s, "start ".&unit_args($name));
	}
elsif ($a eq 'stop') {
	&systemctl_or_error($s, "stop ".&unit_args($name));
	}
elsif ($a eq 'mask') {
	$t->{'origin'} eq 'vendor' || &error($text{'action_emask'});
	&systemctl_or_error($s, "disable --now ".&unit_args($name));
	&systemctl_or_error($s, "mask ".&unit_args($name));
	}
elsif ($a eq 'unmask') {
	&systemctl_or_error($s, "unmask ".&unit_args($name));
	}
elsif ($a eq 'revert') {
	$t->{'overridden'} || &error($text{'action_erevert'});
	&delete_unit_file($s, $t->{'override'});
	&daemon_reload($s);
	&run_systemctl($s, "try-restart ".&unit_args($name));
	}
else {
	&error($text{'action_eaction'});
	}

&log_action($a, $s, $name);
&redirect(&scope_url("view.cgi", $s, 'name' => $name, 'msg' => $msg));
