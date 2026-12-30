#!/bin/sh
# Installs the units for this user. The public address is in ~/.config/papilio/env (PAPILIO_BASE), never in git.
set -eu
cd "$(dirname "$0")"
test -f ~/.config/papilio/env || { echo "write PAPILIO_BASE=https://... to ~/.config/papilio/env first" >&2; exit 1; }
uv sync -q
mkdir -p ~/.config/systemd/user
cp systemd/papilio.service systemd/papilio-night.service systemd/papilio-night.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable -q papilio.service papilio-night.timer
systemctl --user restart papilio.service papilio-night.timer
