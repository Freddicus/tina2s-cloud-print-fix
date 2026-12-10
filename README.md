# Tina2S stuck at "downloading 0%"? It isn't your SD card.

You send a print from the **Poloprint** app to a **WEEDO / Entina Tina2S**. It shows up on the printer, then sits at
**"downloading 0%"** forever. Sometimes the printer locks up so badly that it drops off Wi-Fi until you power-cycle
it. Printing from the TF card still works fine.

The usual advice is to reformat the TF card or fix your Wi-Fi. In my case neither was the problem, and other owners
have reported the same symptom with no fix. This page explains what's actually going on and gives you a fix that
works today, without waiting for a firmware update.

> **Not affiliated with WEEDO, Entina or Poloprint.** This is one owner's write-up, shared in case it helps.
> Tested on a Tina2S with Wi-Fi board firmware 1.4.3 and mainboard firmware 1.5.0 (December 2026).

## The short version

- For a cloud print, the printer downloads your G-code **itself**, over plain HTTP, from Alibaba's cloud storage
  (`poloprintcloud-storage.oss-accelerate.aliyuncs.com`).
- That server is an *accelerated* endpoint. It sends the file at several megabytes per second.
- The printer's small ESP32 Wi-Fi board can't keep up while it's the one downloading. It runs out of memory for
  network buffers, stops responding (even to pings), and the download never gets past 0%.
- **Slow the download down and it works.** Capped at 160 KB/s, the same prints download completely and start on
  their own. A 7.9 MB file takes about 2 minutes.

## The fix, in one picture

```mermaid
sequenceDiagram
    participant Printer as Tina2S
    participant DNS as Your DNS
    participant Proxy as Proxy on your LAN
    participant OSS as Alibaba storage
    Note over Printer: Poloprint says "download this file"
    Printer->>DNS: Where is the storage server?
    DNS-->>Printer: At the proxy (192.168.1.10)
    Printer->>Proxy: GET the file
    Proxy->>OSS: Same request
    OSS-->>Proxy: File, at full speed
    Proxy-->>Printer: File, at 160 KB/s or less
    Note over Printer: Download completes, print starts
```

You need two things on your home network:

1. **A throttling proxy:** a tiny web server that fetches the file for the printer and passes it on slowly. Any
   always-on Linux box works: a Raspberry Pi, a NAS that runs Docker, a home server.
2. **A DNS override:** tell your network that the storage server's name lives at that proxy. This needs a DNS
   server you control: Pi-hole, AdGuard Home, OpenWrt, or a router that supports custom DNS entries.

Only the printer's G-code downloads go through the proxy. Everything else, including the rest of Poloprint, works
exactly as before.

## Set it up

### 1. Give the printer a fixed IP address

In your router, add a DHCP reservation for the printer, so it always gets the same address (for example
`192.168.1.50`). The proxy only serves that address.

### 2. Run the proxy

**With Docker** (recommended). On the machine that will run the proxy:

```bash
git clone https://github.com/Freddicus/tina2s-cloud-print-fix.git
cd tina2s-cloud-print-fix/proxy/nginx
cp .env.example .env
nano .env            # set PRINTER_IP to your printer's address
docker compose up -d
```

The proxy must listen on **port 80** of that machine: the printer always connects to port 80. If something else
already uses port 80 there, see [Already running a web server?](docs/troubleshooting.md#already-running-a-web-server-on-port-80).

**With Apache instead of Docker:** use [`proxy/apache/poloprint-proxy.conf`](https://github.com/Freddicus/tina2s-cloud-print-fix/blob/main/proxy/apache/poloprint-proxy.conf);
the instructions are at the top of the file.

### 3. Add the DNS override

Point this name at the proxy machine's IP address (for example `192.168.1.10`):

```text
poloprintcloud-storage.oss-accelerate.aliyuncs.com
```

Step-by-step for [Pi-hole, AdGuard Home, OpenWrt/dnsmasq and others](docs/dns-override.md).

### 4. Check it

From any Linux or Mac computer on the same network:

```bash
./scripts/check.sh 192.168.1.10
```

It checks that the name resolves to your proxy and that the proxy reaches Alibaba. Then send a print from the
Poloprint app. The printer should show the download progressing and start printing when it finishes.

## Questions

**Does this send my files anywhere new?** No. The proxy fetches the same file from the same Alibaba server the
printer would have used. It only changes how fast the printer receives it.

**Is this safe?** The proxy answers only to your printer's IP address and only for that one host name. It isn't an
open proxy. The override works because the printer downloads over plain HTTP, so nothing is decrypted or tampered
with.

**What happens if the proxy is down?** Cloud downloads fail quickly instead of hanging the printer. Remove the DNS
override to go back to how things were.

**Will a firmware update make this unnecessary?** Hopefully. The bug is in the Wi-Fi board's download client. Until
it's fixed, throttling works around it.

**Can I print without the cloud at all?** Yes. The printer accepts uploads on its own local web API, and that path
works fine at any speed. That's a different project, though; this page is about making cloud prints from the app
work.

## More detail

- [How it works, and how the cause was found](docs/how-it-works.md)
- [DNS override recipes](docs/dns-override.md)
- [Troubleshooting](docs/troubleshooting.md)

## License

Code and configuration: [MIT](https://github.com/Freddicus/tina2s-cloud-print-fix/blob/main/LICENSE). Text: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
Corrections and recipes for other setups are welcome as issues or pull requests.
