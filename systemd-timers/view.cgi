#!/usr/local/bin/perl
# Show everything about one timer, with buttons for what can be done to it

require './systemd-timers-lib.pl';
our (%in, %text, %config);
&ReadParse();

my $s = &parse_scope($in{'scope'});
my $t = &get_timer($s, $in{'name'});
$t || &error($text{'view_egone'});

&ui_print_header(&scope_label($s), &text('view_title',
		 &html_escape($t->{'base'})), "", "view");

if ($in{'msg'} && $text{'msg_'.$in{'msg'}}) {
	print &alert_box($text{'msg_'.$in{'msg'}}, 'success');
	}
if ($t->{'status'} && $t->{'status'} eq 'failed') {
	print &alert_box($text{'view_lastfailed'}, 'warn');
	}
if (!$t->{'running'}) {
	print &alert_box(&text('index_notrunning',
		&html_escape($s->{'user'})), 'warn');
	}

print &ui_table_start($text{'view_header'}, "width=100%", 2);

print &ui_table_row($text{'view_name'},
	"<tt>".&html_escape($t->{'name'})."</tt>");
print &ui_table_row($text{'view_desc'},
	&html_escape($t->{'desc'}) || "<i>".$text{'view_nodesc'}."</i>");

if ($t->{'running'}) {
	print &ui_table_row($text{'view_status'},
		&status_badge($t)." &mdash; ".&boot_label($t));
	}

# Schedule, with the raw expressions for reference
my @sched;
foreach my $c (@{$t->{'calendar'}}) {
	my $d = &describe_calendar($c);
	push(@sched, ($d ? &html_escape($d)." " : "").
		     "<tt style='color:#777'>".&html_escape($c)."</tt>");
	}
foreach my $m (@{$t->{'monotonic'}}) {
	push(@sched, &html_escape(&describe_monotonic(@$m)).
		     " <tt style='color:#777'>".&html_escape("$m->[0]=$m->[1]").
		     "</tt>");
	}
print &ui_table_row($text{'view_sched'},
	join("<br>", @sched) || "<i>".$text{'index_nosched'}."</i>");

if ($t->{'running'}) {
	print &ui_table_row($text{'view_next'},
		$t->{'next'} ? &html_escape(&relative_time($t->{'next'}))." (".
			       &date_html(($t->{'next'})).")"
			     : "<i>".$text{'view_nonext'}."</i>");
	my $last = &result_html($t);
	my $when = $t->{'run_start'} || $t->{'last'};
	$last .= "<br><small>".&text('view_started',
		&date_html(($when)))."</small>" if ($when);
	if ($t->{'run_start'} && $t->{'run_end'} &&
	    $t->{'run_end'} >= $t->{'run_start'}) {
		$last .= "<small>, ".&text('view_took', &html_escape(
		   &describe_duration($t->{'run_end'} - $t->{'run_start'}))).
		   "</small>";
		}
	print &ui_table_row($text{'view_last'}, $last);
	}

print &ui_table_row($text{'view_runs'},
	"<a href='#service'><tt>".&html_escape($t->{'service'})."</tt></a>".
	(!$t->{'service_path'} ? " <span style='color:#c00'>".
				 $text{'view_nosvc'}."</span>" : ""));
print &ui_table_row($text{'view_origin'}, &origin_label($t));

# Files that define this timer
my @files;
foreach my $f ($t->{'path'}, @{$t->{'dropins'}}) {
	next if (!$f);
	push(@files, "<tt>".&html_escape($f)."</tt>");
	}
print &ui_table_row($text{'view_files'}, join("<br>", @files) || '-');

print &ui_table_end();

