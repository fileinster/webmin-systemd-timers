# Contributing

Thanks for helping improve this module! Bug reports, feature ideas and pull
requests are all welcome.

## Layout

| Path | What it is |
| --- | --- |
| `systemd-timers/` | The Webmin module itself. This directory is what gets packaged. |
| `systemd-timers/timers-core.pl` | Pure-Perl logic (unit file parsing and editing, schedules, escaping) with no Webmin dependency. Most changes with logic in them belong here, with tests. |
| `systemd-timers/systemd-timers-lib.pl` | Talks to `systemctl`, `journalctl` and `systemd-analyze`, reads and writes files, and holds the shared UI helpers. |
| `systemd-timers/*.cgi` | One page or action each. |
| `systemd-timers/lang/en` | Every user-visible string. Translations go in `lang/<code>`. |
| `systemd-timers/help/` | Help pages linked from the UI. |
| `t/` | Unit tests for `timers-core.pl`. |
| `docker/`, `compose.yaml` | Development environments with Webmin and systemd. |

## Development environment

You need Docker with Compose. The module directory is mounted into the
container, so changes show up on the next page load without rebuilding.

```sh
docker compose up -d --build debian    # Debian 12, systemd 252
# open https://localhost:10000 and log in as root / webmin-dev
```

The `rocky8` service runs Rocky Linux 8 with systemd 239, the oldest
supported version, on port 10001. Other Debian-family releases can be
tried with `DEBIAN_BASE=ubuntu:24.04 docker compose up -d --build debian`.

Each container has a user `alice` with lingering turned on, for trying out
per-user timers. Set `WEBMIN_PASSWORD` to use a different password. The
ports are only bound to localhost.

## Checks

```sh
make test   # unit tests (some use systemd-analyze if it is installed)
make lint   # compile-checks every script against Webmin's source,
            # which is cloned into .webmin-src the first time
make dist   # builds dist/systemd-timers-<version>.wbm.gz
```

CI runs all three on every pull request.

## Coding style

Follow Webmin's own conventions, so the code reads like the rest of
Webmin:

- tabs for indentation, braces as in the existing files
- call Webmin functions with `&`, and build HTML with the `ui_*` functions
  so every theme renders it properly
- never hard-code user-visible text: add it to `lang/en`
- escape anything from users or systemd with `&html_escape`, and quote
  shell arguments with `quotemeta` (see `unit_args`)
- the module must keep working on systemd 239 and Webmin 2.000. Gate
  newer timer options through `@TIMER_OPTIONS` in `timers-core.pl`.

## Commits, pull requests and releases

- Work on a branch, and open a pull request against `main`. Pull requests
  need a review from a maintainer before they are merged.
- Use [Conventional Commits](https://www.conventionalcommits.org/) for
  commit messages and PR titles, for example
  `feat(schedule): add a quarterly preset` or
  `fix(save): keep comments in override files`. PRs are squash-merged, so
  the PR title becomes the commit on `main` and is checked by CI.
- Versions follow [Semantic Versioning](https://semver.org/).
  [release-please](https://github.com/googleapis/release-please) keeps a
  release PR open that collects the changes, bumps the version in
  `module.info` and updates `CHANGELOG.md`. Merging that PR publishes the
  release with the `.wbm.gz` attached.
