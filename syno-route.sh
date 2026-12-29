#!/usr/bin/env bash
# Reach the company network (Synology, 10.17.x.x) over whichever interface can reach it,
# even when another service (e.g. the iPhone hotspot) is first in the service order.
#
# up probes the candidate services in order (SERVICES, Ethernet first, then Wi-Fi): a
# service is usable when it is up, has a router and DHCP name servers, and one of those
# name servers answers DNS over TCP/53 through that interface (nc -b <dev>). The first
# usable one gets:
#   - route:  10.17.0.0/16 via its gateway (persistent "additional route" on that
#             service: survives reboots, only applies while the service is up); the
#             route is removed from the other candidates
#   - DNS:    /etc/resolver/<domain> for the company domains (and their subdomains,
#             e.g. *.syno), pointing at its DHCP name servers (they are in
#             10.17.x.x, so they need the route)
#
#   ./syno-route.sh up       probe, then add or refresh the route and resolver files
#   ./syno-route.sh down     remove them (from every candidate service)
#   ./syno-route.sh status   show the probes, routes, resolver files and lookups (default)
#   ./syno-route.sh flush    clear the macOS DNS cache (stale answers after a network switch)
#
# Reentrant: up and down can be run any number of times, also after an interrupted
# run; up re-probes and refreshes the gateway and name servers each time.
# Only resolver files carrying the MARKER line are written or removed.
#
# Overrides from the environment: SERVICE (skip probing, use this service),
# GATEWAY, DNS_SERVERS ("a b c"), TIMEOUT (seconds per check, default 3).
set -euo pipefail

SERVICES=("USB 10/100/1000 LAN" "Wi-Fi")
if [[ -n "${SERVICE:-}" ]]; then SERVICES=("$SERVICE"); fi
DOMAINS=(synology.inc synois.synology.com chat.synology.com syno) # each also covers its subdomains (*.syno)
# Host names status looks up; syno itself has no address, so a host in it stands in.
LOOKUPS=(synology.inc synois.synology.com chat.synology.com dpg.syno)
VBM=10.17.211.133
RESOLVER_DIR=/etc/resolver
MARKER="# managed by my-dot-files/syno-route.sh"
TIMEOUT="${TIMEOUT:-3}"

die() { echo "error: $*" >&2; exit 1; }

# Run a command, killing it after $1 seconds (macOS has no timeout(1); perl ships with it).
# Exit status 142 (SIGALRM) means it timed out.
with_timeout() {
  local secs="$1"; shift
  perl -e 'alarm shift; exec @ARGV or die "exec: $!\n"' "$secs" "$@"
}

device() { # $1 = service; its interface (en0, en7, ...)
  networksetup -listallhardwareports \
    | awk -v port="Hardware Port: $1" '$0 == port { getline; print $2; exit }'
}

gateway() { # $1 = service; empty when it has no router
  if [[ -n "${GATEWAY:-}" ]]; then echo "$GATEWAY"; return; fi
  local gw
  gw="$(networksetup -getinfo "$1" 2>/dev/null | awk -F': ' '/^Router:/ {print $2}' || true)"
  [[ "$gw" == none ]] && gw=""
  echo "$gw"
}

dns_servers() { # $1 = device; space separated, from its DHCP lease; empty when none
  if [[ -n "${DNS_SERVERS:-}" ]]; then echo "$DNS_SERVERS"; return; fi
  ipconfig getpacket "$1" 2>/dev/null \
    | sed -n 's/^domain_name_server (ip_mult): {\(.*\)}$/\1/p' | tr -d ',' || true
}

# Probe a service. Prints "ok <device> <gateway> <servers...>" when a name server answers
# through its interface, else "no <reason>". Never fails.
probe() {
  local svc="$1" dev gw servers ns
  dev="$(device "$svc")"
  [[ -n "$dev" ]] || { echo "no no such service"; return; }
  ipconfig getifaddr "$dev" >/dev/null 2>&1 || { echo "no $dev is down"; return; }
  gw="$(gateway "$svc")"
  [[ -n "$gw" ]] || { echo "no no router on $dev"; return; }
  servers="$(dns_servers "$dev")"
  [[ -n "$servers" ]] || { echo "no no DHCP name servers on $dev"; return; }
  for ns in $servers; do
    if with_timeout "$TIMEOUT" nc -z -G "$TIMEOUT" -b "$dev" "$ns" 53 >/dev/null 2>&1; then
      echo "ok $dev $gw $servers"; return
    fi
  done
  echo "no name servers ($servers) do not answer through $dev"
}

