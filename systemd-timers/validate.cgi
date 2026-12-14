#!/usr/local/bin/perl
# Checks a schedule or time span for the edit form, returning JSON

require './systemd-timers-lib.pl';
our (%in, %text);
&ReadParse();

if (defined($in{'span'})) {
	&print_json({ 'text' => &timespan_hint($in{'span'}) });
	exit;
	}

my %f = %in;
$f{'days'} = [ split(/\0/, $in{'days'} || '') ];
my $expr = &builder_to_calendar(\%f);
my $r = $expr ? &analyze_calendar($expr) : undef;
&print_json({ 'expr' => $expr,
	      'ok' => $r && !$r->{'error'} ? 1 : 0,
	      'html' => &calendar_preview_html($r) });
