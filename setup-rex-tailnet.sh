#!/usr/bin/env bash
# Throwaway: make the personal Rex server listen on the tailnet (port 7297).
# Everything here is a systemd *user* unit, so no sudo is needed.
set -euo pipefail

PORT=7297
DROPIN_DIR="$HOME/.config/systemd/user/rex.service.d"
DROPIN="$DROPIN_DIR/tailnet.conf"

echo "==> Checking tailscale"
tailscale status --self >/dev/null || { echo "tailscale is not up; aborting"; exit 1; }

echo "==> Writing $DROPIN"
mkdir -p "$DROPIN_DIR"
cat > "$DROPIN" <<EOF
[Service]
ExecStart=
ExecStart=/usr/bin/rex server run --log-format text --extra-listen tailnet://:$PORT
EOF

echo "==> Reloading systemd user manager and enabling rex.service at boot"
systemctl --user daemon-reload
systemctl --user enable rex.service

read -rp "Restart Rex now? This ends programs running in Rex terminals (sessions are restored). [y/N] " ans
if [[ "${ans,,}" == y* ]]; then
  systemctl --user restart rex.service
  sleep 1
  rex server status | grep -E 'listener|tailscale' || true
  journalctl --user -u rex -n 20 --no-pager | grep -i 'tailnet' || true
else
  echo "Skipped restart. Run later: systemctl --user restart rex.service"
fi

echo
echo "On another device, run:"
echo "  rex hosts add workstation http://$(hostname).$(tailscale status --json | jq -r .MagicDNSSuffix):$PORT"
echo
echo "To undo: rm $DROPIN && systemctl --user daemon-reload && systemctl --user disable rex.service && systemctl --user restart rex.service"
