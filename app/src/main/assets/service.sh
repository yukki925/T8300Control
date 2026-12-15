#!/system/bin/sh
STATE_DIR="/data/local/tmp/t8300_suite_ax"
DAEMON="$STATE_DIR/daemon.sh"
MODDIR="${0%/*}"

mkdir -p "$STATE_DIR" 2>/dev/null
if [ -f "$MODDIR/daemon.sh" ]; then
    cp "$MODDIR/daemon.sh" "$DAEMON.new" && chmod 755 "$DAEMON.new" && mv -f "$DAEMON.new" "$DAEMON"
    [ -f "$STATE_DIR/config.conf" ] || cp "$MODDIR/config.conf" "$STATE_DIR/config.conf" 2>/dev/null
    [ -f "$STATE_DIR/games.list" ] || : > "$STATE_DIR/games.list"
fi

# PID file & lock bertahan setelah reboot sementara PID bisa dipakai proses lain -> buang.
rm -f "$STATE_DIR/daemon.pid" "$STATE_DIR/trim.lock" 2>/dev/null

[ -f "$DAEMON" ] || exit 0
# Hanya jalan otomatis jika terakhir kali dalam keadaan Aktif (Pulihkan = tetap standar setelah reboot).
[ -f "$STATE_DIR/suite_active" ] || exit 0
[ -f "$STATE_DIR/disabled" ] && exit 0

# Flag status sementara tidak berlaku setelah reboot.
rm -f "$STATE_DIR/charge_active" "$STATE_DIR/game_active" "$STATE_DIR/thermal_hot" 2>/dev/null

WB=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$WB" -lt 45 ]; do
    sleep 2
    WB=$((WB + 1))
done
sleep 5

sh "$DAEMON" apply >/dev/null 2>&1
sh "$DAEMON" start >/dev/null 2>&1
exit 0
