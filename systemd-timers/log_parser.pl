# log_parser.pl
# Functions for parsing this module's logs

do 'systemd-timers-lib.pl';

# parse_webmin_log(user, script, action, type, object, &params)
# Converts logged information from this module into human-readable form
sub parse_webmin_log
{
my ($user, $script, $action, $type, $object, $p) = @_;
my $who = !$p->{'scope'} || $p->{'scope'} eq 'system' ? '' :
	  ' '.&text('log_foruser', &html_escape(substr($p->{'scope'}, 5)));
if ($type eq 'timers') {
	return &text('log_mass_'.$action, $object).$who;
	}
if ($action eq 'linger') {
	return &text('log_linger', "<tt>".&html_escape($object)."</tt>");
	}
my $msg = $text{'log_'.$action} || return undef;
return &text('log_'.$action, "<tt>".&html_escape($object)."</tt>").$who;
}
