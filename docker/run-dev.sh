#!/bin/sh
# Start a development container with Webmin, systemd and this module,
# using Podman (preferred, no extra privileges needed) or Docker.
#
#   docker/run-dev.sh [debian|rocky8] [base-image]
#
# debian  - Debian 12 (systemd 252) on https://localhost:10000
#           (another Debian or Ubuntu release can be given as base-image,
#           eg. ubuntu:24.04)
# rocky8  - Rocky Linux 8 (systemd 239) on https://localhost:10001
#
# Log in as root with the password "webmin-dev" (or $WEBMIN_PASSWORD).
# Stop and remove the container with: podman rm -f webmin-st-<flavour>
set -e

FLAVOUR=${1:-debian}
cd "$(dirname "$0")/.."

if command -v podman >/dev/null 2>&1; then
	ENGINE=podman
	# Podman runs systemd containers without extra privileges
	RUNARGS="--systemd=always"
elif command -v docker >/dev/null 2>&1; then
	ENGINE=docker
	RUNARGS="--privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock --tmpfs /tmp"
else
	echo "Neither podman nor docker is installed" >&2
	exit 1
fi

case "$FLAVOUR" in
debian)
	FILE=docker/Dockerfile.debian; PORT=10000; BASE=${2:-debian:12} ;;
rocky8)
	FILE=docker/Dockerfile.rocky; PORT=10001; BASE=${2:-rockylinux:8} ;;
*)
	echo "Unknown flavour $FLAVOUR (use debian or rocky8)" >&2
	exit 1 ;;
esac

NAME=webmin-st-$FLAVOUR
$ENGINE build -t "$NAME" -f "$FILE" --build-arg BASE="$BASE" .
$ENGINE rm -f "$NAME" >/dev/null 2>&1 || true
# shellcheck disable=SC2086
$ENGINE run -d --name "$NAME" $RUNARGS \
	-p "127.0.0.1:$PORT:10000" \
	-e WEBMIN_PASSWORD="${WEBMIN_PASSWORD:-webmin-dev}" \
	-v "$PWD/systemd-timers:/src:ro" \
	"$NAME" >/dev/null
echo "Started $NAME: https://localhost:$PORT (root / ${WEBMIN_PASSWORD:-webmin-dev})"
