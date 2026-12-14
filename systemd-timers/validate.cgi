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
&print_json({ 'exprs' => [ &builder_to_calendars(\%f) ],
	      'html' => &calendar_preview_for(\%f) });
