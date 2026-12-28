#!/usr/bin/env bash
# Send the company network (Synology vbm, 10.17.x.x) over the wired Ethernet, even
# when another service (e.g. Wi-Fi on the iPhone hotspot) is first in the service order.
# Adds persistent "additional routes" to the Ethernet service: they survive reboots
# and only apply while the Ethernet is connected.
#
#   ./syno-route.sh up       10.17.0.0/16 -> Ethernet (all of 10.17.x.x)
#   ./syno-route.sh down     remove the additional routes
#   ./syno-route.sh status   show the routes and where vbm goes (default)
#
# SERVICE and GATEWAY can be overridden from the environment. GATEWAY defaults to
# the router the Ethernet got from DHCP. Changing routes asks for sudo.
set -euo pipefail

SERVICE="${SERVICE:-USB 10/100/1000 LAN}"
VBM=10.17.211.133

gateway() {
  if [[ -n "${GATEWAY:-}" ]]; then echo "$GATEWAY"; return; fi
  local gw
  gw="$(networksetup -getinfo "$SERVICE" 2>/dev/null | awk -F': ' '/^Router:/ {print $2}' || true)"
  if [[ -z "$gw" || "$gw" == none ]]; then
    echo "no router on \"$SERVICE\"; is the Ethernet cable plugged in?" >&2
    exit 1
  fi
  echo "$gw"
}

up() {
  local gw
  gw="$(gateway)"
  echo "==> $SERVICE: 10.17.0.0/16 via $gw"
  sudo networksetup -setadditionalroutes "$SERVICE" 10.17.0.0 255.255.0.0 "$gw"
}

down() {
  echo "==> $SERVICE: removing additional routes"
  sudo networksetup -setadditionalroutes "$SERVICE"
}

status() {
  echo "==> Additional routes on $SERVICE"
  networksetup -getadditionalroutes "$SERVICE"
  echo "==> Route to vbm ($VBM)"
  route -n get "$VBM" | awk '/gateway|interface/ {$1=$1; print "  " $0}'
}

case "${1:-status}" in
  up)     up;   status ;;
  down)   down; status ;;
  status) status ;;
  *) echo "usage: $0 [up|down|status]" >&2; exit 2 ;;
esac
