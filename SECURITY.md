# Security policy

This module runs as root inside Webmin and writes systemd unit files, so
security problems are taken seriously.

## Supported versions

Fixes are made in the latest release only. Please upgrade before
reporting a problem, to check that it still happens.

## Reporting a vulnerability

Please **do not open a public issue** for a security problem.

Report it privately through GitHub instead: go to the repository's
**Security** tab and click **Report a vulnerability**, or use
[this link](https://github.com/fileinster/webmin-systemd-timers/security/advisories/new).
Only the maintainers can see the report.

Please include:

- what an attacker could do, and what access they need first (for
  example a Webmin login, or a local account on the server)
- steps to reproduce it
- the module, Webmin, systemd and operating system versions

You should get a reply within a week. Once the problem is confirmed, a fix
is prepared in private, released, and then announced in a GitHub security
advisory, with credit to you unless you would rather not be named.
