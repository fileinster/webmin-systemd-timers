#!/usr/local/bin/perl
# Form for creating, editing or cloning a timer

require './systemd-timers-lib.pl';
our (%in, %text, %config);
&ReadParse();

my $s = &parse_scope($in{'scope'});
&user_manager_running($s) || &error($text{'action_enotrunning'});

my ($t, $src, $mode);
if ($in{'new'}) {
	$mode = 'new';
	if ($in{'clone'}) {
		$src = &get_timer($s, $in{'clone'});
		$src || &error($text{'view_egone'});
		}
	}
else {
	$t = $src = &get_timer($s, $in{'name'});
	$t || &error($text{'view_egone'});
	$mode = &timer_editable($t) || &error($text{'edit_ereadonly'});
	}

# Current values, from the timer being edited or cloned
my %v = &form_values_from_timer($s, $src, $mode);
if ($in{'clone'}) {
	$v{'name'} = $src->{'base'}.'-copy';
	$v{'desc'} = &text('edit_clonedesc', $v{'desc'} || $src->{'base'});
	}

my $title = $mode eq 'new' ? ($src ? $text{'edit_title_clone'}
				   : $text{'edit_title_new'})
			   : &text('edit_title_edit', &html_escape($t->{'base'}));
&ui_print_header(&scope_label($s), $title, "", "edit");

if ($mode eq 'override') {
	print &alert_box($text{'edit_overridenote'}, 'info');
	}

print &schedule_javascript();
print &ui_form_start("save.cgi", "post", undef, "id='timerform'");
print &ui_hidden("scope", $s->{'id'});
print &ui_hidden("mode", $mode);
print &ui_hidden("old", $t->{'name'}) if ($t);
print &ui_hidden("clone", $src->{'name'}) if ($in{'clone'});

############################################################################
# Basics
############################################################################
print &ui_table_start($text{'edit_basics'}, "width=100%", 2);
if ($mode eq 'new') {
	print &ui_table_row(&hlink($text{'edit_name'}, "name"),
		&ui_textbox("name", $v{'name'}, 40, 0, undef,
			    "placeholder='".$text{'edit_name_ph'}."' ".
			    "oninput='stNameChanged(this)'").
		"<br><small>".$text{'edit_name_hint'}."</small>");
	}
else {
	print &ui_table_row($text{'edit_name'},
		"<tt>".&html_escape($t->{'name'})."</tt>");
	}
print &ui_table_row($text{'edit_desc'},
	&ui_textbox("desc", $v{'desc'}, 60, 0, undef,
		    "placeholder='".$text{'edit_desc_ph'}."'"));
if ($mode eq 'new') {
	print &ui_table_row($text{'edit_enable'},
		&ui_yesno_radio("enable", 1));
	}
print &ui_table_end();

############################################################################
# What to run
############################################################################
print "<a name='service'></a>";
print &ui_table_start($text{'edit_what'}, "width=100%", 2);
if ($mode eq 'override') {
	print &ui_table_row($text{'view_runs'},
		"<tt>".&html_escape($t->{'service'})."</tt> ".
		"<small>(".$text{'edit_svcfixed'}.")</small>");
	}
else {
	my @svcs = &list_services($s);
	my $cmdfields = &ui_table_start(undef, "width=100%", 2);
	# Say which service holds the command
	my $svcnote;
	if ($t && &service_editable($t)) {
		$svcnote = &text('edit_svcnote_edit',
			"<tt>".&html_escape($t->{'service'})."</tt>");
		}
	else {
		my $n = $v{'name'} ne '' ? $v{'name'} : $text{'edit_name_ph2'};
		$n = $t->{'base'} if ($t);
		$svcnote = &text('edit_svcnote_new',
			"<tt><span id='st-svcname'>".&html_escape($n).
			"</span>.service</tt>");
		}
	$cmdfields .= &ui_table_row(undef, "<small>$svcnote</small>", 2);
	$cmdfields .= &ui_table_row($text{'edit_command'},
		&ui_textarea("command", $v{'command'}, 4, 70, undef, 0,
			     "style='font-family:monospace;width:100%' ".
			     "placeholder='".$text{'edit_command_ph'}."'").
		"<br><small>".&text('edit_command_hint',
			"<tt>".&html_escape($config{'shell'})."</tt>").
		"</small>");
	if ($s->{'type'} eq 'system') {
		$cmdfields .= &ui_table_row($text{'edit_user'},
			&ui_user_textbox("svc_user", $v{'svc_user'}).
			" <small>".$text{'edit_user_hint'}."</small>");
		$cmdfields .= &ui_table_row($text{'edit_group'},
			&ui_group_textbox("svc_group", $v{'svc_group'}).
			" <small>".$text{'edit_group_hint'}."</small>");
		}
	$cmdfields .= &ui_table_row($text{'edit_workdir'},
		&ui_filebox("workdir", $v{'workdir'}, 50, 0, undef, undef, 1).
		" <small>".$text{'edit_workdir_hint'}."</small>");
	$cmdfields .= &ui_table_row($text{'edit_env'},
		&ui_textarea("env", $v{'env'}, 3, 50, undef, 0,
			     "style='font-family:monospace' ".
			     "placeholder='NAME=value'").
		"<br><small>".$text{'edit_env_hint'}."</small>");
	$cmdfields .= &ui_table_row($text{'edit_timeout'},
		&timespan_input("timeout", $v{'timeout'},
				$text{'edit_timeout_ph'}).
		" <small>".$text{'edit_timeout_hint'}."</small>");
	$cmdfields .= &ui_table_row($text{'edit_nice'},
		&ui_select("nice", $v{'nice'},
			[ [ '', $text{'edit_nice_def'} ],
			  map { [ $_, $_ < 0 ? &text('edit_nice_high', $_) :
				      $_ > 0 ? &text('edit_nice_low', $_) :
					       $_ ] } (-20 .. 19) ]));
	$cmdfields .= &ui_table_end();

	my $svcsel = &ui_select("service", $v{'service'},
		[ [ '', $text{'edit_service_choose'} ], @svcs ], 1, 0, 1);

	print &ui_table_row(undef,
		&ui_radio_table("svcmode", $v{'svcmode'},
		  [ [ 'command', "<b>".$text{'edit_svcmode_command'}."</b>",
		      $cmdfields ],
		    [ 'existing', "<b>".$text{'edit_svcmode_existing'}."</b>",
		      $svcsel."<br><small>".$text{'edit_service_hint'}.
		      "</small>" ] ]), 2);
	}
