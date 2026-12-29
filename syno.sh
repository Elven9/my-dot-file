#!/usr/bin/env bash
# syno.sh: reach the company network (Synology, 10.x) from this Mac, in one of two modes.
#
#   office  physically in the company: route 10.17.0.0/16 over whichever interface reaches
#           it, even when another service (e.g. the iPhone hotspot) is first in the service
#           order. Probes the candidate services in order (SERVICES, Ethernet first, then
#           Wi-Fi): a service is usable when it is up, has a router and DHCP name servers,
#           and one of those answers DNS over TCP/53 through that interface (nc -b <dev>)
#           with a company address for PROBE_NAME (so a home router's DNS does not count).
#           The first usable one gets the route as a persistent "additional route" (survives
#           reboots, only applies while the service is up); the others lose it.
#   vpn     anywhere else: the FortiGate SSL VPN through openfortivpn, configured by
#           openfortivpn.conf next to this script. Runs in the foreground; the VPN brings
#           its own routes (10.14-19.x and more, through ppp0).
#
# DNS, both modes: /etc/resolver/<domain> for the company domains (and their subdomains,
# e.g. *.syno) pointing at the company name servers: the office DHCP ones, or the ones the
# VPN pushes (openfortivpn only writes those to /etc/resolv.conf, which macOS ignores).
# Not all of synology.com: the VPN gateway (apg.fgvpn.synology.com) is in it and must
# resolve through the normal DNS. Only resolver files carrying a MARKER line are written or
# removed; anyone else's are left alone.
#
#   ./syno.sh office    probe, then add or refresh the route and resolver files
#   ./syno.sh vpn       run the tunnel (asks for the Mac password for sudo, then the Synology
#                       desktop password); resolver files only while it runs; Ctrl-C ends it
#   ./syno.sh down      undo either mode: stop the tunnel, remove the routes and resolver files
#   ./syno.sh status    mode and health checks (default); exit 0 = healthy, 1 = not
#   ./syno.sh flush     clear the macOS DNS cache (stale answers after a network switch)
#
# The modes exclude each other: office refuses while the VPN runs, vpn removes the office
# route. The macOS DNS cache is flushed whenever the mode or the resolver files change, and
# once more when the tunnel is up (lookups that failed while it connected are not kept). Reentrant: every command can be run any number of times, also after an
# interrupted run; office re-probes and refreshes the gateway and name servers each time.
#
# Overrides from the environment: SERVICE (office: skip probing, use this service),
# GATEWAY, DNS_SERVERS ("a b c", office), TIMEOUT (seconds per check, default 3).
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="$DIR/openfortivpn.conf"
SERVICES=("USB 10/100/1000 LAN" "Wi-Fi")
if [[ -n "${SERVICE:-}" ]]; then SERVICES=("$SERVICE"); fi
DOMAINS=(synology.inc syno synodev.com synois.synology.com chat.synology.com)
# Host names status looks up; syno itself has no address, so a host in it stands in.
LOOKUPS=(synology.inc synois.synology.com chat.synology.com dpg.syno)
VPN_DNS=(10.17.253.253 10.17.250.253) # name servers the VPN pushes
VBM=10.17.211.133                     # internal host for the route and ping checks
PROBE_NAME=dpg.syno                   # internal name only the company DNS answers (10.x)
RESOLVER_DIR=/etc/resolver
MARKER="# managed by my-dot-files/syno.sh"
# Markers of the scripts this one replaced: their files count as ours too.
OLD_MARKERS=("# managed by my-dot-files/syno-route.sh" "# managed by my-dot-files/vpn.sh")
TIMEOUT="${TIMEOUT:-3}"
# Two different passwords are asked for: say which is which.
SUDO_PROMPT="[sudo] password of this Mac (%u): "

die() { echo "error: $*" >&2; exit 1; }
sudo_auth() { sudo -p "$SUDO_PROMPT" -v; }

# Run a command, killing it after $1 seconds (macOS has no timeout(1); perl ships with it).
# Exit status 142 (SIGALRM) means it timed out.
with_timeout() {
  local secs="$1"; shift
  perl -e 'alarm shift; exec @ARGV or die "exec: $!\n"' "$secs" "$@"
}

flush_dns() {
  sudo dscacheutil -flushcache
  sudo killall -HUP mDNSResponder 2>/dev/null || true
}

DNS_CHANGED=0 # set by write_resolvers / remove_resolvers when they change a file

