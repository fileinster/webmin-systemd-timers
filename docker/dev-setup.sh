#!/bin/sh
# Runs at container boot: registers the bind-mounted module with Webmin,
# sets the root login and creates a test user with lingering enabled.
set -e

MOD=systemd-timers
for d in /usr/share/webmin /usr/libexec/webmin; do
	[ -d "$d" ] && ROOT=$d
done
[ -n "$ROOT" ] || { echo "Webmin not found" >&2; exit 1; }

# A pidfile left over from building the image stops Webmin starting
rm -f /var/webmin/miniserv.pid

# The module source is mounted at /src
ln -sfn /src "$ROOT/$MOD"

# Default module config, unless one exists already
mkdir -p "/etc/webmin/$MOD"
[ -s "/etc/webmin/$MOD/config" ] || cp /src/config "/etc/webmin/$MOD/config"

# Give root access to the module
if ! grep -q "^root:.*\b$MOD\b" /etc/webmin/webmin.acl; then
	sed -i "s/^root:\(.*\)$/root:\1 $MOD/" /etc/webmin/webmin.acl
fi
rm -f /etc/webmin/module.infos.cache /var/webmin/module.infos.cache

# Login for local development only (the port is bound to localhost)
"$ROOT/changepass.pl" /etc/webmin root "${WEBMIN_PASSWORD:-webmin-dev}" \
	>/dev/null
# changepass.pl restarts Webmin; leave starting it to webmin.service
/etc/webmin/stop >/dev/null 2>&1 || true
rm -f /var/webmin/miniserv.pid

# A regular user, so per-user timers can be tried out
if ! id alice >/dev/null 2>&1; then
	useradd -m -s /bin/bash alice
fi
loginctl enable-linger alice 2>/dev/null || \
	{ mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/alice; }
