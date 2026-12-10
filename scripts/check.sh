#!/bin/sh
# Check the Tina2S cloud-print fix from any Linux/Mac computer on the same network as the printer.
#   ./scripts/check.sh PROXY_IP
# 1. Your network's DNS sends the storage host name to the proxy.
# 2. The proxy answers for that name and can reach Alibaba (Docker/nginx version only).
HOST=poloprintcloud-storage.oss-accelerate.aliyuncs.com
PROXY=$1
[ -n "$PROXY" ] || { echo "usage: $0 PROXY_IP   (the IP of the machine running the proxy)"; exit 2; }
fail=0

echo "1. DNS: what does this network say $HOST is?"
if command -v dig >/dev/null 2>&1; then
  got=$(dig +short "$HOST" | tail -1)
else
  got=$(nslookup "$HOST" 2>/dev/null | awk '/^Address/ {a=$NF} END {print a}')
fi
if [ "$got" = "$PROXY" ]; then
  echo "   OK: $got"
else
  echo "   PROBLEM: got '${got:-nothing}', expected $PROXY. Check the DNS override, and that this computer"
  echo "   uses the same DNS server as the printer. Some resolvers cache old answers: flush or wait a few minutes."
  fail=1
fi

echo "2. Proxy: does $PROXY answer for $HOST and reach Alibaba?"
hdrs=$(curl -s -m 20 -D - -o /dev/null -H "Host: $HOST" "http://$PROXY/__tina2s_proxy_check")
if echo "$hdrs" | grep -qi '^x-tina2s-proxy: ok' && echo "$hdrs" | grep -qi '^x-oss-request-id'; then
  echo "   OK: the proxy reached Alibaba's storage service"
elif echo "$hdrs" | grep -qi '^x-oss-request-id'; then
  echo "   OK: Alibaba answered through $PROXY (looks like the Apache version)"
elif [ -z "$hdrs" ]; then
  echo "   PROBLEM: no answer on http://$PROXY/ (port 80). Is the proxy running? Firewall?"
  fail=1
else
  echo "   PROBLEM: $PROXY answered, but not from Alibaba:"
  echo "$hdrs" | sed -n '1p;/^[Ss]erver:/p' | sed 's/^/     /'
  echo "   With the Apache version this is expected from any computer except the printer (403)."
  fail=1
fi

[ $fail = 0 ] && echo "All good. Send a print from the Poloprint app." || echo "See docs/troubleshooting.md"
exit $fail