# True when the file is absent or ours; refuses to touch files someone else made.
ours_or_absent() {
  [[ ! -e "$1" ]] || grep -qxF "$MARKER" "$1"
}

flush_dns() {
  sudo dscacheutil -flushcache
  sudo killall -HUP mDNSResponder 2>/dev/null || true
}

has_route() { # $1 = service
  networksetup -getadditionalroutes "$1" 2>/dev/null | grep -q '^10\.17\.0\.0 '
}

up() {
  local svc result chosen="" dev gw servers d f want changed=0
  for svc in "${SERVICES[@]}"; do
    result="$(probe "$svc")"
    echo "probe:  $svc: $result"
    if [[ -z "$chosen" && "$result" == ok\ * ]]; then
      chosen="$svc"
      read -r _ dev gw servers <<<"$result"
    fi
  done
  [[ -n "$chosen" ]] || die "no service reaches the company DNS; check the cable / Wi-Fi"
  sudo -v

  echo "==> Route: 10.17.0.0/16 via $gw on $chosen ($dev)"
  sudo networksetup -setadditionalroutes "$chosen" 10.17.0.0 255.255.0.0 "$gw"
  for svc in "${SERVICES[@]}"; do
    if [[ "$svc" != "$chosen" ]] && has_route "$svc"; then
      echo "        removing the route from $svc"
      sudo networksetup -setadditionalroutes "$svc"
    fi
  done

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
  local svc d f changed=0
  sudo -v

  for svc in "${SERVICES[@]}"; do
    if has_route "$svc"; then
      echo "==> Route: removing additional routes on $svc"
      sudo networksetup -setadditionalroutes "$svc"
    fi
  done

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
  local svc d f ips ns nss rc
  echo "==> Probes (company DNS over TCP/53 per interface, ${TIMEOUT}s each)"
  for svc in "${SERVICES[@]}"; do
    echo "  $svc: $(probe "$svc")"
  done
  echo "==> Additional routes"
  for svc in "${SERVICES[@]}"; do
    echo "  $svc: $(networksetup -getadditionalroutes "$svc" 2>&1 | tr '\n' ' ')"
  done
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
  echo "==> Name servers (DNS query for synology.inc, ${TIMEOUT}s each)"
  nss="$(grep -h '^nameserver' "$RESOLVER_DIR"/* 2>/dev/null | awk '{print $2}' | sort -u || true)"
  if [[ -z "$nss" ]]; then # no resolver files: check the system's (IPv4) DNS servers instead
    nss="$(scutil --dns | sed -n '/^DNS configuration$/,/^DNS configuration (for scoped/p' \
      | awk '/nameserver\[/ && $3 ~ /^[0-9.]+$/ {print $3}' | sort -u)"
  fi
  for ns in $nss; do
    if dig +time="$TIMEOUT" +tries=1 @"$ns" synology.inc SOA >/dev/null 2>&1; then
      echo "  $ns: answers"
    else
      echo "  $ns: no response (unreachable or blocked)"
    fi
  done
  echo "==> Lookups (system resolver, ${TIMEOUT}s each)"
  for d in "${LOOKUPS[@]}"; do
    rc=0
    ips="$(with_timeout "$TIMEOUT" dscacheutil -q host -a name "$d" 2>/dev/null)" || rc=$?
    ips="$(awk '/^ip_address:/ {print $2}' <<<"$ips" | tr '\n' ' ')"
    if (( rc == 142 )); then
      echo "  $d: (timed out)"
    else
      echo "  $d: ${ips:-(no answer)}"
    fi
  done
}

case "${1:-status}" in
  up)     up;   status ;;
  down)   down; status ;;
  status) status ;;
  flush)  echo "==> Flushing the DNS cache"; flush_dns; status ;;
  *) echo "usage: $0 [up|down|status|flush]" >&2; exit 2 ;;
esac