print &ui_table_end();

############################################################################
# When to run
############################################################################
print &ui_table_start(&hlink($text{'edit_when'}, "schedule"),
		      "width=100%", 2);

# Calendar schedules: one builder row per OnCalendar value
my @cals = @{$v{'calendar'}};
my $rows = '';
for (my $i = 0; $i < @cals; $i++) {
	$rows .= &calendar_row_html($i, $cals[$i]);
	}
$rows .= &calendar_row_html('__IDX__', undef, 1);
print &ui_table_row($text{'edit_calendar'},
	"<div id='calrows' data-next='".scalar(@cals)."'>$rows</div>".
	&ui_button($text{'edit_addcal'}, undef, 0,
		   "onClick='stAddCalendar(); return false;'"));

# Relative schedules (the less common ones are under fine-tuning)
my $rel = &ui_table_start(undef, undef, 2);
foreach my $k ('OnBootSec', 'OnUnitActiveSec', 'OnUnitInactiveSec') {
	$rel .= &ui_table_row($text{'edit_'.$k},
		&timespan_input($k, $v{$k}, $text{'edit_span_ph'}).
		" <small>".$text{'edit_'.$k.'_hint'}."</small>");
	}
$rel .= &ui_table_end();
print &ui_table_row(&hlink($text{'edit_relative'}, "relative"), $rel);
print &ui_table_end();

############################################################################
# Fine-tuning
############################################################################
my $open = grep { defined($v{$_}) && $v{$_} ne '' }
		('OnActiveSec', 'OnStartupSec', 'AccuracySec', 'RandomizedDelaySec', 'RandomizedOffsetSec',
		 'WakeSystem', 'FixedRandomDelay', 'DeferReactivation',
		 'OnClockChange', 'OnTimezoneChange');
$open ||= defined($v{'RemainAfterElapse'}) && !&is_true($v{'RemainAfterElapse'});
print &ui_hidden_table_start($text{'edit_advanced'}, "width=100%", 2,
			     "advanced", $open);

foreach my $k ('OnActiveSec', 'OnStartupSec') {
	my $label = $text{'edit_'.$k};
	$label = $text{'edit_OnStartupSec_user'}
		if ($k eq 'OnStartupSec' && $s->{'type'} eq 'user');
	print &ui_table_row($label,
		&timespan_input($k, $v{$k}, $text{'edit_span_ph'}).
		" <small>".$text{'edit_'.$k.'_hint'}."</small>", 2);
	}
if (&timer_supported('OnClockChange')) {
	print &ui_table_row($text{'edit_events'},
		&ui_checkbox("OnClockChange", 1, $text{'edit_OnClockChange'},
			     &is_true($v{'OnClockChange'}))."<br>".
		&ui_checkbox("OnTimezoneChange", 1,
			     $text{'edit_OnTimezoneChange'},
			     &is_true($v{'OnTimezoneChange'})), 2);
	}
print &ui_table_row(&hlink($text{'edit_Persistent'}, "persistent"),
	&ui_yesno_radio("Persistent", &is_true($v{'Persistent'}) ? 1 : 0).
	"<br><small>".$text{'edit_Persistent_hint'}."</small>", 2);
