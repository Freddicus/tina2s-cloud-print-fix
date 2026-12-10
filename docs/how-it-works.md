# How it works, and how the cause was found

*The behavior below was measured. The explanation of what happens inside the Wi-Fi board is a well-informed guess,
since the firmware isn't public.*

## A cloud print is three parties and two protocols

- **The Poloprint app and cloud** tell the printer *what* to print. That happens over **MQTT**, a lightweight
  messaging protocol, through `weedo.cloud`. The message is essentially "download this URL".
- **The printer fetches the file itself**, with a plain **HTTP GET** to Alibaba's object storage (OSS, their version
  of Amazon S3): `http://poloprintcloud-storage.oss-accelerate.aliyuncs.com/g/<id>/<name>.gcode`, with the
  user agent `ESP32 HTTP Client/1.0`.
- **The TF card** is where the printer writes the file before printing it.

```mermaid
flowchart LR
    phone["Poloprint app"] -->|"upload G-code"| cloud["Poloprint cloud"]
    cloud -->|"stores the file"| oss[("Alibaba OSS")]
    cloud -->|"MQTT: 'download /g/id/name.gcode'"| printer["Tina2S<br/>ESP32 Wi-Fi board"]
    printer -->|"HTTP GET (plain, no TLS)"| oss
    printer -->|"write"| card[("TF card")]
```

Two details make the fix possible:

| Detail | Why it matters |
|---|---|
| The download is **plain HTTP**, not HTTPS | The printer doesn't check certificates, so a server on your LAN can answer in Alibaba's place. With HTTPS this fix couldn't work. |
| The host is `oss-accelerate` | Alibaba's *global acceleration* network: edge servers near you, built for speed. That speed is the problem. |

## How the cause was found

The approach: for each claim, design a test that could prove it wrong.

```mermaid
flowchart TD
    A["Cloud print stuck at 'downloading 0%'"] --> B{"Printing from the<br/>TF card works?"}
    B -->|"yes"| C["Card and mainboard are fine:<br/>the problem is the download"]
    C --> D{"Wi-Fi signal OK?"}
    D -->|"yes: strong signal, no retries"| E["Radio link is fine"]
    E --> F{"File on OSS OK?"}
    F -->|"yes: a PC downloads it fully, fast"| G["Server is fine"]
    G --> H["Watch the network during a cloud print"]
    H --> I["Printer sends GET, OSS sends ~2.7 MB/s,<br/>printer stops answering pings and its own API"]
    I --> J{"Is it the speed?"}
    J --> K["Test 1: proxy the download, capped at 24 KB/s<br/>→ the 1.4 MB file completes"]
    J --> L["Test 2: upload to the printer's local API<br/>at rising speeds → fine, even uncapped"]
    K --> M["The Wi-Fi board's HTTP download client<br/>can't handle a fast sender"]
    L --> M
```

| Test | Result |
|---|---|
| Continuous `ping` to the printer during a cloud download | Replies stopped for 5–10 s at a time: the whole board stalled, not just the download |
| Router's Wi-Fi statistics | Strong signal (−52 dBm), zero transmit failures: not a Wi-Fi problem |
| `curl` of the same URL from a PC | `200 OK`, correct size, about 2.7 MB/s: not a server problem |
| Throttled proxy, 24 KB/s | 1.42 MB file downloaded in about a minute and started printing; printer stayed responsive |
| Throttled proxy, 160 KB/s | 7.9 MB file: the printer pulled about 60 KB/s on its own and finished in about 2 minutes |
| Uploads to the printer's local `/api/files/local` at 48, 96 … 768 KB/s, then uncapped | Every upload arrived byte-for-byte, with no dropped pings. Uncapped, the board settled at about 210 KB/s on its own |

That last result reframes the problem. It isn't "the printer can't handle data". It's "the printer can't handle
data **when it's the one downloading**". Same chip, same card, two code paths, and one of them copes.

## Why fast data breaks a small device

TCP has a built-in brake: the receiver keeps telling the sender how much buffer space it has left (the **receive
window**). When that hits zero, the sender waits. In theory a slow receiver can't be overwhelmed.

An ESP32 has roughly **320 KB of RAM** for everything: the Wi-Fi driver, the TCP/IP stack, the web server, MQTT and
the file being written. A likely failure chain:

1. The radio accepts packets as fast as the access point delivers them. Each one takes a buffer from a shared pool
   **before** TCP has looked at it.
2. A fast, distant sender already has many packets in flight when the window closes, and they keep arriving.
3. The download code drains the socket slowly, because it's writing to the card. The pool runs dry.
4. With no free buffers, the board can't even process ping replies or acknowledgements. That matches what was seen:
   pings dropped, the local API went dead, and once the board fell off Wi-Fi entirely.

When the printer is the *server* (local uploads), its code reads small chunks and writes each one straight to the
card, and the sender is on the same LAN, so it reacts to the window within a millisecond.

**Why throttling fixes it:** the proxy absorbs the fast stream (it has plenty of memory) and passes it on at a
controlled pace, so the printer never sees a burst. Once it isn't flooded, the board's own flow control works: with a
160 KB/s cap it settled at about 60 KB/s by itself. The cap only has to be below the speed where things go wrong.

## The two parts of the fix

**1. DNS override.** Before connecting, the printer asks your DNS server for the storage host's address. A local
record makes your DNS server answer with the proxy's address instead. The answer never leaves your network.

**2. Throttling reverse proxy.** A reverse proxy stands in for another server: it accepts the printer's request,
makes the same request to Alibaba, and relays the answer, rate-limited. Three details matter:

| Detail | Why |
|---|---|
| Keep the `Host:` header | OSS works out which storage bucket you want from the `Host:` header. The proxy must send the original name. |
| Don't look Alibaba up through your own DNS | Your DNS now says the storage name *is the proxy*. The Docker version asks public DNS servers; the Apache version connects to the next name in Alibaba's DNS chain instead. |
| Only serve the printer | The proxy refuses every other IP address, and it only answers for that one host name, so it can't be used as an open proxy. |

```mermaid
sequenceDiagram
    autonumber
    participant Cloud as Poloprint cloud
    participant Pr as Printer
    participant DNS as Your DNS
    participant Px as Proxy (your LAN)
    participant OSS as Alibaba OSS
    Cloud->>Pr: MQTT "download /g/{id}/{name}.gcode"
    Pr->>DNS: where is poloprintcloud-storage…?
    DNS-->>Pr: the proxy's address (local override)
    Pr->>Px: GET /g/{id}/{name}.gcode
    Px->>OSS: same request (public DNS, Host header kept)
    OSS-->>Px: 200, several MB/s
    loop until done
        Px-->>Pr: chunk, at most 160 KB/s
        Pr->>Pr: write to TF card
    end
    Pr->>Pr: start printing
```

## Glossary

| Term | Meaning |
|---|---|
| **DNS override** | A local record that makes your DNS server answer for a name itself, instead of asking the internet |
| **CNAME** | A DNS alias: one name pointing at another |
| **Reverse proxy** | A server that stands in for another server, fetching on the client's behalf |
| **TCP receive window** | Free buffer space a receiver advertises; the sender must not exceed it |
| **MQTT** | A lightweight publish/subscribe messaging protocol, common for IoT devices |
| **OSS** | Alibaba Object Storage Service: files served over HTTP by bucket and path |
| **ESP32** | An inexpensive Wi-Fi microcontroller, used as the Tina2S's network board |
