#!/usr/local/bin/perl
# Show all timers for the system, or for one user

require './systemd-timers-lib.pl';
our (%in, %text, %config, %module_info);
&ReadParse();

&ui_print_header(undef, $module_info{'desc'}, "", "intro", 1, 1);

if (!&has_command("systemctl") || !&systemd_version()) {
	&ui_print_endpage(&alert_box($text{'index_esystemd'}, 'danger'));
	}

my @users = &list_scope_users();
my $s = &parse_scope($in{'scope'});

# Choose whose timers to show
if (@users || $s->{'type'} eq 'user') {
	my @scopes = ( 'system', map { "user:$_" } @users );
	push(@scopes, $s->{'id'}) if (!grep { $_ eq $s->{'id'} } @scopes);
	my @links;
	foreach my $sc (@scopes) {
		my $l = $sc eq 'system' ? $text{'scope_system'}
					: &text('scope_user', substr($sc, 5));
		push(@links, $sc eq $s->{'id'} ? "<b>".&html_escape($l)."</b>" :
			&ui_link(&scope_url("index.cgi", $sc),
				 &html_escape($l)));
		}
	print "<p><b>".$text{'index_scope'}."</b> ".
	      join(" | ", @links)." &nbsp; ".
	      &hlink($text{'index_scopehelp'}, "scopes")."</p>\n";
	}

# Warnings about user service managers
if ($s->{'type'} eq 'user') {
	if (!&user_manager_running($s)) {
		print &alert_box(&text('index_notrunning',
			&html_escape($s->{'user'})), 'warn');
		}
	if (!&user_lingering($s->{'user'})) {
		print &alert_box(&text('index_nolinger',
			&html_escape($s->{'user'})).
			"<p>".&ui_form_start("action.cgi", "post").
			&ui_hidden("scope", $s->{'id'}).
			&ui_hidden("action", "linger").
			&ui_submit($text{'index_linger'}).
			&ui_form_end(), 'info');
		}
	}

my @timers = &list_timers($s);
my $show = $in{'show'} || 'all';
my %count = ( 'all' => scalar(@timers) );
foreach my $t (@timers) {
	$count{$t->{'origin'} eq 'local' ? 'local' : 'other'}++;
	}
@timers = grep { $_->{'origin'} eq 'local' } @timers if ($show eq 'local');
@timers = grep { $_->{'origin'} ne 'local' } @timers if ($show eq 'other');

# Filter links
my @filters;
foreach my $f ('all', 'local', 'other') {
	my $l = &text('index_show_'.$f, $count{$f} || 0);
	push(@filters, $f eq $show ? "<b>$l</b>" :
		&ui_link(&scope_url("index.cgi", $s, 'show' => $f), $l));
	}

my @links;
if (&user_manager_running($s)) {
	push(@links, [ &scope_url("edit.cgi", $s, 'new' => 1),
		       $text{'index_add'} ]);
	}

my @rows;
foreach my $t (@timers) {
	my $url = &scope_url("view.cgi", $s, 'name' => $t->{'name'});
	my $name = &ui_link($url, "<b>".&html_escape($t->{'base'})."</b>");
	$name .= "<br><small>".&html_escape($t->{'desc'})."</small>"
		if ($t->{'desc'});
	$name .= "<br><small style='color:#777'>".&origin_label($t).
		 "</small>" if ($t->{'origin'} ne 'local');
	my @sched = map { &html_escape($_) } &describe_schedule($t);
	my $status = &status_badge($t);
	$status .= "<br><small>".&boot_label($t)."</small>"
		if ($t->{'running'});
	my @acts;
	if ($t->{'running'} && $t->{'load'} ne 'masked') {
		push(@acts, &ui_link(&scope_url("logs.cgi", $s,
				'name' => $t->{'name'}), $text{'index_logs'}));
		}
	push(@rows, [
		{ 'type' => 'checkbox', 'name' => 'd',
		  'value' => $t->{'name'} },
		$name,
		join("<br>", @sched) || "<span style='color:#777'>".
					$text{'index_nosched'}."</span>",
		&when_html($t->{'next'}),
		&result_html($t),
		$status,
		join(" | ", @acts),
		]);
	}

print &ui_links_row(\@filters);
my @buttons;
if (&user_manager_running($s)) {
	@buttons = ( [ 'run', $text{'index_run'} ],
		     [ 'enable', $text{'index_enable'} ],
		     [ 'disable', $text{'index_disable'} ],
		     [ 'delete', $text{'index_delete'} ] );
	}
print &ui_form_columns_table(
	"mass.cgi",
	\@buttons,
	1,
	\@links,
	[ [ 'scope', $s->{'id'} ] ],
	[ '', $text{'index_name'}, $text{'index_sched'}, $text{'index_next'},
	  $text{'index_last'}, $text{'index_status'}, '' ],
	100,
	\@rows,
	undef,
	0,
	undef,
	$show eq 'all' ? $text{'index_none'} : $text{'index_nonefilter'},
	);

# The buttons act on the ticked timers, so they stay disabled until at
# least one is ticked
my $tip = $text{'index_tickfirst'};
$tip =~ s/[\\']/\\$&/g;
print <<EOF;
<script type='text/javascript'>
(function() {
function stUpdateMass()
{
var forms = document.querySelectorAll('form[action\$="mass.cgi"]');
for (var f = 0; f < forms.length; f++) {
	var any = forms[f].querySelector('input[name="d"]:checked');
	var btns = forms[f].querySelectorAll('[name="run"], [name="enable"], ' +
					     '[name="disable"], [name="delete"]');
	for (var i = 0; i < btns.length; i++) {
		btns[i].disabled = !any;
		btns[i].title = any ? '' : '$tip';
		}
	}
}
document.addEventListener('change', stUpdateMass, true);
// "Select all" and "Invert selection" change boxes without a change event
document.addEventListener('click', function() {
	setTimeout(stUpdateMass, 0);
	}, true);
stUpdateMass();
})();
</script>
EOF

&ui_print_footer("/", $text{'index'});
