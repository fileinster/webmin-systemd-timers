#!/usr/local/bin/perl
# Delete one or more timers created on this system, after confirmation

require './systemd-timers-lib.pl';
our (%in, %text);
&ReadParse();
&error_setup($text{'delete_err'});

my $s = &parse_scope($in{'scope'});
my @names = split(/\0/, $in{'d'});
@names || &error($text{'mass_enone'});

my @timers;
foreach my $n (@names) {
	my $t = &get_timer($s, $n);
	$t || &error(&text('mass_egone', &html_escape($n)));
	$t->{'origin'} eq 'local' ||
		&error(&text('delete_elocal', &html_escape($t->{'base'})));
	push(@timers, $t);
	}

# A service can be removed along with its timer if this module created it
# (or it is a local file) and no other timer uses it
my %used;
foreach my $o (&list_timers($s)) {
	$used{$o->{'service'}}++ if ($o->{'service'});
	}
my @svcs;
foreach my $t (@timers) {
	my $others = ($used{$t->{'service'}} || 0) -
		     scalar(grep { $_->{'service'} eq $t->{'service'} } @timers);
	$t->{'can_delete_service'} = $t->{'service_origin'} eq 'local' &&
				     $others <= 0;
	}

if (!$in{'confirm'}) {
	&ui_print_header(&scope_label($s), $text{'delete_title'}, "");
	my $list = join("<br>", map { "<tt>".&html_escape($_->{'name'}).
				      "</tt>" } @timers);
	my $opts = '';
	foreach my $t (grep { $_->{'can_delete_service'} } @timers) {
		$opts .= &ui_checkbox("svc", $t->{'service'},
			&text('delete_svc', "<tt>".
			      &html_escape($t->{'service'})."</tt>"),
			$t->{'service_created_by_module'})."<br>";
		}
	print &ui_confirmation_form("delete.cgi",
		&text('delete_rusure', scalar(@timers))."<p>$list</p>",
		[ [ 'scope', $s->{'id'} ], map { [ 'd', $_->{'name'} ] } @timers ],
		[ [ 'confirm', $text{'delete_ok'} ] ],
		$opts,
		$text{'delete_warn'});
	&ui_print_footer(&scope_url("index.cgi", $s), $text{'index_return'});
	exit;
	}

my %delsvc = map { $_, 1 } split(/\0/, $in{'svc'});
foreach my $t (@timers) {
	&run_systemctl($s, "disable --now ".&unit_args($t->{'name'}))
		if ($t->{'running'});
	&delete_unit_file($s, $t->{'path'});
	&delete_unit_file($s, $t->{'override'}) if ($t->{'overridden'});
	if ($delsvc{$t->{'service'}} && $t->{'can_delete_service'}) {
		&delete_unit_file($s, $t->{'service_path'});
		}
	&log_action('delete', $s, $t->{'name'},
		    { 'service' => $delsvc{$t->{'service'}} ? 1 : 0 });
	}
if (&user_manager_running($s)) {
	&daemon_reload($s);
	&run_systemctl($s, "reset-failed ".&unit_args(map { $_->{'name'} }
							 @timers));
	}
&redirect(&scope_url("index.cgi", $s));
