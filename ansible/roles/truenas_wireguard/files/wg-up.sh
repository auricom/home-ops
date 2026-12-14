#!/bin/bash
CONF=/home/truenas_admin/wg0.conf
LOG=/var/log/wg-up.log

# Post Init can fire before the pool is mounted
for _ in {1..60}; do
    [ -r "$CONF" ] && break
    sleep 2
done
[ -r "$CONF" ] || { echo "$(date) conf not found" >>"$LOG"; exit 1; }

/usr/bin/wg show wg0 >/dev/null 2>&1 && exit 0

for _ in {1..5}; do
    /usr/bin/wg-quick up "$CONF" >>"$LOG" 2>&1 && exit 0
    sleep 5
done
echo "$(date) wg-quick failed" >>"$LOG"
exit 1
