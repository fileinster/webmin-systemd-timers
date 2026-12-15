#!/usr/local/bin/perl
# Show the journal for a timer's service

require './systemd-timers-lib.pl';
our (%in, %text, %config);
&ReadParse();

my $s = &parse_scope($in{'scope'});
my $t = &get_timer($s, $in{'name'});
$t || &error($text{'view_egone'});
my $lines = $in{'lines'} =~ /^\d+$/ && $in{'lines'} > 0 ? $in{'lines'}
						     : $config{'log_lines'} || 200;

&ui_print_header(&scope_label($s), &text('logs_title',
		 &html_escape($t->{'service'})), "");

print &ui_form_start("logs.cgi");
print &ui_hidden("scope", $s->{'id'}), &ui_hidden("name", $t->{'name'});
print $text{'logs_lines'}," ",
      &ui_select("lines", $lines, [ 50, 100, 200, 500, 1000, 5000 ], 1, 0, 1),
      " ", &ui_submit($text{'logs_refresh'});
print &ui_form_end();

my $log = &get_logs($s, $t->{'service'}, $lines);
print "<pre style='white-space:pre-wrap'>",
      &html_escape($log || $text{'logs_none'}), "</pre>";

&ui_print_footer(&scope_url("view.cgi", $s, 'name' => $t->{'name'}),
		 $text{'view_return'},
		 &scope_url("index.cgi", $s), $text{'index_return'});