print &ui_table_row($text{'edit_AccuracySec'},
	&timespan_input("AccuracySec", $v{'AccuracySec'}, "1min").
	" <small>".$text{'edit_AccuracySec_hint'}."</small>", 2);
print &ui_table_row($text{'edit_RandomizedDelaySec'},
	&timespan_input("RandomizedDelaySec", $v{'RandomizedDelaySec'}, "0").
	" <small>".$text{'edit_RandomizedDelaySec_hint'}."</small>", 2);
if (&timer_supported('FixedRandomDelay')) {
	print &ui_table_row($text{'edit_FixedRandomDelay'},
		&ui_yesno_radio("FixedRandomDelay",
				&is_true($v{'FixedRandomDelay'}) ? 1 : 0).
		"<br><small>".$text{'edit_FixedRandomDelay_hint'}."</small>",2);
	}
if (&timer_supported('RandomizedOffsetSec')) {
	print &ui_table_row($text{'edit_RandomizedOffsetSec'},
		&timespan_input("RandomizedOffsetSec",
				$v{'RandomizedOffsetSec'}, "0").
		" <small>".$text{'edit_RandomizedOffsetSec_hint'}."</small>", 2);
	}
print &ui_table_row($text{'edit_WakeSystem'},
	&ui_yesno_radio("WakeSystem", &is_true($v{'WakeSystem'}) ? 1 : 0).
	"<br><small>".$text{'edit_WakeSystem_hint'}."</small>", 2);
print &ui_table_row($text{'edit_RemainAfterElapse'},
	&ui_yesno_radio("RemainAfterElapse",
		!defined($v{'RemainAfterElapse'}) ||
		&is_true($v{'RemainAfterElapse'}) ? 1 : 0).
	"<br><small>".$text{'edit_RemainAfterElapse_hint'}."</small>", 2);
if (&timer_supported('DeferReactivation')) {
	print &ui_table_row($text{'edit_DeferReactivation'},
		&ui_yesno_radio("DeferReactivation",
				&is_true($v{'DeferReactivation'}) ? 1 : 0).
		"<br><small>".$text{'edit_DeferReactivation_hint'}.
		"</small>", 2);
	}
if ($mode eq 'edit') {
	print &ui_table_row(undef, "<small>".$text{'edit_rawnote'}."</small>",
			    2);
	}
print &ui_hidden_table_end("advanced");

if ($in{'focus'} eq 'service') {
	# Opened with "Edit service": go straight to that part of the form
	print "<script type='text/javascript'>",
	      "setTimeout(function() { var a = document.getElementsByName(",
	      "'service')[0]; if (a) { a.scrollIntoView(); } }, 200);",
	      "</script>\n";
	}
print &ui_form_end([ [ undef, $mode eq 'new' ? $text{'edit_create'}
					     : $text{'edit_save'} ] ]);

my $back = $t ? &scope_url("view.cgi", $s, 'name' => $t->{'name'})
	      : &scope_url("index.cgi", $s);
&ui_print_footer($back, $t ? $text{'view_return'} : $text{'index_return'});

# form_values_from_timer(&scope, &timer, mode) -> hash of form values
sub form_values_from_timer
{
my ($s, $t, $mode) = @_;
my %v = ( 'svcmode' => 'command', 'calendar' => [ ],
	  'Persistent' => $config{'default_persistent'} ? 'yes' : 'no' );
return (%v, 'calendar' => [ '*-*-* 03:00:00' ]) if (!$t);

my $eff = $t->{'effective'};
my $last = sub { my $l = $eff->{$_[0]} || []; return $l->[$#$l] };
$v{'desc'} = $last->('Unit/Description');
$v{'calendar'} = [ @{$eff->{'Timer/OnCalendar'} || []} ];
foreach my $k (@MONOTONIC_KEYS) {
	$v{$k} = join(', ', @{$eff->{"Timer/$k"} || []});
	}
foreach my $o (@TIMER_OPTIONS) {
	next if ($o->[2] eq 'list');
	$v{$o->[0]} = $last->('Timer/'.$o->[0]);
	}
$v{'Persistent'} ||= 'no';

# The service
$v{'service'} = $t->{'service'};
if (&service_editable($t)) {
	$v{'svcmode'} = 'command';
	$v{'command'} = $t->{'command'};
	my $se = $t->{'service_effective'};
	my $sl = sub { my $l = $se->{$_[0]} || []; return $l->[$#$l] };
	$v{'svc_user'} = $sl->('Service/User');
	$v{'svc_group'} = $sl->('Service/Group');
	$v{'workdir'} = $sl->('Service/WorkingDirectory');
	$v{'timeout'} = $sl->('Service/TimeoutStartSec');
	$v{'nice'} = $sl->('Service/Nice');
	$v{'env'} = join("\n", map { "$_->[0]=$_->[1]" }
			       map { &env_decode($_) }
			       @{$se->{'Service/Environment'} || []});
	}
else {
	$v{'svcmode'} = 'existing';
	}
return %v;
}
