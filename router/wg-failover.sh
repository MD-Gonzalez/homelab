#!/bin/sh
#
# wg-failover.sh — keep the router's WireGuard links to the AWS relay alive.
# Runs every minute from root's crontab.
#
# Both links go to the Lightsail relay (vpn.sigilos.st):
#   wg0  :51820  home link: VPN clients reach the LAN through it
#   wg1  :51821  Argentina exit link: "Exit AR" clients leave through home
#
# For each link the script:
#   0. recreates the interface (netstart) if it is missing,
#   1. re-applies /etc/wireguard/<if>.conf if the interface has no peers
#      (boot-time setconf failed),
#   2. makes sure the relay peer holds its allowed-ips and the static route
#      from hostname.<if> is present,
#   3. if the relay fails 3 checks in a row (~3 min), re-resolves the
#      endpoint so a changed relay IP is picked up (wg resolves names once).

WG=/usr/local/bin/wg

log() { logger -t wg-failover "$*"; }

# check_link IF PEER_PUBKEY PEER_IP ENDPOINT ALLOWED ALLOWED_RE ROUTE_NET ROUTE_GW
check_link() {
    ifc=$1 pub=$2 peer_ip=$3 endpoint=$4 allowed=$5 allowed_re=$6 rnet=$7 rgw=$8
    conf=/etc/wireguard/$ifc.conf
    fail_file=/tmp/wg_fail_count.$ifc

    # 0. Interface missing (hostname.$ifc failed at boot): create it again.
    if ! ifconfig "$ifc" >/dev/null 2>&1; then
        sh /etc/netstart "$ifc" && log "$ifc was missing, ran netstart $ifc"
    fi

    # 1. No peers: apply the config again.
    if ! $WG show "$ifc" endpoints 2>/dev/null | grep -q ':'; then
        if $WG setconf "$ifc" "$conf"; then
            log "$ifc had no peers, re-applied $conf"
        else
            log "$ifc has no peers and setconf failed (DNS not up yet?)"
        fi
        return
    fi

    # 2. Relay peer must hold its allowed-ips; the static route must exist.
    if ! $WG show "$ifc" allowed-ips | grep "^$pub" | grep -q "$allowed_re"; then
        $WG set "$ifc" peer "$pub" allowed-ips "$allowed"
        log "$ifc: restored allowed-ips ($allowed)"
    fi
    if route -q add -inet "$rnet" "$rgw" >/dev/null 2>&1; then
        log "$ifc: restored route $rnet via $rgw"
    fi

    # 3. Relay answering: reset the failure count, nothing to do.
    if ping -c 2 -w 2 "$peer_ip" >/dev/null 2>&1; then
        echo 0 > "$fail_file"
        return
    fi

    # Only act after 3 failed checks in a row (~3 min), so a lost handshake
    # packet or a short blip doesn't trigger a re-resolve.
    fails=$(( $(cat "$fail_file" 2>/dev/null || echo 0) + 1 ))
    echo "$fails" > "$fail_file"
    [ "$fails" -lt 3 ] && return
    echo 0 > "$fail_file"

    # Relay unreachable: look the hostname up again in case the IP changed.
    old=$($WG show "$ifc" endpoints | awk -v k="$pub" '$1 == k { print $2 }')
    if $WG set "$ifc" peer "$pub" endpoint "$endpoint"; then
        new=$($WG show "$ifc" endpoints | awk -v k="$pub" '$1 == k { print $2 }')
        if [ "$old" != "$new" ]; then
            log "$ifc: endpoint changed: $old -> $new"
        else
            log "$ifc: relay unreachable for 3 checks, endpoint still $old"
        fi
    else
        log "$ifc: relay unreachable and $endpoint did not resolve; keeping $old"
    fi
}

# Home link: relay wg0. Owns every VPN client range (10.10.<exit>.x).
check_link wg0 "7gEkjxLsR8mI0M9zo5GJX/tkQb1WQrsOK/0XVPBJDg4=" 10.10.0.6 \
    vpn.sigilos.st:51820 10.10.0.0/16 '10\.10\.0\.0/16' 10.10.0.0/16 10.10.0.6

# Argentina exit link: relay wg-x-ar. Carries the Exit AR clients.
check_link wg1 "xq6rR/H8yEL/uK8zin9URVsyuE1nwdlcPJXdIr6StSg=" 10.11.1.1 \
    vpn.sigilos.st:51821 10.10.1.0/24,10.11.1.1/32 '10\.10\.1\.0/24' 10.10.1.0/24 10.11.1.1
