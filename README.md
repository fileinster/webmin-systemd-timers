# Webmin Systemd Timers

A [Webmin](https://webmin.com) module for managing **systemd timers**, the
modern replacement for cron jobs, without needing to remember unit file
syntax.

- **See every timer at a glance**: each schedule is shown in plain language
  ("Every weekday at 08:30", "Every 15 minutes") with the next run, the
  result of the last run, and whether it starts at boot.
- **Create timers in one form**: type a command as you would in a terminal,
  pick a schedule, done. The matching `.service` file is written for you,
  and shown with its own Edit button on the timer's page. Or point a timer
  at a service that already exists.
- **Schedules you can trust**: choose a preset (every few minutes, hourly,
  daily, weekly, monthly, yearly), paste a **cron schedule** such as
  `*/15 9-17 * * 1-5` to have it converted, or type any calendar
  expression. Every schedule is checked by `systemd-analyze` as you type,
  with the next five run times shown.
- **Every timer option**: calendar and relative triggers (after boot,
  repeat every N after the last run, ...), catch-up of missed runs,
  random delays, accuracy, waking from suspend, and more. Options the
  host's systemd is too old for are hidden. Anything else can be changed
  by editing the unit files directly, checked with `systemd-analyze verify`.
- **Run now, view logs, clone, turn on/off, delete**, for one timer or many.
- **Package timers are safe to change**: changes to timers that come with
  packages go into override files in `/etc`, survive upgrades, and can be
  reverted with one click. Package timers can be turned off or blocked
  (masked), but not deleted.
- **Per-user timers**: manage the timers of individual users
  (`systemctl --user`), and turn on lingering so they keep running when the
  user is logged out.

## Requirements

- Webmin 2.000 or later
- Linux with systemd 239 or later (RHEL/Alma/Rocky 8+, Debian 10+,
  Ubuntu 20.04+, Fedora, openSUSE, Arch, ...)

## Installation

Install straight from GitHub, without downloading anything first:

1. In Webmin, go to **Webmin → Webmin Configuration → Webmin Modules**.
2. Choose **From ftp or http URL** and enter:
   ```
   https://github.com/fileinster/webmin-systemd-timers/releases/latest/download/systemd-timers.wbm.gz
   ```
3. Click **Install Module**.

The module appears under **System → Systemd Timers**. If it is not listed,
refresh the menu (**Refresh Modules** in the Webmin menu).

To **upgrade**, install from the same URL again. It always points to the
latest release, and your settings are kept.

To install a **specific version**, use its URL from the
[releases page](https://github.com/fileinster/webmin-systemd-timers/releases),
for example `.../releases/download/v0.1.0/systemd-timers-0.1.0.wbm.gz`.

From the command line on the server, the same can be done with:

```sh
curl -fsSL -o /tmp/systemd-timers.wbm.gz \
  https://github.com/fileinster/webmin-systemd-timers/releases/latest/download/systemd-timers.wbm.gz
/usr/share/webmin/install-module.pl /tmp/systemd-timers.wbm.gz   # /usr/libexec/webmin on RHEL-like systems
```

## Configuration

Under **Module Config** you can choose:

- which users' timers are listed: users with timers or a running session
  (default), every user above the minimum UID, or none
- the lowest UID treated as a regular user (default 1000)
- whether new timers catch up on missed runs by default
- the shell used to run commands (default `/bin/sh`)
- how many log lines are shown

## How commands are stored

A command typed into the form is stored in the service as

```ini
ExecStart=/bin/sh -c '<your command>'
```

with systemd's `%` specifiers and `$` expansion escaped, so the command
behaves exactly as it would in a terminal: pipes, redirects, `&&`,
variables and multiple lines all work. Files created by the module start
with a `# Created by the Webmin systemd-timers module` comment.

## How this module was built

**This module was written with AI.** The code, tests and documentation
were written by Claude, Anthropic's AI model, working in Claude Code. The
maintainer decided what the module should do and how it should behave,
tried it out, and asked for changes. The maintainer has not reviewed
every line of the code personally.

It runs as root inside Webmin and writes systemd unit files, so please
weigh that before you install it. This is what has been done to make it
trustworthy:

- **It uses Webmin's own building blocks**: the `ui_*` functions for
  every page, `ReadParse` and Webmin's referer checks for every form, and
  Webmin's action log for every change.
- **227 automated tests** cover reading and writing unit files, schedule
  and cron conversion, time spans and command quoting. CI runs them, and
  checks that every script compiles, on each pull request (`make test`,
  `make lint`).
- **Tested as root in a browser on Debian 12 (systemd 252) and Rocky
  Linux 8 (systemd 239)**: creating, running, editing, deleting and
  cloning timers, overriding and reverting timers from packages, and
  per-user timers. These browser tests were run during development, using
  the containers in `docker/`; they are not yet part of the repository.
- **Per-user files are written as that user.** The module drops to the
  user's account before touching files in their home directory, so a
  user cannot trick it into overwriting system files with a symlink. This
  was tested with a symlink to `/etc/shadow`.
- **Every schedule is checked by systemd itself** (`systemd-analyze`)
  before it is saved. Unit files of system timers edited by hand through
  the module are checked with `systemd-analyze verify` before they are
  saved.

Review is very welcome, especially from people who know Webmin's
internals or systemd well. Please report bugs as
[issues](https://github.com/fileinster/webmin-systemd-timers/issues),
and security problems privately, as described in
[SECURITY.md](SECURITY.md).

## Contributing

Bug reports, ideas and pull requests are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md) for how to set up the development
environment and how changes are released, and the
[Code of Conduct](CODE_OF_CONDUCT.md). Please report security problems
privately, as described in [SECURITY.md](SECURITY.md).

## License

BSD 3-Clause, the same as Webmin. See [LICENSE](LICENSE).
