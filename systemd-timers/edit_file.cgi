#!/usr/local/bin/perl
# Edit a timer's unit file (or its override, or its service) directly

require './systemd-timers-lib.pl';
our (%in, %text);
# save_file.cgi includes this page to show verification problems
&ReadParse() if (!$main::st_reshow);

my $s = &parse_scope($in{'scope'});
my $t = &get_timer($s, $in{'name'});
$t || &error($text{'view_egone'});
my @files = &editable_files($t);
@files || &error($text{'edit_ereadonly'});
my ($file) = grep { $_->[0] eq ($in{'file'} || $files[0]->[0]) } @files;
$file || &error($text{'file_efile'});

&ui_print_header(&scope_label($s), &text('file_title',
		 &html_escape($t->{'base'})), "", "rawedit");

# Switch between the files of this timer
if (@files > 1) {
	print &ui_links_row([ map {
		$_->[0] eq $file->[0] ? "<b>$_->[2]</b>" :
		&ui_link(&scope_url("edit_file.cgi", $s,
			 'name' => $t->{'name'}, 'file' => $_->[0]), $_->[2])
		} @files ]);
	}
if ($file->[0] eq 'override') {
	print &alert_box($text{'file_overridenote'}, 'info');
	}

my $data = defined($in{'data'}) ? $in{'data'} :
	   -r $file->[1] ? &read_file_contents($file->[1]) : '';
if ($in{'verify'}) {
	print &alert_box($text{'file_verifyfailed'}.
		"<pre style='white-space:pre-wrap'>".
		&html_escape($in{'verify'})."</pre>", 'warn');
	}

print &ui_form_start("save_file.cgi", "post");
print &ui_hidden("scope", $s->{'id'}), &ui_hidden("name", $t->{'name'}),
      &ui_hidden("file", $file->[0]);
print &ui_table_start("<tt>".&html_escape($file->[1])."</tt>",
		      "width=100%", 2);
print &ui_table_row(undef,
	&ui_textarea("data", $data, 25, 80, undef, 0,
		     "style='width:100%;font-family:monospace'"), 2);
if ($in{'verify'}) {
	print &ui_table_row(undef, &ui_checkbox("force", 1,
					$text{'file_force'}, 0), 2);
	}
print &ui_table_end();
print &ui_form_end([ [ undef, $text{'save'} ] ]);

print "<p><small>".&text('file_docs',
	"<tt>man systemd.timer</tt>", "<tt>man systemd.service</tt>",
	"<tt>man systemd.exec</tt>")."</small></p>";

&ui_print_footer(&scope_url("view.cgi", $s, 'name' => $t->{'name'}),
		 $text{'view_return'});
