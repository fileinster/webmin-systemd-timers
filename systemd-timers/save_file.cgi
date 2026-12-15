#!/usr/local/bin/perl
# Save a directly edited unit file

require './systemd-timers-lib.pl';
our (%in, %text);
&ReadParse();
&error_setup($text{'file_err'});

my $s = &parse_scope($in{'scope'});
my $t = &get_timer($s, $in{'name'});
$t || &error($text{'view_egone'});
my ($file) = grep { $_->[0] eq $in{'file'} } &editable_files($t);
$file || &error($text{'file_efile'});

my $data = $in{'data'};
$data =~ s/\r//g;
$data .= "\n" if ($data ne '' && $data !~ /\n$/);
my $err = &check_unit_syntax($data);
&error($err) if ($err);

# Let systemd check full unit files before they are used
if ($file->[0] ne 'override' && !$in{'force'}) {
	my %files = ( &unit_base($t->{'name'}).'.timer' =>
			$file->[0] eq 'timer' ? $data :
			&read_file_contents($t->{'path'}) );
	if ($t->{'service_path'} && -r $t->{'service_path'}) {
		$files{$t->{'service'}} = $file->[0] eq 'service' ? $data :
			&read_file_contents($t->{'service_path'});
		}
	my ($ok, $out) = &verify_units($s, \%files);
	if (!$ok) {
		# Show the editor again, with systemd's complaints
		$in{'verify'} = $out || $text{'file_verifyunknown'};
		$in{'data'} = $data;
		$main::st_reshow = 1;
		do './edit_file.cgi';
		exit;
		}
	}

if ($file->[0] eq 'override' && $data !~ /\S/) {
	&delete_unit_file($s, $file->[1]) if (-e $file->[1]);
	}
else {
	&write_unit_file($s, $file->[1], $data);
	}
if (&user_manager_running($s)) {
	&daemon_reload($s);
	&run_systemctl($s, "try-restart ".&unit_args($t->{'name'}))
		if ($file->[0] ne 'service');
	}
&log_action('rawsave', $s, $t->{'name'}, { 'file' => $file->[1] });
&redirect(&scope_url("view.cgi", $s, 'name' => $t->{'name'},
		     'msg' => 'saved'));
