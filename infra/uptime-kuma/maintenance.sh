#!/bin/bash
# Bi-weekly maintenance for the GCP monitor host (cron: 1st and 15th, 03:00 IST).
# Updates OS packages and both container images, then reboots the VM. Steps are
# non-fatal so a mirror or registry hiccup still ends in a clean reboot.
set -uo pipefail

export DEBIAN_FRONTEND=noninteractive

log() { printf '[monitor-maint] %s\n' "$*"; }

log "updating system packages"
apt-get update -y || log "apt update failed"
apt-get upgrade -y || log "apt upgrade failed"

log "updating container images"
(cd /opt/uptime-kuma && docker compose pull --quiet && docker compose up -d --remove-orphans) || log "container update failed"

log "rebooting"
shutdown -r now
