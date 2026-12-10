# DNS override recipes

The goal: when the printer asks "where is `poloprintcloud-storage.oss-accelerate.aliyuncs.com`?", your network
answers with the **proxy machine's** IP address instead of Alibaba's.

In every example below, `192.168.1.10` stands for your proxy machine. Use its real address.

After any change, give it a minute, then run `./scripts/check.sh 192.168.1.10` from a computer on the same network.
DNS answers get cached: if the check still shows Alibaba's address, flush the DNS server's cache (where there's a
button or command for it) or wait a few minutes.

## Pi-hole (v6)

Web UI: **Settings → Local DNS Records**. Add a record:

| Domain | IP |
|---|---|
| `poloprintcloud-storage.oss-accelerate.aliyuncs.com` | `192.168.1.10` |

Or from the command line, then flush the cache:

```bash
sudo pihole-FTL --config dns.hosts   # shows the current list; the next command REPLACES it, so include those too
sudo pihole-FTL --config dns.hosts '[ "192.168.1.10 poloprintcloud-storage.oss-accelerate.aliyuncs.com" ]'
pihole reloaddns
```

**Pi-hole v5:** Local DNS → DNS Records in the web UI, or add the line
`192.168.1.10 poloprintcloud-storage.oss-accelerate.aliyuncs.com` to `/etc/pihole/custom.list` and run
`pihole restartdns`.

## AdGuard Home

**Filters → DNS rewrites → Add DNS rewrite**:

- Domain: `poloprintcloud-storage.oss-accelerate.aliyuncs.com`
- Answer: `192.168.1.10`

## OpenWrt (dnsmasq)

LuCI: **Network → DHCP and DNS → Hostnames → Add**, hostname
`poloprintcloud-storage.oss-accelerate.aliyuncs.com`, IP `192.168.1.10`. Or over SSH:

```sh
uci add dhcp domain
uci set dhcp.@domain[-1].name='poloprintcloud-storage.oss-accelerate.aliyuncs.com'
uci set dhcp.@domain[-1].ip='192.168.1.10'
uci commit dhcp
/etc/init.d/dnsmasq restart
```

## Plain dnsmasq (also many custom router firmwares)

Add one line to the dnsmasq configuration and restart it:

```text
address=/poloprintcloud-storage.oss-accelerate.aliyuncs.com/192.168.1.10
```

On **Asuswrt-Merlin**, put that line in `/jffs/configs/dnsmasq.conf.add`, then `service restart_dnsmasq`.

## Unbound

```text
server:
    local-zone: "poloprintcloud-storage.oss-accelerate.aliyuncs.com." redirect
    local-data: "poloprintcloud-storage.oss-accelerate.aliyuncs.com. A 192.168.1.10"
```

## My router can't do this

Many stock routers have no custom DNS entries. Options, from easiest:

1. **Run Pi-hole or AdGuard Home on the same machine as the proxy**, and set your router's DHCP to hand out that
   machine as the DNS server. Both run fine on a Raspberry Pi, and both run in Docker. (With the Docker proxy, note
   that the proxy uses port 80, and so do the Pi-hole and AdGuard web interfaces by default: move one of them.)
2. **Point only the printer at your own DNS server**, if your router lets you set DNS per device. The rest of the
   network is unaffected.

## Things to know

- The override applies to **every device** that uses that DNS server. That's harmless: nothing else on a normal home
  network downloads from that host, and the proxy refuses anyone who isn't the printer.
- The proxy machine can use the overridden DNS server too. The Docker version looks Alibaba up through public DNS,
  and the Apache version connects to Alibaba's alias name (see the comments in
  [`poloprint-proxy.conf`](https://github.com/Freddicus/tina2s-cloud-print-fix/blob/main/proxy/apache/poloprint-proxy.conf)),
  so neither ends up fetching from itself.