# flush_if_changed <mode before>: flush once when the mode or a resolver file changed
flush_if_changed() {
  local after
  after="$(current_mode)"
  if (( DNS_CHANGED )) || [[ "$1" != "$after" ]]; then
    echo "==> Flushing the DNS cache ($1 -> $after)"
    flush_dns
  fi
  DNS_CHANGED=0
}

# --- office: services, probes, routes -------------------------------------------------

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
# through its interface with a company address, else "no <reason>". Never fails.
probe() {
  local svc="$1" dev ip gw servers ns answer answered=""
  dev="$(device "$svc")"
  [[ -n "$dev" ]] || { echo "no no such service"; return; }
  ip="$(ipconfig getifaddr "$dev" 2>/dev/null)" || { echo "no $dev is down"; return; }
  gw="$(gateway "$svc")"
  [[ -n "$gw" ]] || { echo "no no router on $dev"; return; }
  servers="$(dns_servers "$dev")"
  [[ -n "$servers" ]] || { echo "no no DHCP name servers on $dev"; return; }
  for ns in $servers; do
    with_timeout "$TIMEOUT" nc -z -G "$TIMEOUT" -b "$dev" "$ns" 53 >/dev/null 2>&1 || continue
    # -b <ip>: macOS scopes a socket bound to an interface address to that interface
    answer="$(dig +tcp +time="$TIMEOUT" +tries=1 +short -b "$ip" @"$ns" "$PROBE_NAME" A 2>/dev/null || true)"
    if grep -q '^10\.' <<<"$answer"; then
      echo "ok $dev $gw $servers"; return
    fi
    answered+=" $ns"
  done
  if [[ -n "$answered" ]]; then
    echo "no$answered answer through $dev but not with a company address for $PROBE_NAME (not the office network)"
  else
    echo "no name servers ($servers) do not answer through $dev"
  fi
}

has_route() { # $1 = service
  networksetup -getadditionalroutes "$1" 2>/dev/null | grep -q '^10\.17\.0\.0 '
}

office_service() { # the service carrying the office route; empty when none
  local svc
  for svc in "${SERVICES[@]}"; do
    if has_route "$svc"; then echo "$svc"; return; fi
  done
  return 0
}

remove_office_routes() {
  local svc
  for svc in "${SERVICES[@]}"; do
    if has_route "$svc"; then
      echo "==> Route: removing the office route on $svc"
      sudo networksetup -setadditionalroutes "$svc"
    fi
  done
}

# --- vpn: openfortivpn -----------------------------------------------------------------

vpn_running() { pgrep -x openfortivpn >/dev/null; }

conf_value() { # $1 = key in openfortivpn.conf
  awk -F' *= *' -v k="$1" '$1 == k {print $2; exit}' "$CONF"
}

ppp_iface() { # the ppp interface with an IPv4 address; empty when none
  local i
  for i in $(ifconfig -l); do
    if [[ "$i" == ppp* ]] && ifconfig "$i" 2>/dev/null | grep -q 'inet '; then
      echo "$i"; return
    fi
  done
  return 0
}

current_mode() { # vpn, office or off
  if vpn_running; then echo vpn
  elif [[ -n "$(office_service)" ]]; then echo office
  else echo off
  fi
}

# --- DNS resolver files ------------------------------------------------------------------

ours() { # $1 = file; true when it exists and carries our (or a replaced script's) marker
  local m
  [[ -e "$1" ]] || return 1
  for m in "$MARKER" "${OLD_MARKERS[@]}"; do
    if grep -qxF "$m" "$1"; then return 0; fi
  done
  return 1
}

write_resolvers() { # $@ = name servers
  local d f want
  want="$(printf '%s\n' "$MARKER"; printf 'nameserver %s\n' "$@")"
  sudo mkdir -p "$RESOLVER_DIR"
  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    if [[ -e "$f" ]] && ! ours "$f"; then
      echo "skip:   $f exists and is not managed by this script"
    elif [[ -e "$f" && "$(cat "$f")" == "$want" ]]; then
      echo "ok:     $f"
    else
      printf '%s\n' "$want" | sudo tee "$f" >/dev/null
      sudo chmod 644 "$f"
      echo "wrote:  $f -> $*"
      DNS_CHANGED=1
    fi
  done
}

remove_resolvers() {
  local d f
  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    if ours "$f"; then
      sudo rm -f "$f"
      echo "removed: $f"
      DNS_CHANGED=1
    elif [[ -e "$f" ]]; then
      echo "skip:   $f is not managed by this script"
    fi
  done
}

