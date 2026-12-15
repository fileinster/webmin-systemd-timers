#!/usr/bin/perl
# Encoding commands and environment variables for unit files
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/lib.pl";

my @cmds = (
	'/usr/bin/backup --full',
	'echo "hello world" > /tmp/out.txt',
	"echo 'single' && date +%Y-%m-%d",
	'for f in /var/log/*.log; do gzip "$f"; done',
	"cd /srv\n./run.sh | tee -a log\\ file",
	'echo $HOME %n 100% \\$x',
	"printf 'a\\tb\\n'",
	);
foreach my $c (@cmds) {
	my $e = encode_shell_command($c, '/bin/sh');
	like($e, qr/^\/bin\/sh -c '.*'$/s, "encoded form for: $c");
	unlike($e, qr/\n/, 'no raw newlines');
	is(decode_shell_command($e, '/bin/sh'), $c, "round trip: $c");
	}
is(encode_shell_command('date +%s', '/bin/sh'), "/bin/sh -c 'date +%%s'",
   'percent is escaped');
is(encode_shell_command('echo $HOME', '/bin/sh'),
   "/bin/sh -c 'echo \$\$HOME'", 'dollar is escaped');
is(decode_shell_command('/usr/bin/foo --bar', '/bin/sh'), undef,
   'plain ExecStart is not decoded');
is(decode_shell_command("/bin/bash -c 'x'", '/bin/sh'), undef,
   'other shell is not decoded');

my @env = ( [ 'A', 'simple' ], [ 'B', 'has spaces' ],
	    [ 'C', 'quote " and \\ backslash' ], [ 'D', '50%' ],
	    [ 'E', '' ] );
foreach my $p (@env) {
	my $e = env_encode(@$p);
	is_deeply([ env_decode($e) ], [ $p ], "env round trip $p->[0]");
	}
is_deeply([ env_decode('A=1 "B=2 3" C=4') ],
	  [ [ 'A', '1' ], [ 'B', '2 3' ], [ 'C', '4' ] ],
	  'several variables on one line');

ok(valid_timer_name('backup'), 'simple name');
ok(valid_timer_name('my-job_2.daily'), 'name with punctuation');
ok(!valid_timer_name(''), 'empty name');
ok(!valid_timer_name('has space'), 'name with space');
ok(!valid_timer_name('../etc'), 'path traversal');
ok(!valid_timer_name('a/b'), 'slash');
ok(!valid_timer_name('-flag'), 'leading dash');
ok(!valid_timer_name('tmpl@x'), 'template marker');
is(unit_base('foo.timer'), 'foo', 'base of timer');
is(unit_base('foo.service'), 'foo', 'base of service');

done_testing();
