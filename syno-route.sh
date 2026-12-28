#!/usr/bin/env bash
# Reach the company network (Synology, 10.17.x.x) over the wired Ethernet, even when
# another service (e.g. Wi-Fi on the iPhone hotspot) is first in the service order:
#   - route:  10.17.0.0/16 via the Ethernet's gateway (persistent "additional route"
#             on the Ethernet service: survives reboots, only applies while it is up)
#   - DNS:    /etc/resolver/<domain> for the company domains, pointing at the
#             Ethernet's DHCP name servers (they are in 10.17.x.x, so they need the route)
#
#   ./syno-route.sh up       add or refresh the route and resolver files
#   ./syno-route.sh down     remove them
#   ./syno-route.sh status   show the route, resolver files and lookups (default)
#
# Reentrant: up and down can be run any number of times, also after an interrupted
# run; up refreshes the gateway and name servers when DHCP hands out new ones.
# Only resolver files carrying the MARKER line are written or removed.
#
# Overrides from the environment: SERVICE, GATEWAY, DNS_SERVERS ("a b c").
set -euo pipefail

SERVICE="${SERVICE:-USB 10/100/1000 LAN}"
DOMAINS=(synology.inc synois.synology.com chat.synology.com)
VBM=10.17.211.133
RESOLVER_DIR=/etc/resolver
MARKER="# managed by my-dot-files/syno-route.sh"

die() { echo "error: $*" >&2; exit 1; }

device() {
  networksetup -listallhardwareports \
    | awk -v port="Hardware Port: $SERVICE" '$0 == port { getline; print $2; exit }'
}

gateway() {
  if [[ -n "${GATEWAY:-}" ]]; then echo "$GATEWAY"; return; fi
  local gw
  gw="$(networksetup -getinfo "$SERVICE" 2>/dev/null | awk -F': ' '/^Router:/ {print $2}' || true)"
  [[ -n "$gw" && "$gw" != none ]] || die "no router on \"$SERVICE\"; is the Ethernet cable plugged in?"
  echo "$gw"
}

dns_servers() { # space separated, from the Ethernet's DHCP lease
  if [[ -n "${DNS_SERVERS:-}" ]]; then echo "$DNS_SERVERS"; return; fi
  local dev servers
  dev="$(device)"
  [[ -n "$dev" ]] || die "no network service \"$SERVICE\""
  servers="$(ipconfig getpacket "$dev" 2>/dev/null \
    | sed -n 's/^domain_name_server (ip_mult): {\(.*\)}$/\1/p' | tr -d ',' || true)"
  [[ -n "$servers" ]] || die "no DHCP name servers on $dev; set DNS_SERVERS=\"a b c\""
  echo "$servers"
}

# True when the file is absent or ours; refuses to touch files someone else made.
ours_or_absent() {
  [[ ! -e "$1" ]] || grep -qxF "$MARKER" "$1"
}

flush_dns() {
  sudo dscacheutil -flushcache
  sudo killall -HUP mDNSResponder 2>/dev/null || true
}

up() {
  local gw servers d f want changed=0
  gw="$(gateway)"
  servers="$(dns_servers)"
  sudo -v

  echo "==> Route: 10.17.0.0/16 via $gw on $SERVICE"
  sudo networksetup -setadditionalroutes "$SERVICE" 10.17.0.0 255.255.0.0 "$gw"

  sudo mkdir -p "$RESOLVER_DIR"
  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    want="$(printf '%s\n' "$MARKER"; printf 'nameserver %s\n' $servers)"
    if ! ours_or_absent "$f"; then
      echo "skip:   $f exists and is not managed by this script"
    elif [[ -e "$f" && "$(cat "$f")" == "$want" ]]; then
      echo "ok:     $f"
    else
      printf '%s\n' "$want" | sudo tee "$f" >/dev/null
      sudo chmod 644 "$f"
      echo "wrote:  $f -> $servers"
      changed=1
    fi
  done
  if (( changed )); then flush_dns; fi
}

down() {
  local d f changed=0
  sudo -v

  echo "==> Route: removing additional routes on $SERVICE"
  sudo networksetup -setadditionalroutes "$SERVICE"

  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    if [[ ! -e "$f" ]]; then
      echo "ok:     $f already gone"
    elif ours_or_absent "$f"; then
      sudo rm -f "$f"
      echo "removed: $f"
      changed=1
    else
      echo "skip:   $f is not managed by this script"
    fi
  done
  if (( changed )); then flush_dns; fi
}

status() {
  local d f ips
  echo "==> Additional routes on $SERVICE"
  networksetup -getadditionalroutes "$SERVICE"
  echo "==> Route to vbm ($VBM)"
  route -n get "$VBM" | awk '/gateway|interface/ {$1=$1; print "  " $0}'
  echo "==> Resolvers"
  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    if [[ -e "$f" ]]; then
      echo "  $d: $(grep '^nameserver' "$f" | awk '{print $2}' | tr '\n' ' ')"
    else
      echo "  $d: (none, uses the default DNS)"
    fi
  done
  echo "==> Lookups (system resolver)"
  for d in "${DOMAINS[@]}"; do
    ips="$(dscacheutil -q host -a name "$d" | awk '/^ip_address:/ {print $2}' | tr '\n' ' ')"
    echo "  $d: ${ips:-(no answer)}"
  done
}

case "${1:-status}" in
  up)     up;   status ;;
  down)   down; status ;;
  status) status ;;
  *) echo "usage: $0 [up|down|status]" >&2; exit 2 ;;
esac
