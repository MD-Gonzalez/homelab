# Relay (AWS Lightsail, 10.10.0.6)

The WireGuard hub every client and site connects to (`vpn.sigilos.st`).
Instance, static IP and firewall: `terraform/aws/lightsail.tf`. This folder
holds key-free copies of its WireGuard config — copy changes back by hand.

| file                  | lives at                         | apply with                               |
|-----------------------|----------------------------------|------------------------------------------|
| wg0.conf.example      | /etc/wireguard/wg0.conf          | `sudo systemctl restart wg-quick@wg0`    |
| wg-x-ar.conf.example  | /etc/wireguard/wg-x-ar.conf      | `sudo systemctl restart wg-quick@wg-x-ar`|

## VPN exits

| profile  | client range   | traffic         | exits from                         |
|----------|----------------|-----------------|------------------------------------|
| Home     | 10.10.0.0/24   | VPN + home LAN  | wherever the device is (split)     |
| Exit AR  | 10.10.1.0/24   | everything      | Buenos Aires router (`wg-x-ar`)    |
| Exit US  | 10.10.2.0/24   | everything      | this relay (Ohio)                  |
| Exit TX  | 10.10.3.0/24   | reserved        | Texas box, when it exists          |
| Exit JP  | 10.10.4.0/24   | reserved        | Japan box, when it exists          |

How it works:

- A device uses the same key in every profile; each profile only changes its
  address and `AllowedIPs` (`0.0.0.0/0, ::/0` for exits). The relay's peer
  entry lists the device's address in every range.
- The relay sends traffic by **source range**: `ip rule from 10.10.1.0/24
  lookup 101`, and table 101's default route points at `wg-x-ar`. Exit US
  needs no rule: the main table already masquerades out of `ens5`.
- Each site exit is its **own WireGuard interface** (`wg-x-<site>`, UDP
  51821-51829), because only one peer per interface can own `0.0.0.0/0`.
  The site's router dials it like it dials `wg0` and NATs that range out.
- Kill switch: table 101 also holds `unreachable default metric 4096`, so if
  the exit link is down, Exit AR traffic is dropped rather than leaving from
  the relay.
- Both exits put traffic through the relay twice (in + out), which counts
  double against the Lightsail transfer allowance; Exit US counts once.

Adding an exit site (e.g. Texas, range 10.10.3.0/24, port 51822, table 103):
`wg-x-tx.conf` here (copy of `wg-x-ar` with `.3`/51822/103), a rule
`from 10.10.3.0/24 lookup 103` plus its unreachable route in `wg0.conf`, the
devices' `10.10.3.x` addresses on their peers, and a `wg1`-style link on that
site's router that NATs `10.10.3.0/24`.
