# Troubleshooting

Work from the bottom up: **DNS → proxy reachable → proxy reaches Alibaba → printer downloads.**
`./scripts/check.sh PROXY_IP` covers the first three.

## The check script fails at step 1 (DNS)

- The override isn't in place yet, or the DNS server is still serving a cached answer. Flush it or wait a few
  minutes. See [DNS override recipes](dns-override.md).
- The computer you're testing from uses a different DNS server than the printer. Common causes: a VPN, iCloud
  Private Relay, a browser or OS set to "secure DNS", or a manually set DNS server. Test from a computer that uses
  your router's normal settings.

## The check script fails at step 2 (proxy)

- **"No answer on port 80":** is the container running? `docker ps`, then `docker logs tina2s-proxy`. Check for a
  firewall on the proxy machine (for example `ufw allow 80/tcp`).
- **Answered, but not from Alibaba:** something else is answering on port 80 of that machine. See below.
- **Container keeps restarting:** run `docker logs tina2s-proxy`. A typo in `.env` is the usual reason.

## Already running a web server on port 80?

The printer always connects to port 80, so the proxy must be what answers there. Options:

- **You run Apache:** use [`proxy/apache/poloprint-proxy.conf`](https://github.com/Freddicus/tina2s-cloud-print-fix/blob/main/proxy/apache/poloprint-proxy.conf) instead of
  Docker. It only answers for the storage host name, so your existing sites are unaffected.
- **You run nginx:** copy the second `server { … }` block from
  [`proxy/nginx/templates/default.conf.template`](https://github.com/Freddicus/tina2s-cloud-print-fix/blob/main/proxy/nginx/templates/default.conf.template) into your config,
  filling in the three `${…}` values yourself. Add `server_names_hash_bucket_size 128;` to the `http` block if
  nginx complains about the name being too long.
- **A web UI (Pi-hole, AdGuard Home, a NAS) owns port 80:** move that UI to another port, or run the proxy on a
  different machine.

## Checks pass, but prints still hang at 0%

- **Watch the proxy log while you print:** `docker logs -f tina2s-proxy` (or
  `/var/log/apache2/poloprint-proxy.log`).
  - **Nothing appears:** the printer isn't using your DNS. Power-cycle the printer so it picks up DNS again; check
    that the router hands out your DNS server; check the printer's IP reservation.
  - **`403` from the printer's IP:** `PRINTER_IP` in `.env` doesn't match the printer's actual address. Fix it and
    run `docker compose up -d`.
  - **`502`/`504`:** the proxy can't reach Alibaba. Check the proxy machine's internet access and `UPSTREAM_DNS`.
  - **`200` but the printer still stalls:** lower the cap. Set `RATE_LIMIT=48k` (or even `24k`) and run
    `docker compose up -d`.
- **Phone app shows a size that looks wrong:** Poloprint's displayed sizes can be far off (one 7.9 MB file showed as
  50.4 MB). It doesn't matter.
- **The printer is already stuck:** power-cycle it before trying again.

## Something changed upstream

- **Poloprint moves downloads to HTTPS:** this fix stops working, because the printer would then check certificates.
  Hopefully a firmware fix would arrive with that change.
- **Poloprint uses a different host name:** the proxy log goes quiet. Find the new name (your DNS server's query log
  shows what the printer looks up), then add an override and a `server_name` for it.
- **Apache version only — Alibaba changes its DNS alias:** downloads return `502`. See the comments at the top of
  `poloprint-proxy.conf`.

## Undo everything

Remove the DNS override, then `docker compose down` (or `a2dissite poloprint-proxy` and reload Apache). The printer
goes back to downloading straight from Alibaba.