# --- commands ------------------------------------------------------------------------------

office() {
  local svc result chosen="" dev gw servers before
  before="$(current_mode)"
  if vpn_running; then
    die "the VPN is running; stop it first (Ctrl-C in its terminal, or ./syno.sh down)"
  fi
  for svc in "${SERVICES[@]}"; do
    result="$(probe "$svc")"
    echo "probe:  $svc: $result"
    if [[ -z "$chosen" && "$result" == ok\ * ]]; then
      chosen="$svc"
      read -r _ dev gw servers <<<"$result"
    fi
  done
  [[ -n "$chosen" ]] || die "no service reaches the company DNS; check the cable / Wi-Fi (not in the office? ./syno.sh vpn)"
  sudo_auth

  echo "==> Route: 10.17.0.0/16 via $gw on $chosen ($dev)"
  sudo networksetup -setadditionalroutes "$chosen" 10.17.0.0 255.255.0.0 "$gw"
  for svc in "${SERVICES[@]}"; do
    if [[ "$svc" != "$chosen" ]] && has_route "$svc"; then
      echo "        removing the route from $svc"
      sudo networksetup -setadditionalroutes "$svc"
    fi
  done
  # shellcheck disable=SC2086 # servers is a space separated list
  write_resolvers $servers
  flush_if_changed "$before"
}

vpn() {
  local host port rc=0
  command -v openfortivpn >/dev/null || die "openfortivpn is not installed (brew install openfortivpn)"
  [[ -f "$CONF" ]] || die "$CONF not found"
  if vpn_running; then
    echo "openfortivpn is already running; checking the resolver files"
    sudo_auth
    write_resolvers "${VPN_DNS[@]}"
    flush_if_changed vpn
    status
    return
  fi
  host="$(conf_value host)"; port="$(conf_value port)"; port="${port:-443}"
  [[ -n "$host" ]] || die "no host in $CONF"
  if with_timeout "$TIMEOUT" nc -z -G "$TIMEOUT" "$host" "$port" >/dev/null 2>&1; then
    echo "ok:     gateway $host:$port reachable"
  else
    die "gateway $host:$port not reachable; check the internet connection"
  fi
  sudo_auth
  local before watcher
  before="$(current_mode)"
  remove_office_routes   # the VPN brings its own routes
  write_resolvers "${VPN_DNS[@]}"
  flush_if_changed "$before"
  # Flush again once the tunnel is up: lookups that failed while it connected may be cached.
  ( for _ in $(seq 1 120); do
      if [[ -n "$(ppp_iface)" ]]; then sleep 1; flush_dns; exit 0; fi
      sleep 1
    done ) &
  watcher=$!
  echo "==> Starting the tunnel (Ctrl-C to stop; run './syno.sh status' in another terminal)"
  echo "    'VPN account password' below = your Synology DESKTOP password (not the Mac one)"
  # Not exec: the resolver files must go when openfortivpn ends (Ctrl-C, drop, ./syno.sh down).
  # Ctrl-C reaches openfortivpn too (same process group); this script ignores it and waits.
  trap '' INT
  sudo openfortivpn -c "$CONF" || rc=$?
  trap - INT
  kill "$watcher" 2>/dev/null || true
  echo "==> Tunnel ended (exit $rc); removing the resolver files"
  sudo_auth 2>/dev/null || true
  remove_resolvers
  flush_if_changed vpn
  return "$rc"
}

down() {
  local i before
  before="$(current_mode)"
  sudo_auth
  if vpn_running; then
    echo "==> Stopping openfortivpn"
    sudo pkill -INT -x openfortivpn   # SIGINT: lets it remove its routes and stop pppd
    for i in $(seq 1 10); do
      vpn_running || break
      sleep 1
    done
    vpn_running && die "openfortivpn still running after 10s; try: sudo pkill -TERM -x openfortivpn"
    echo "stopped"
  fi
  remove_office_routes
  # vpn removes them too when it sees the tunnel end; this covers a tunnel started elsewhere
  remove_resolvers
  flush_if_changed "$before"
  echo "company network: off"
}