# The service that the timer starts
my $svc = $t->{'service'};
my $se = $t->{'service_effective'} || { };
my $sv = sub { my $l = $se->{'Service/'.$_[0]} || []; return $l->[$#$l] };
print "<a name='service'></a>";
print &ui_table_start(&text('view_svcheader', "<tt>".&html_escape($svc).
			    "</tt>"), "width=100%", 2);
print &ui_table_row(undef, "<small>".
	($t->{'service_created_by_module'} ? $text{'view_svcmodule'} :
	 $t->{'service_origin'} eq 'local' ? $text{'view_svclocal'} :
	 $t->{'service_path'} ? $text{'view_svcvendor'} : $text{'view_nosvc'}).
	"</small>", 2);
if (defined($t->{'command'})) {
	print &ui_table_row($text{'view_command'},
		"<pre style='margin:0;white-space:pre-wrap'>".
		&html_escape($t->{'command'})."</pre>", 2);
	}
elsif ($t->{'exec'} && @{$t->{'exec'}}) {
	print &ui_table_row($text{'view_execstart'},
		"<pre style='margin:0;white-space:pre-wrap'>".
		join("\n", map { &html_escape($_) } @{$t->{'exec'}}).
		"</pre>", 2);
	}
if ($t->{'service_path'}) {
	my $user = $sv->('User');
	print &ui_table_row($text{'view_user'},
		&html_escape($user || ($s->{'type'} eq 'user' ?
			$s->{'user'} : 'root')).
		($sv->('Group') ? " (".$text{'view_group'}." ".
				  &html_escape($sv->('Group')).")" : ""));
	print &ui_table_row($text{'edit_workdir'},
		$sv->('WorkingDirectory') ?
		"<tt>".&html_escape($sv->('WorkingDirectory'))."</tt>" : "/");
	my @env = map { &env_decode($_) } @{$se->{'Service/Environment'}||[]};
	if (@env) {
		print &ui_table_row($text{'edit_env'},
			join("<br>", map { "<tt>".&html_escape(
				"$_->[0]=$_->[1]")."</tt>" } @env));
		}
	if ($sv->('TimeoutStartSec')) {
		print &ui_table_row($text{'edit_timeout'},
			&html_escape($sv->('TimeoutStartSec')));
		}
	if (defined($sv->('Nice')) && $sv->('Nice') ne '') {
		print &ui_table_row($text{'edit_nice'},
			&html_escape($sv->('Nice')));
		}
	print &ui_table_row($text{'view_svcfile'},
		"<tt>".&html_escape($t->{'service_path'})."</tt>");
	}
print &ui_table_end();

# Actions
my $hid = &ui_hidden("scope", $s->{'id'}).&ui_hidden("name", $t->{'name'});
my $ed = &timer_editable($t);
print &ui_buttons_start();
if ($t->{'running'} && $t->{'load'} ne 'masked') {
	print &ui_buttons_row("action.cgi", $text{'view_run'},
		&text('view_rundesc', "<tt>".&html_escape($svc)."</tt>"),
		$hid.&ui_hidden("action", "run"));
	}
if ($ed && $t->{'running'}) {
	print &ui_buttons_row("edit.cgi", $text{'view_edit'},
		$ed eq 'edit' ? $text{'view_editdesc'}
			      : $text{'view_editoverdesc'},
		$hid);
	}
if (&service_editable($t) && $ed eq 'edit' && $t->{'running'}) {
	print &ui_buttons_row("edit.cgi", $text{'view_editsvc'},
		$text{'view_editsvcdesc'}, $hid.&ui_hidden("focus", "service"));
	}
elsif ($t->{'service_origin'} eq 'local' && $t->{'service_path'}) {
	print &ui_buttons_row("edit_file.cgi", $text{'view_editsvc'},
		$text{'view_editsvcrawdesc'},
		$hid.&ui_hidden("file", "service"));
	}
if ($t->{'running'}) {
	my $uf = $t->{'unitfile'} || '';
	if ($uf =~ /^masked/) {
		print &ui_buttons_row("action.cgi", $text{'view_unmask'},
			$text{'view_unmaskdesc'},
			$hid.&ui_hidden("action", "unmask"));
		}
	elsif ($uf eq 'enabled' || $uf eq 'disabled') {
		if ($uf eq 'enabled' && $t->{'active'} eq 'active') {
			print &ui_buttons_row("action.cgi",
				$text{'view_disable'},
				$text{'view_disabledesc'},
				$hid.&ui_hidden("action", "disable"));
			}
		else {
			print &ui_buttons_row("action.cgi",
				$text{'view_enable'},
				$text{'view_enabledesc'},
				$hid.&ui_hidden("action", "enable"));
			}
		}
	if ($uf !~ /^masked/) {
		if ($t->{'active'} eq 'active') {
			print &ui_buttons_row("action.cgi", $text{'view_stop'},
				$text{'view_stopdesc'},
				$hid.&ui_hidden("action", "stop"));
			}
		elsif ($uf ne 'disabled') {
			print &ui_buttons_row("action.cgi", $text{'view_start'},
				$text{'view_startdesc'},
				$hid.&ui_hidden("action", "start"));
			}
		}
	}
if ($t->{'running'} && $t->{'path'}) {
	print &ui_buttons_row("edit.cgi", $text{'view_clone'},
		$text{'view_clonedesc'},
		&ui_hidden("scope", $s->{'id'}).
		&ui_hidden("clone", $t->{'name'}).
		&ui_hidden("new", 1));
	}
if ($ed) {
	print &ui_buttons_row("edit_file.cgi", $text{'view_raw'},
		$ed eq 'edit' ? $text{'view_rawdesc'} : $text{'view_rawoverdesc'},
		$hid);
	}
if ($t->{'overridden'}) {
	print &ui_buttons_row("action.cgi", $text{'view_revert'},
		$text{'view_revertdesc'},
		$hid.&ui_hidden("action", "revert"));
	}
if ($t->{'origin'} eq 'vendor' && $t->{'running'} &&
    ($t->{'unitfile'} || '') !~ /^masked/) {
	print &ui_buttons_row("action.cgi", $text{'view_mask'},
		$text{'view_maskdesc'}, $hid.&ui_hidden("action", "mask"));
	}
if ($t->{'origin'} eq 'local') {
	print &ui_buttons_row("delete.cgi", $text{'view_delete'},
		$text{'view_deletedesc'}, &ui_hidden("scope", $s->{'id'}).
		&ui_hidden("d", $t->{'name'}));
	}
print &ui_buttons_end();

# Recent log messages
if ($t->{'load'} ne 'masked') {
	my $lines = $config{'view_log_lines'} || 15;
	print "<a name='logs'></a>";
	print &ui_table_start($text{'view_logs'}, "width=100%", 2);
	my $log = &get_logs($s, $svc, $lines);
	print &ui_table_row(undef,
		"<pre style='white-space:pre-wrap;max-height:30em;".
		"overflow:auto;margin:0'>".&html_escape($log)."</pre>".
		&ui_link(&scope_url("logs.cgi", $s, 'name' => $t->{'name'}),
			 $text{'view_morelogs'}), 2);
	print &ui_table_end();
	}

&ui_print_footer(&scope_url("index.cgi", $s), $text{'index_return'});
