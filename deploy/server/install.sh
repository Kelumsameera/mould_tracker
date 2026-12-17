#!/usr/bin/env bash
# Installs (or updates) the pull-based auto-deploy on the server. Run as root
# from the app checkout: bash deploy/server/install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
install -d /usr/local/lib/tool-tracker-deploy
install -m 755 "$here/auto-deploy.sh" /usr/local/lib/tool-tracker-deploy/auto-deploy.sh
install -m 644 "$here/tool-tracker-deploy.service" /etc/systemd/system/tool-tracker-deploy.service
install -m 644 "$here/tool-tracker-deploy.timer" /etc/systemd/system/tool-tracker-deploy.timer
systemctl daemon-reload
systemctl enable --now tool-tracker-deploy.timer
systemctl list-timers tool-tracker-deploy.timer --no-pager
