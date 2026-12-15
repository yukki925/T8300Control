#!/system/bin/sh
STATE_DIR="/data/local/tmp/t8300_suite_ax"
DAEMON="$STATE_DIR/daemon.sh"
if [ -f "$DAEMON" ]; then
    sh "$DAEMON" stop >/dev/null 2>&1
    sh "$DAEMON" restore >/dev/null 2>&1
fi
rm -rf "$STATE_DIR" \
       "/data/local/tmp/t8300_opt_ax" \
       "/data/local/tmp/pulseboost_ax" \
       "/data/local/tmp/fastcharge_ax" \
       "/data/local/tmp/display_opt_ax" \
       "/data/local/tmp/dts_keepalive_ax" \
       "/data/local/tmp/netsplit_ax" 2>/dev/null
exit 0