# status: each check prints ok/FAIL; returns 1 when any check fails or no mode is active.
status() {
  local fail=0 mode svc dev="" ifc="" pid etime via n f d s ns nss="" ips rc
  ok()  { echo "  ok:   $*"; }
  bad() { echo "  FAIL: $*"; fail=1; }

  svc="$(office_service)"
  if vpn_running; then mode=vpn
  elif [[ -n "$svc" ]]; then mode=office; dev="$(device "$svc")"
  else mode=off
  fi
  echo "==> Mode: $mode${dev:+ ($svc, $dev)}"

  if [[ "$mode" == vpn ]]; then
    echo "==> Tunnel"
    pid="$(pgrep -x openfortivpn | head -1)"
    etime="$(ps -o etime= -p "$pid" | tr -d ' ')"
    ok "openfortivpn running (pid $pid, up $etime)"
    ifc="$(ppp_iface)"
    if [[ -n "$ifc" ]]; then
      ok "$ifc $(ifconfig "$ifc" | awk '/inet / {print $2}')"
      n="$(netstat -rn -f inet | awk -v i="$ifc" '$4 == i' | wc -l | tr -d ' ')"
      if (( n > 0 )); then ok "$n routes through $ifc"; else bad "no routes through $ifc"; fi
    else
      bad "no ppp interface with an address (still connecting?)"
    fi
    [[ -z "$svc" ]] || bad "office route still on $svc (./syno.sh vpn removes it)"
  else
    echo "==> Office probes (company DNS over TCP/53 per interface, ${TIMEOUT}s each)"
    for s in "${SERVICES[@]}"; do echo "  $s: $(probe "$s")"; done
    echo "==> Additional routes"
    for s in "${SERVICES[@]}"; do
      echo "  $s: $(networksetup -getadditionalroutes "$s" 2>&1 | tr '\n' ' ')"
    done
    ifc="$dev"
  fi

  if [[ "$mode" == off ]]; then
    for d in "${DOMAINS[@]}"; do
      if ours "$RESOLVER_DIR/$d"; then bad "leftover $RESOLVER_DIR/$d (./syno.sh down removes it)"; fi
    done
    echo
    echo "company network: not connected (in the office: ./syno.sh office, else: ./syno.sh vpn)"
    return 1
  fi

  echo "==> Resolvers"
  for d in "${DOMAINS[@]}"; do
    f="$RESOLVER_DIR/$d"
    if [[ -e "$f" ]]; then
      s="$(awk '/^nameserver/ {print $2}' "$f" | tr '\n' ' ')"
      if ours "$f"; then ok "$d -> $s"; else ok "$d -> $s(not managed by this script)"; fi
      nss+=" $s"
    else
      bad "$d has no resolver file (./syno.sh $mode writes it)"
    fi
  done
  nss="$(tr ' ' '\n' <<<"$nss" | awk 'NF' | sort -u | tr '\n' ' ')"

  echo "==> Routes (expected through ${ifc:-?})"
  for d in "$VBM" $nss; do
    via="$(route -n get "$d" 2>/dev/null | awk '/interface:/ {print $2}')"
    if [[ -n "$ifc" && "$via" == "$ifc" ]]; then
      ok "$d via $via"
    else
      bad "$d via ${via:-nothing} (a more specific route wins: netstat -rn -f inet)"
    fi
  done

  echo "==> Name servers (DNS query for synology.inc, ${TIMEOUT}s each)"
  for ns in $nss; do
    if dig +time="$TIMEOUT" +tries=1 @"$ns" synology.inc SOA >/dev/null 2>&1; then
      ok "$ns answers"
    else
      bad "$ns does not answer"
    fi
  done

  echo "==> Lookups (system resolver, ${TIMEOUT}s each)"
  for d in "${LOOKUPS[@]}"; do
    rc=0
    ips="$(with_timeout "$TIMEOUT" dscacheutil -q host -a name "$d" 2>/dev/null)" || rc=$?
    ips="$(awk '/^ip_address:/ {print $2}' <<<"$ips" | tr '\n' ' ')"
    if (( rc == 142 )); then bad "$d timed out"
    elif [[ -n "$ips" ]]; then ok "$d -> $ips"
    else bad "$d no answer"
    fi
  done

  echo "==> Reachability"
  if ping -c 2 -t "$TIMEOUT" "$VBM" >/dev/null 2>&1; then ok "ping $VBM"; else bad "ping $VBM"; fi

  echo
  if (( fail )); then echo "company network ($mode): NOT HEALTHY"; return 1; fi
  echo "company network ($mode): healthy"
}

case "${1:-status}" in
  office) office; status ;;
  vpn)    vpn ;;
  down)   down ;;
  status) status ;;
  flush)  echo "==> Flushing the DNS cache"; sudo_auth; flush_dns; status ;;
  *) echo "usage: $0 [office|vpn|down|status|flush]" >&2; exit 2 ;;
esac
