#!/usr/local/bin/perl
# Run, enable, disable or delete several timers at once

require './systemd-timers-lib.pl';
our (%in, %text);
&ReadParse();
&error_setup($text{'mass_err'});

my $s = &parse_scope($in{'scope'});
my @names = split(/\0/, $in{'d'});
@names || &error($text{'mass_enone'});

if ($in{'delete'}) {
	# Deletion asks for confirmation first
	&redirect(&scope_url("delete.cgi", $s).'&'.
		  join('&', map { 'd='.&urlize($_) } @names));
	exit;
	}

&user_manager_running($s) || &error($text{'action_enotrunning'});
my ($action, $args);
if ($in{'run'}) { $action = 'run'; }
elsif ($in{'enable'}) { $action = 'enable'; $args = 'enable --now'; }
elsif ($in{'disable'}) { $action = 'disable'; $args = 'disable --now'; }
else { &error($text{'action_eaction'}); }

my @errs;
foreach my $n (@names) {
	my $t = &get_timer($s, $n);
	if (!$t) {
		push(@errs, &text('mass_egone', &html_escape($n)));
		next;
		}
	my ($rv, $out, $err) = $action eq 'run' ?
		&run_systemctl($s, "start --no-block ".
				   &unit_args($t->{'service'})) :
		&run_systemctl($s, "$args ".&unit_args($t->{'name'}));
	push(@errs, &html_escape("$t->{'base'} : ".($err || $out))) if ($rv);
	}
&webmin_log($action, 'timers', scalar(@names),
	    { 'scope' => $s->{'id'}, 'names' => join(' ', @names) });
@errs && &error(join("<br>", @errs));
&redirect(&scope_url("index.cgi", $s));
