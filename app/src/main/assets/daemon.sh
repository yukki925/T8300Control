#!/system/bin/sh
# T8300 Control v3.2 - non-root (shell uid 2000) untuk AxManager
# Target: ZTE Blade A76 5G (Unisoc T8300). POSIX sh, tanpa awk.
# Alur tiap setelan: snapshot nilai asli -> terapkan -> read-back -> pulihkan.
DAEMON_VER=322
STATE_DIR="${T8300_STATE_DIR:-/data/local/tmp/t8300_suite_ax}"
CONF_FILE="$STATE_DIR/config.conf"
GAMES_FILE="$STATE_DIR/games.list"
SNAP_FILE="$STATE_DIR/snapshot.env"
TOUCH_CAM="$STATE_DIR/touched.cam"
TOUCH_DTS="$STATE_DIR/touched.dts"
ACTIVE_FLAG="$STATE_DIR/suite_active"
CHARGE_FLAG="$STATE_DIR/charge_active"
GAME_FLAG="$STATE_DIR/game_active"
HOT_FLAG="$STATE_DIR/thermal_hot"
DNS_FLAG="$STATE_DIR/dns_set"
OFF_FLAG="$STATE_DIR/disabled"
PID_FILE="$STATE_DIR/daemon.pid"
LOG_FILE="$STATE_DIR/suite.log"
UI_XML="$STATE_DIR/ui.xml"
MAXHZ_FILE="$STATE_DIR/maxhz"
TRIM_LOCK="$STATE_DIR/trim.lock"
SELF="$STATE_DIR/daemon.sh"
[ -f "$SELF" ] || SELF="$0"
APP="T8300 Control"
CR=$(printf '\r')
NL='
'

mkdir -p "$STATE_DIR" 2>/dev/null
[ -f "$GAMES_FILE" ] || : > "$GAMES_FILE"

# ---------- Default konfigurasi ----------
PROFILE="balanced"
RAM_TWEAK="1"
CPU_TWEAK="1"
GPU_TWEAK="1"
CAM_TWEAK="1"
THERMAL_GUARD="1"
THERMAL_OVERRIDE="0"
MAX_SAFE_TEMP="45"
AUTO_ON_PLUG="1"
KILL_BG_CHARGE="1"
HZ_60_CHARGE="1"
GAME_AUTO="1"
GAME_PROFILE="extreme"
GAME_DOWNSCALE="0.8"
GAME_FPS="90"
DISP_PRESET="stock"
HZ_MODE="auto"
DTS_AUTO="1"
EMMC_OPT="1"
NET_AUTO="1"
NET_OFFLOAD="1"
NET_CAPTIVE_OFF="0"
NET_DNS="keep"
NET_DNS_HOST=""

# ---------- Util dasar ----------
show_toast() {
    cmd notification post -t "$APP" "t8300_control" "$1" >/dev/null 2>&1
}

log_msg() {
    echo "[$(date '+%m-%d %H:%M:%S' 2>/dev/null)] $1" >> "$LOG_FILE" 2>/dev/null
    LN=$(( $(wc -l < "$LOG_FILE" 2>/dev/null) + 0 ))
    if [ "$LN" -gt 320 ]; then
        tail -n 200 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv -f "$LOG_FILE.tmp" "$LOG_FILE"
    fi
}

isb() { case "$1" in 0|1) return 0 ;; esac; return 1; }

# PID $1 masih proses daemon.sh? (PID file bertahan setelah reboot, PID bisa dipakai ulang)
pid_is_self() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$1" 2>/dev/null || return 1
    [ -r "/proc/$1/cmdline" ] || return 0
    tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null | grep -q 'daemon.sh'
}

# Jalankan sub-perintah daemon.sh di latar, lepas dari sesi exec (setsid) agar tidak ikut mati.
bg_run() {
    if command -v setsid >/dev/null 2>&1; then
        setsid nohup sh "$SELF" "$1" >/dev/null 2>&1 < /dev/null &
    else
        nohup sh "$SELF" "$1" >/dev/null 2>&1 < /dev/null &
    fi
}

valid_host() {
    case "$1" in
        ''|*[!A-Za-z0-9.-]*|.*|-*|*.|*..*|*-.*|*.-*) return 1 ;;
        *.*) [ "${#1}" -le 253 ] && return 0 ;;
    esac
    return 1
}

# normalisasi angka desimal: 0.50 -> 0.5, 1.0 -> 1, 0.0 -> 0
norm() {
    case "$1" in
        *.*) NV="${1%"${1##*[!0]}"}"; NV="${NV%.}" ;;
        *) NV="$1" ;;
    esac
    printf '%s' "$NV"
}
same() {
    [ "$1" = "$2" ] && return 0
    [ "$(norm "$1")" = "$(norm "$2")" ]
}

load_config() {
    [ -f "$CONF_FILE" ] || return 0
    while IFS='=' read -r K V || [ -n "$K" ]; do
        V="${V%"$CR"}"
        case "$K" in
            PROFILE) case "$V" in balanced|performance|extreme|battery) PROFILE="$V" ;; esac ;;
            RAM_TWEAK) isb "$V" && RAM_TWEAK="$V" ;;
            CPU_TWEAK) isb "$V" && CPU_TWEAK="$V" ;;
            GPU_TWEAK) isb "$V" && GPU_TWEAK="$V" ;;
            CAM_TWEAK) isb "$V" && CAM_TWEAK="$V" ;;
            THERMAL_GUARD) isb "$V" && THERMAL_GUARD="$V" ;;
            THERMAL_OVERRIDE) isb "$V" && THERMAL_OVERRIDE="$V" ;;
            MAX_SAFE_TEMP) case "$V" in ''|*[!0-9]*) ;; *) [ "$V" -ge 38 ] && [ "$V" -le 50 ] && MAX_SAFE_TEMP="$V" ;; esac ;;
            AUTO_ON_PLUG) isb "$V" && AUTO_ON_PLUG="$V" ;;
            KILL_BG_CHARGE) isb "$V" && KILL_BG_CHARGE="$V" ;;
            HZ_60_CHARGE) isb "$V" && HZ_60_CHARGE="$V" ;;
            GAME_AUTO) isb "$V" && GAME_AUTO="$V" ;;
            GAME_PROFILE) case "$V" in balanced|extreme|battery) GAME_PROFILE="$V" ;; esac ;;
            GAME_DOWNSCALE) case "$V" in 1.0|0.9|0.8|0.7|0.6|0.5) GAME_DOWNSCALE="$V" ;; esac ;;
            GAME_FPS) case "$V" in 30|45|60|90|120) GAME_FPS="$V" ;; esac ;;
            DISP_PRESET) case "$V" in stock|crisp|balanced|perf) DISP_PRESET="$V" ;; esac ;;
            HZ_MODE) case "$V" in auto|max|60|90|120) HZ_MODE="$V" ;; esac ;;
            DTS_AUTO) isb "$V" && DTS_AUTO="$V" ;;
            EMMC_OPT) isb "$V" && EMMC_OPT="$V" ;;
            NET_AUTO) isb "$V" && NET_AUTO="$V" ;;
            NET_OFFLOAD) isb "$V" && NET_OFFLOAD="$V" ;;
            NET_CAPTIVE_OFF) isb "$V" && NET_CAPTIVE_OFF="$V" ;;
            NET_DNS) case "$V" in keep|off|cloudflare|google|quad9|adguard|hitoha|tiar|custom) NET_DNS="$V" ;; esac ;;
            NET_DNS_HOST) valid_host "$V" && NET_DNS_HOST="$V" ;;
        esac
    done < "$CONF_FILE"
    return 0
}

set_cfg() {
    KEY="$1"; VAL="$2"
    case "$KEY" in
        PROFILE|RAM_TWEAK|CPU_TWEAK|GPU_TWEAK|CAM_TWEAK|THERMAL_GUARD|THERMAL_OVERRIDE|MAX_SAFE_TEMP|AUTO_ON_PLUG|KILL_BG_CHARGE|HZ_60_CHARGE|GAME_AUTO|GAME_PROFILE|GAME_DOWNSCALE|GAME_FPS|DISP_PRESET|HZ_MODE|DTS_AUTO|EMMC_OPT|NET_AUTO|NET_OFFLOAD|NET_CAPTIVE_OFF|NET_DNS|NET_DNS_HOST) ;;
        *) echo "ERR kunci tidak dikenal: $KEY"; return 1 ;;
    esac
    case "$VAL" in ''|*[!A-Za-z0-9._-]*) echo "ERR nilai tidak valid"; return 1 ;; esac
    if [ "$KEY" = "NET_DNS_HOST" ] && ! valid_host "$VAL"; then echo "ERR host tidak valid"; return 1; fi
    [ -f "$CONF_FILE" ] || : > "$CONF_FILE"
    TMPF="$CONF_FILE.$$"
    grep -v "^$KEY=" "$CONF_FILE" > "$TMPF" 2>/dev/null
    echo "$KEY=$VAL" >> "$TMPF"
    mv -f "$TMPF" "$CONF_FILE"
    echo "OK $KEY=$VAL"
}

# ---------- Baca / tulis setelan + read-back ----------
get_setting() {
    GV=$(settings get "$1" "$2" 2>/dev/null)
    GV="${GV%%"$NL"*}"; GV="${GV%"$CR"}"
    [ -z "$GV" ] && GV="null"
    printf '%s' "$GV"
}

dc_get() {
    DV=$(cmd device_config get "$1" "$2" 2>/dev/null)
    DV="${DV%%"$NL"*}"; DV="${DV%"$CR"}"
    [ -z "$DV" ] && DV="null"
    printf '%s' "$DV"
}

put_s() {
    settings put "$1" "$2" "$3" >/dev/null 2>&1
    RB=$(get_setting "$1" "$2")
    same "$3" "$RB" || log_msg "READBACK BEDA $1/$2: set=$3 baca=$RB"
}

put_dc() {
    cmd device_config put "$1" "$2" "$3" >/dev/null 2>&1
    RB=$(dc_get "$1" "$2")
    same "$3" "$RB" || log_msg "READBACK BEDA dc $1/$2: set=$3 baca=$RB"
}

restore_setting() {
    if [ -z "$3" ] || [ "$3" = "null" ]; then
        settings delete "$1" "$2" >/dev/null 2>&1
    else
        settings put "$1" "$2" "$3" >/dev/null 2>&1
    fi
}

restore_dc() {
    if [ -z "$3" ] || [ "$3" = "null" ]; then
        cmd device_config delete "$1" "$2" >/dev/null 2>&1
    else
        cmd device_config put "$1" "$2" "$3" >/dev/null 2>&1
    fi
}

# ---------- Snapshot ----------
snap_has() { grep -q "^$1=" "$SNAP_FILE" 2>/dev/null; }
snap_get() { sed -n "s/^$1=//p" "$SNAP_FILE" 2>/dev/null | head -n 1 | tr -d '\r'; }
rs()  { snap_has "$3" && restore_setting "$1" "$2" "$(snap_get "$3")"; return 0; }
rdc() { snap_has "$3" && restore_dc "$1" "$2" "$(snap_get "$3")"; return 0; }

phys_size() { wm size 2>/dev/null | sed -n 's/^Physical size: *//p' | head -n 1 | tr -d '\r'; }
phys_dpi()  { wm density 2>/dev/null | sed -n 's/^Physical density: *//p' | head -n 1 | tr -d '\r'; }
ovr_size()  { wm size 2>/dev/null | sed -n 's/^Override size: *//p' | head -n 1 | tr -d '\r'; }
ovr_dpi()   { wm density 2>/dev/null | sed -n 's/^Override density: *//p' | head -n 1 | tr -d '\r'; }
cur_size()  { S=$(ovr_size); [ -n "$S" ] && echo "$S" || phys_size; }
cur_dpi()   { D=$(ovr_dpi); [ -n "$D" ] && echo "$D" || phys_dpi; }

# Snapshot lama (v3.2.0 ke bawah) belum punya ORIG_LONG_PRESS / ORIG_GAME_DRV -> lengkapi.
# Nilai yang ternyata ditulis modul sendiri dicatat sebagai "null" (bawaan sistem).
snap_topup() {
    if ! snap_has ORIG_LONG_PRESS; then
        TV=$(get_setting secure long_press_timeout)
        case "$TV" in 250|300) TV="null" ;; esac
        echo "ORIG_LONG_PRESS=$TV" >> "$SNAP_FILE"
    fi
    if ! snap_has ORIG_GAME_DRV; then
        TV=$(get_setting global updatable_driver_production_opt_in_apps)
        if [ -s "$GAMES_FILE" ] && [ "$TV" = "$(tr '\n' ',' < "$GAMES_FILE" | sed 's/,$//')" ]; then TV="null"; fi
        echo "ORIG_GAME_DRV=$TV" >> "$SNAP_FILE"
    fi
}

save_snapshot() {
    if [ -f "$SNAP_FILE" ]; then snap_topup; return 0; fi
    RBG=$(cmd netpolicy get restrict-background 2>/dev/null | head -n 1 | tr -d '\r')
    RBG="${RBG##* }"
    {
        echo "SNAP_VER=3"
        echo "ORIG_MAX_CACHED=$(dc_get activity_manager max_cached_processes)"
        echo "ORIG_FREEZER=$(dc_get activity_manager_native_boot use_freezer)"
        echo "ORIG_WIN_ANIM=$(get_setting global window_animation_scale)"
        echo "ORIG_TRANS_ANIM=$(get_setting global transition_animation_scale)"
        echo "ORIG_DUR_ANIM=$(get_setting global animator_duration_scale)"
        echo "ORIG_LOW_POWER=$(get_setting global low_power)"
        echo "ORIG_HWUI_HINT=$(dc_get hwui use_hint_manager)"
        echo "ORIG_BLUR=$(get_setting global disable_window_blurs)"
        echo "ORIG_MIN_HZ=$(get_setting system min_refresh_rate)"
        echo "ORIG_PEAK_HZ=$(get_setting system peak_refresh_rate)"
        echo "ORIG_MOB_ALWAYS=$(get_setting global mobile_data_always_on)"
        echo "ORIG_WIFI_SCAN=$(get_setting global wifi_scan_always_enabled)"
        echo "ORIG_TETHER_OFF=$(get_setting global tether_offload_disabled)"
        echo "ORIG_CAPTIVE=$(get_setting global captive_portal_mode)"
        echo "ORIG_DNS_MODE=$(get_setting global private_dns_mode)"
        echo "ORIG_DNS_SPEC=$(get_setting global private_dns_specifier)"
        echo "ORIG_RESTRICT_BG=${RBG:-disabled}"
        echo "ORIG_WM_SIZE=$(ovr_size)"
        echo "ORIG_WM_DPI=$(ovr_dpi)"
        echo "ORIG_LONG_PRESS=$(get_setting secure long_press_timeout)"
        echo "ORIG_GAME_DRV=$(get_setting global updatable_driver_production_opt_in_apps)"
    } > "$SNAP_FILE"
    log_msg "Snapshot setelan asli tersimpan."
}

# ---------- Baterai (tanpa awk) ----------
read_batt() {
    AC_PWR=false; USB_PWR=false; WL_PWR=false; MAX_CUR=""
    BATT_LVL=0; BATT_STAT=0; BATT_VOLT=0; BATT_TEMP_RAW=""
    BD=$(dumpsys battery 2>/dev/null)
    while IFS= read -r L; do
        L="${L%"$CR"}"
        L="${L#"${L%%[! ]*}"}"
        case "$L" in
            "AC powered: "*) AC_PWR="${L#*: }" ;;
            "USB powered: "*) USB_PWR="${L#*: }" ;;
            "Wireless powered: "*) WL_PWR="${L#*: }" ;;
            "Max charging current: "*) MAX_CUR="${L#*: }" ;;
            "level: "*) BATT_LVL="${L#*: }" ;;
            "status: "*) BATT_STAT="${L#*: }" ;;
            "voltage: "*) BATT_VOLT="${L#*: }" ;;
            "temperature: "*) BATT_TEMP_RAW="${L#*: }" ;;
        esac
    done <<EOF
$BD
EOF

    PLUGGED=0
    if [ "$AC_PWR" = "true" ] || [ "$USB_PWR" = "true" ] || [ "$WL_PWR" = "true" ] || [ "$BATT_STAT" = "2" ]; then PLUGGED=1; fi
    if [ "$AC_PWR" = "true" ]; then PWR_SRC="AC"
    elif [ "$USB_PWR" = "true" ]; then PWR_SRC="USB"
    elif [ "$WL_PWR" = "true" ]; then PWR_SRC="Wireless"
    else PWR_SRC="Baterai"; fi

    case "$BATT_TEMP_RAW" in
        ''|*[!0-9]*) BATT_TEMP_C=0; BATT_TEMP_STR="N/A" ;;
        *) BATT_TEMP_C=$((BATT_TEMP_RAW / 10)); BATT_TEMP_STR="$((BATT_TEMP_RAW / 10)).$((BATT_TEMP_RAW % 10)) C" ;;
    esac

    case "$BATT_VOLT" in
        ''|0|*[!0-9]*)
            VOLT_NOW=""
            [ -r /sys/class/power_supply/battery/voltage_now ] && read -r VOLT_NOW < /sys/class/power_supply/battery/voltage_now 2>/dev/null
            case "$VOLT_NOW" in
                ''|0|*[!0-9]*) VOLT_STR="N/A" ;;
                *) [ "$VOLT_NOW" -gt 10000 ] && VOLT_STR="$((VOLT_NOW / 1000)) mV" || VOLT_STR="${VOLT_NOW} mV" ;;
            esac ;;
        *) [ "$BATT_VOLT" -gt 10000 ] && VOLT_STR="$((BATT_VOLT / 1000)) mV" || VOLT_STR="${BATT_VOLT} mV" ;;
    esac

    CUR_NOW=""
    [ -r /sys/class/power_supply/battery/current_now ] && read -r CUR_NOW < /sys/class/power_supply/battery/current_now 2>/dev/null
    CUR_NOW="${CUR_NOW#-}"
    case "$CUR_NOW" in
        ''|0|*[!0-9]*)
            case "$MAX_CUR" in
                ''|0|*[!0-9]*) CUR_MA="N/A" ;;
                *) CUR_MA="$((MAX_CUR / 1000)) mA" ;;
            esac ;;
        *) [ "$CUR_NOW" -gt 10000 ] && CUR_MA="$((CUR_NOW / 1000)) mA" || CUR_MA="${CUR_NOW} mA" ;;
    esac
}

# ---------- Profil ----------
set_profile_vals() {
    case "$PROFILE" in
        performance) MAX_C=10; ANIM=0.25; BLUR=1; FPERF=1 ;;
        extreme)     MAX_C=8;  ANIM=0.0;  BLUR=1; FPERF=1 ;;
        battery)     MAX_C=16; ANIM=1.0;  BLUR=0; FPERF=0 ;;
        *)           MAX_C=12; ANIM=0.5;  BLUR=1; FPERF=0 ;;
    esac
}

# ---------- Performa tetap + override termal (satu arbiter) ----------
# Catatan: fixed-performance bergantung pada Power HAL (tanpa read-back, naik panas).
# override-status hanya mengubah status termal yang dilihat framework/aplikasi,
# tidak mengubah throttling kernel/SoC.
apply_perf_state() {
    set_profile_vals
    WANT_FIX=0; WANT_OVR=0
    if [ "$CPU_TWEAK" = "1" ] && [ "$FPERF" = "1" ] && [ ! -f "$CHARGE_FLAG" ] && [ ! -f "$HOT_FLAG" ]; then WANT_FIX=1; fi
    if [ "$THERMAL_GUARD" = "1" ] && [ "$THERMAL_OVERRIDE" = "1" ] && [ ! -f "$HOT_FLAG" ]; then WANT_OVR=1; fi
    if [ "$WANT_FIX" = "1" ]; then
        cmd power set-fixed-performance-mode-enabled true >/dev/null 2>&1
    else
        cmd power set-fixed-performance-mode-enabled false >/dev/null 2>&1
    fi
    if [ "$WANT_OVR" = "1" ]; then
        cmd thermalservice override-status 0 >/dev/null 2>&1
    else
        cmd thermalservice reset >/dev/null 2>&1
    fi
}

thermal_tick() {
    [ "$THERMAL_GUARD" = "1" ] || return 0
    [ "$BATT_TEMP_C" -gt 0 ] || return 0
    if [ ! -f "$HOT_FLAG" ] && [ "$BATT_TEMP_C" -ge "$MAX_SAFE_TEMP" ]; then
        : > "$HOT_FLAG"
        apply_perf_state
        log_msg "PROTEKSI SUHU: ${BATT_TEMP_STR} >= ${MAX_SAFE_TEMP}C -> performa tetap & override dilepas"
        show_toast "Suhu ${BATT_TEMP_STR}: beban performa dilepas"
    elif [ -f "$HOT_FLAG" ] && [ "$BATT_TEMP_C" -le $((MAX_SAFE_TEMP - 3)) ]; then
        rm -f "$HOT_FLAG"
        apply_perf_state
        log_msg "Suhu turun (${BATT_TEMP_STR}) -> pengaturan performa dikembalikan"
    fi
}

# ---------- Refresh rate (satu arbiter) ----------
detect_max_hz() {
    if [ -s "$MAXHZ_FILE" ]; then cat "$MAXHZ_FILE"; return 0; fi
    HZ=""
    for T in $(dumpsys display 2>/dev/null | grep -E 'Display\.Mode|supportedModes|fps=' | grep -oE 'fps=[0-9]+' | cut -d= -f2); do
        [ "$T" -ge 60 ] && [ "$T" -le 165 ] && { [ -z "$HZ" ] || [ "$T" -gt "$HZ" ]; } && HZ="$T"
    done
    case "$HZ" in ''|*[!0-9]*) HZ=60 ;; esac
    echo "$HZ" > "$MAXHZ_FILE" 2>/dev/null
    echo "$HZ"
}

apply_hz() {
    MODE="${1:-$HZ_MODE}"
    if [ -f "$CHARGE_FLAG" ] && [ "$HZ_60_CHARGE" = "1" ] && [ ! -f "$GAME_FLAG" ]; then
        put_s system min_refresh_rate 60
        put_s system peak_refresh_rate 60
        return 0
    fi
    case "$MODE" in
        max)
            MHZ=$(detect_max_hz)
            put_s system min_refresh_rate "$MHZ"
            put_s system peak_refresh_rate "$MHZ"
            ;;
        60|90|120)
            put_s system min_refresh_rate "$MODE"
            put_s system peak_refresh_rate "$MODE"
            ;;
        *)
            if snap_has ORIG_MIN_HZ; then
                restore_setting system min_refresh_rate "$(snap_get ORIG_MIN_HZ)"
                restore_setting system peak_refresh_rate "$(snap_get ORIG_PEAK_HZ)"
            else
                settings delete system min_refresh_rate >/dev/null 2>&1
                settings delete system peak_refresh_rate >/dev/null 2>&1
            fi
            ;;
    esac
}

exp_hz() {
    if [ -f "$CHARGE_FLAG" ] && [ "$HZ_60_CHARGE" = "1" ] && [ ! -f "$GAME_FLAG" ]; then echo 60; return 0; fi
    case "$HZ_MODE" in
        max) detect_max_hz ;;
        60|90|120) echo "$HZ_MODE" ;;
        *) echo "-" ;;
    esac
}

# ---------- Engine: RAM ----------
apply_ram() {
    set_profile_vals
    put_dc activity_manager max_cached_processes "$MAX_C"
    put_dc activity_manager_native_boot use_freezer true
}
revert_ram() {
    rdc activity_manager max_cached_processes ORIG_MAX_CACHED
    rdc activity_manager_native_boot use_freezer ORIG_FREEZER
}

# ---------- Engine: CPU / respons ----------
apply_cpu() {
    set_profile_vals
    put_s global low_power 0
    put_s global window_animation_scale "$ANIM"
    put_s global transition_animation_scale "$ANIM"
    put_s global animator_duration_scale "$ANIM"
    put_dc hwui use_hint_manager true
    case "$PROFILE" in performance|extreme) put_s secure long_press_timeout 250 ;; balanced) put_s secure long_press_timeout 300 ;; *) rs secure long_press_timeout ORIG_LONG_PRESS ;; esac
}
revert_cpu() {
    rs global low_power ORIG_LOW_POWER
    rs global window_animation_scale ORIG_WIN_ANIM
    rs global transition_animation_scale ORIG_TRANS_ANIM
    rs global animator_duration_scale ORIG_DUR_ANIM
    rdc hwui use_hint_manager ORIG_HWUI_HINT
    rs secure long_press_timeout ORIG_LONG_PRESS
}

# ---------- Engine: efek visual ----------
# Opt-in Game Driver = daftar asli pengguna + game terdaftar. Daftar kosong -> kembali ke asli.
sync_game_drv() {
    GBASE=""
    if snap_has ORIG_GAME_DRV; then
        GBASE=$(snap_get ORIG_GAME_DRV)
        [ "$GBASE" = "null" ] && GBASE=""
    fi
    GLIST="$GBASE"
    if [ -s "$GAMES_FILE" ]; then
        while IFS= read -r GP; do
            [ -n "$GP" ] || continue
            case ",$GLIST," in *",$GP,"*) ;; *) GLIST="${GLIST:+$GLIST,}$GP" ;; esac
        done < "$GAMES_FILE"
    fi
    if [ -n "$GLIST" ] && [ "$GLIST" != "$GBASE" ]; then
        put_s global updatable_driver_production_opt_in_apps "$GLIST"
    else
        rs global updatable_driver_production_opt_in_apps ORIG_GAME_DRV
    fi
}

apply_gpu() {
    set_profile_vals
    put_s global disable_window_blurs "$BLUR"
    sync_game_drv
}
revert_gpu() {
    rs global disable_window_blurs ORIG_BLUR
    rs global updatable_driver_production_opt_in_apps ORIG_GAME_DRV
    # sisa v2.0 (flag SurfaceFlinger yang tidak punya efek terverifikasi)
    snap_has ORIG_SF_CD && restore_dc surface_flinger use_content_detection_for_refresh_rate "$(snap_get ORIG_SF_CD)"
    return 0
}

# ---------- Daftar paket yang disentuh (agar bisa dipulihkan) ----------
touch_add() { grep -Fxq "$2" "$1" 2>/dev/null || echo "$2" >> "$1"; }
touch_revert() {
    [ -f "$1" ] || return 0
    while IFS= read -r TP; do
        [ -n "$TP" ] || continue
        cmd appops set "$TP" RUN_ANY_IN_BACKGROUND default >/dev/null 2>&1 </dev/null
        cmd appops set "$TP" TAKE_AUDIO_FOCUS default >/dev/null 2>&1 </dev/null
        cmd deviceidle whitelist "-$TP" >/dev/null 2>&1 </dev/null
    done < "$1"
    rm -f "$1"
}

cam_pkgs() {
    pm list packages 2>/dev/null | cut -d: -f2 | tr -d '\r' | grep -iE '(\.camera$|\.camera2$|^com\.zte\.camera|^com\.sprd\.camera|^com\.unisoc\.camera|GoogleCamera|opencamera)' | head -n 5
}

# ---------- Engine: prioritas kamera ----------
apply_cam() {
    for P in $(cam_pkgs); do
        am set-standby-bucket "$P" active >/dev/null 2>&1
        cmd appops set "$P" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
        cmd deviceidle whitelist "+$P" >/dev/null 2>&1
        touch_add "$TOUCH_CAM" "$P"
    done
}
revert_cam() { touch_revert "$TOUCH_CAM"; }

compile_cam_job() {
    CNT=0
    for P in $(cam_pkgs); do
        pm compile -m speed -f "$P" >/dev/null 2>&1 </dev/null
        CNT=$((CNT + 1))
    done
    log_msg "Kompilasi AOT speed kamera selesai ($CNT paket)"
}

compile_camera_aot() {
    bg_run compile_cam_job
    echo "COMPILE_STARTED"
}

emmc_running() {
    [ -f "$TRIM_LOCK" ] || return 1
    pid_is_self "$(cat "$TRIM_LOCK" 2>/dev/null)"
}

# Pekerjaan TRIM & Dex berjalan sebagai proses daemon.sh sendiri (bg_run), jadi $$ = PID-nya
# dan lock anti-duplikat valid. Dulu memakai subshell: $$ = PID induk yang langsung selesai.
emmc_job() {
    emmc_running && exit 0
    echo "$$" > "$TRIM_LOCK"
    TMPL="$STATE_DIR/dex_queue.tmp"
    trap 'rm -f "$TRIM_LOCK" "$TMPL"' EXIT
    log_msg "[TRIM 1/4] Menjalankan sm fstrim..."
    TROUT=$(sm fstrim 2>&1 </dev/null | tr '\n' ' ')
    log_msg "[TRIM 1/4] sm fstrim selesai (${TROUT:-OK})"

    log_msg "[TRIM 2/4] Trim cache 1024M..."
    pm trim-caches 1024M >/dev/null 2>&1 </dev/null
    log_msg "[TRIM 2/4] Trim cache selesai."

    : > "$TMPL"
    for P in $(cam_pkgs); do
        grep -Fxq "$P|speed" "$TMPL" 2>/dev/null || echo "$P|speed" >> "$TMPL"
    done
    if [ -s "$GAMES_FILE" ]; then
        while IFS= read -r GP; do
            [ -n "$GP" ] || continue
            grep -Fxq "$GP|speed" "$TMPL" 2>/dev/null || echo "$GP|speed" >> "$TMPL"
        done < "$GAMES_FILE"
    fi
    for UP in $(pm list packages -3 2>/dev/null </dev/null | cut -d: -f2 | tr -d '\r'); do
        grep -q "^$UP|" "$TMPL" 2>/dev/null || echo "$UP|speed-profile" >> "$TMPL"
    done

    TOT=$(wc -l < "$TMPL" 2>/dev/null | tr -d ' ')
    case "$TOT" in ''|*[!0-9]*) TOT=0 ;; esac
    log_msg "[DEX 3/4] Memulai kompilasi $TOT paket..."
    IDX=0; OKC=0
    while IFS='|' read -r PKG MODE || [ -n "$PKG" ]; do
        [ -n "$PKG" ] || continue
        IDX=$((IDX + 1))
        if [ "$MODE" = "speed" ]; then
            pm compile -m speed -f "$PKG" >/dev/null 2>&1 </dev/null
        else
            pm compile -m speed-profile "$PKG" >/dev/null 2>&1 </dev/null
        fi
        if [ $? -eq 0 ]; then
            OKC=$((OKC + 1))
            log_msg "[DEX $IDX/$TOT] $PKG ($MODE) -> OK"
        else
            log_msg "[DEX $IDX/$TOT] $PKG ($MODE) -> SKIP"
        fi
    done < "$TMPL"

    log_msg "[DEX 4/4] Menjalankan bg-dexopt-job..."
    cmd package bg-dexopt-job >/dev/null 2>&1 </dev/null
    date +%s > "$STATE_DIR/last_trim" 2>/dev/null
    log_msg "[SELESAI] TRIM & Dex Recompile tuntas ($OKC/$TOT paket OK)"
    show_toast "TRIM & Dex selesai ($OKC/$TOT paket)"
}

run_emmc_boost() {
    if emmc_running; then echo "EMMC_BOOST_RUNNING"; return 0; fi
    bg_run emmc_job
    sleep 1
    echo "EMMC_BOOST_STARTED"
}

# ---------- Engine: audio DTS ----------
dts_pkgs() {
    pm list packages 2>/dev/null | cut -d: -f2 | tr -d '\r' | grep -iE '(^|\.)dts|audiofx'
}
apply_dts() {
    for P in $(dts_pkgs); do
        am set-standby-bucket "$P" active >/dev/null 2>&1
        cmd appops set "$P" TAKE_AUDIO_FOCUS allow >/dev/null 2>&1
        cmd appops set "$P" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
        cmd deviceidle whitelist "+$P" >/dev/null 2>&1
        touch_add "$TOUCH_DTS" "$P"
    done
    dts_ping
}
revert_dts() {
    touch_revert "$TOUCH_DTS"
    # sisa v2.0 (pengaman volume headset)
    rs global audio_safe_volume_state ORIG_SAFE_VOL
}
# Belum teruji di perangkat: aksi broadcast SDK DTS.
dts_ping() {
    [ "$DTS_AUTO" = "1" ] || return 0
    pm path com.dts.dtsaudioprocessing >/dev/null 2>&1 || return 0
    am broadcast -a com.dts.dtssdk.SET_DTS_ENABLED --ez enabled true -p com.dts.dtsaudioprocessing >/dev/null 2>&1
}

# ---------- Engine: jaringan ----------
apply_net() {
    put_s global mobile_data_always_on 1
    put_s global wifi_scan_always_enabled 0
    cmd wifi force-low-latency-mode enabled >/dev/null 2>&1
    cmd netpolicy set restrict-background false >/dev/null 2>&1
    if [ "$NET_OFFLOAD" = "1" ]; then put_s global tether_offload_disabled 0; else rs global tether_offload_disabled ORIG_TETHER_OFF; fi
    if [ "$NET_CAPTIVE_OFF" = "1" ]; then put_s global captive_portal_mode 0; else rs global captive_portal_mode ORIG_CAPTIVE; fi
}
revert_net() {
    rs global mobile_data_always_on ORIG_MOB_ALWAYS
    rs global wifi_scan_always_enabled ORIG_WIFI_SCAN
    rs global tether_offload_disabled ORIG_TETHER_OFF
    rs global captive_portal_mode ORIG_CAPTIVE
    # sisa v2.0 (tether_dun_required tidak lagi diubah)
    rs global tether_dun_required ORIG_TETHER_DUN
    cmd wifi force-low-latency-mode disabled >/dev/null 2>&1
    if snap_has ORIG_RESTRICT_BG; then
        if [ "$(snap_get ORIG_RESTRICT_BG)" = "enabled" ]; then
            cmd netpolicy set restrict-background true >/dev/null 2>&1
        else
            cmd netpolicy set restrict-background false >/dev/null 2>&1
        fi
    fi
}

# ---------- Private DNS (1 host, dengan pengaman) ----------
dns_target() {
    case "$NET_DNS" in
        cloudflare) echo one.one.one.one ;;
        google)     echo dns.google ;;
        quad9)      echo dns.quad9.net ;;
        adguard)    echo dns.adguard-dns.com ;;
        hitoha)     echo gg.hitoha.moe ;;
        tiar)       echo doh.tiar.app ;;
        custom)     valid_host "$NET_DNS_HOST" && echo "$NET_DNS_HOST" ;;
    esac
}

revert_dns() {
    rs global private_dns_mode ORIG_DNS_MODE
    rs global private_dns_specifier ORIG_DNS_SPEC
    rm -f "$DNS_FLAG"
}

apply_dns() {
    case "$NET_DNS" in
        keep)
            if [ -f "$DNS_FLAG" ]; then revert_dns; log_msg "Private DNS dikembalikan ke setelan asli"; echo "DNS_REVERTED"; else echo "DNS_UNCHANGED"; fi
            return 0 ;;
        off)
            put_s global private_dns_mode off
            : > "$DNS_FLAG"
            log_msg "Private DNS dimatikan"
            echo "DNS_OFF"
            return 0 ;;
    esac
    DH=$(dns_target)
    if [ -z "$DH" ]; then log_msg "Private DNS: host tidak valid"; echo "DNS_INVALID"; return 1; fi
    if [ "$(get_setting global private_dns_mode)" = "hostname" ] && [ "$(get_setting global private_dns_specifier)" = "$DH" ]; then
        echo "DNS_OK $DH"; return 0
    fi
    put_s global private_dns_specifier "$DH"
    put_s global private_dns_mode hostname
    : > "$DNS_FLAG"
    # Pengaman: jika IP bisa dijangkau tapi nama tidak bisa di-resolve, host tidak
    # mendukung DoT (port 853) -> kembalikan agar internet tidak putus.
    sleep 3
    if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
        POUT=$(ping -c 1 -W 4 www.google.com 2>&1)
        if [ $? -ne 0 ] && ! echo "$POUT" | grep -qiE 'PING .*\([0-9]+\.[0-9]+'; then
            revert_dns
            set_cfg NET_DNS keep >/dev/null
            log_msg "Private DNS $DH gagal resolve (DoT tidak didukung?) -> dikembalikan"
            show_toast "DNS $DH gagal, dikembalikan"
            echo "DNS_FAILED $DH"
            return 1
        fi
    fi
    log_msg "Private DNS aktif: $DH"
    echo "DNS_OK $DH"
}

# ---------- Layar ----------
reset_systemui() {
    killall com.android.systemui >/dev/null 2>&1 || am crash com.android.systemui >/dev/null 2>&1
    log_msg "SystemUI direset."
    echo "SYSUI_RESET"
}

scale_display() {
    case "$PW" in ''|*[!0-9]*) return 1 ;; esac
    case "$PH" in ''|*[!0-9]*) return 1 ;; esac
    case "$PD" in ''|*[!0-9]*) return 1 ;; esac
    wm size "$(((PW * $1 / 100) / 2 * 2))x$(((PH * $1 / 100) / 2 * 2))" >/dev/null 2>&1
    wm density "$((PD * $1 / 100))" >/dev/null 2>&1
}

apply_display_preset() {
    PRE="${1:-$DISP_PRESET}"
    case "$PRE" in stock|crisp|balanced|perf) ;; *) echo "ERR preset"; return 1 ;; esac
    save_snapshot
    set_cfg DISP_PRESET "$PRE" >/dev/null
    PS=$(phys_size); PD=$(phys_dpi)
    PW="${PS%x*}"; PH="${PS#*x}"
    BEF="$(cur_size)/$(cur_dpi)"
    case "$PRE" in
        stock)    wm size reset >/dev/null 2>&1; wm density reset >/dev/null 2>&1 ;;
        crisp)    wm size reset >/dev/null 2>&1
                  case "$PD" in ''|*[!0-9]*) ;; *) wm density "$((PD * 88 / 100))" >/dev/null 2>&1 ;; esac ;;
        balanced) scale_display 90 ;;
        perf)     scale_display 80 ;;
    esac
    apply_hz "$HZ_MODE"
    AFT="$(cur_size)/$(cur_dpi)"
    [ "$BEF" != "$AFT" ] && reset_systemui >/dev/null 2>&1
    log_msg "Layar preset=$PRE -> $AFT, hz=$HZ_MODE"
    echo "DISP_APPLIED=$PRE SIZE=$AFT"
}

# ---------- Mode pengisian ----------
enter_charge_mode() {
    : > "$CHARGE_FLAG"
    if [ "$KILL_BG_CHARGE" = "1" ]; then
        am kill-all >/dev/null 2>&1
        pm trim-caches 512M >/dev/null 2>&1 &
    fi
    if [ "$EMMC_OPT" = "1" ]; then
        NOW_TS=$(date +%s 2>/dev/null || echo 0)
        LAST_TS=$(cat "$STATE_DIR/last_trim" 2>/dev/null || echo 0)
        case "$NOW_TS$LAST_TS" in ''|*[!0-9]*) NOW_TS=0; LAST_TS=0 ;; esac
        if [ $((NOW_TS - LAST_TS)) -ge 43200 ] && ! emmc_running; then
            ( sm fstrim >/dev/null 2>&1; cmd package bg-dexopt-job >/dev/null 2>&1; date +%s > "$STATE_DIR/last_trim" 2>/dev/null; log_msg "Idle TRIM & bg-dexopt saat cas selesai." ) >/dev/null 2>&1 &
        fi
    fi
    apply_perf_state
    apply_hz "$HZ_MODE"
    log_msg "Mode pengisian aktif (batas ${MAX_SAFE_TEMP}C)"
    show_toast "Mode pengisian aktif (batas ${MAX_SAFE_TEMP}C)"
}

exit_charge_mode() {
    rm -f "$CHARGE_FLAG" 2>/dev/null
    apply_perf_state
    apply_hz "$HZ_MODE"
    log_msg "Charger dicabut -> setelan normal dikembalikan."
}

# ---------- Mode game (daftar manual yang dipilih pengguna) ----------
fg_pkg() {
    dumpsys activity activities 2>/dev/null | grep -E 'topResumedActivity|mResumedActivity' | head -n 1 | sed -n 's/.* \([A-Za-z0-9._]*\)\/.*/\1/p'
}

apply_game_boost() {
    GPKG="$1"
    case "$GAME_PROFILE" in battery) GM=3 ;; balanced) GM=1 ;; *) GM=2 ;; esac
    DS="$GAME_DOWNSCALE"; [ "$DS" = "1.0" ] && DS="disable"
    GOUT=$(cmd game set --mode "$GM" --downscale "$DS" --fps "$GAME_FPS" "$GPKG" 2>&1)
    if [ $? -ne 0 ]; then
        log_msg "cmd game set (downscale/fps) gagal: ${GOUT%%"$NL"*} -> coba mode saja"
        GOUT=$(cmd game set --mode "$GM" "$GPKG" 2>&1)
    fi
    GB=$(cmd game list-configs "$GPKG" 2>&1 | head -n 3 | tr '\n' ' ')
    [ "$RAM_TWEAK" = "1" ] && am kill-all >/dev/null 2>&1
    echo "$GPKG" > "$GAME_FLAG"
    apply_hz "$HZ_MODE"
    log_msg "Game: $GPKG -> mode=$GM ds=$DS fps=$GAME_FPS | baca: $GB"
    show_toast "Mode Game aktif: $GPKG"
}

exit_game_boost() {
    [ -n "$1" ] && cmd game reset "$1" >/dev/null 2>&1
    rm -f "$GAME_FLAG" 2>/dev/null
    apply_hz "$HZ_MODE"
    log_msg "Keluar dari game: $1"
}

game_tick() {
    if [ "$GAME_AUTO" != "1" ] || [ ! -s "$GAMES_FILE" ]; then
        if [ -n "$LAST_GAME" ]; then exit_game_boost "$LAST_GAME"; LAST_GAME=""; MISS=0; fi
        return 0
    fi
    CUR=$(fg_pkg)
    [ -n "$CUR" ] || return 0
    if grep -Fxq "$CUR" "$GAMES_FILE" 2>/dev/null; then
        MISS=0
        if [ "$CUR" != "$LAST_GAME" ]; then
            [ -n "$LAST_GAME" ] && exit_game_boost "$LAST_GAME"
            apply_game_boost "$CUR"
            LAST_GAME="$CUR"
        fi
    elif [ -n "$LAST_GAME" ]; then
        MISS=$((MISS + 1))
        if [ "$MISS" -ge 2 ]; then
            exit_game_boost "$LAST_GAME"
            LAST_GAME=""; MISS=0
        fi
    fi
}

# ---------- Pintasan Engineer Mode (belum teruji; bergantung bahasa & layout vendor) ----------
emode_nav() {
    ITEM="$1"; TAB="${2:-DEBUG&LOG}"
    AM_OUT=$(am start -n com.sprd.engineermode/.EngineerModeActivity 2>&1)
    if [ $? -ne 0 ] || echo "$AM_OUT" | grep -qiE 'Error:|Exception'; then
        monkey -p com.sprd.engineermode -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || { echo "NOT_FOUND=engineermode"; return 1; }
    fi
    sleep 1
    SZ=$(cur_size); SW="${SZ%x*}"; SH="${SZ#*x}"
    case "$SW$SH" in ''|*[!0-9]*) SW=720; SH=1600 ;; esac
    rm -f "$UI_XML"; uiautomator dump "$UI_XML" >/dev/null 2>&1
    TB=$(sed 's/></>\n</g' "$UI_XML" 2>/dev/null | grep -iF "text=\"$TAB\"" | head -n 1 | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')
    if [ -n "$TB" ]; then set -- $TB; input tap $((($1+$3)/2)) $((($2+$4)/2)) >/dev/null 2>&1; sleep 1; fi
    TRY=0
    while [ "$TRY" -lt 4 ]; do
        rm -f "$UI_XML"; uiautomator dump "$UI_XML" >/dev/null 2>&1
        IB=$(sed 's/></>\n</g' "$UI_XML" 2>/dev/null | grep -iF "text=\"$ITEM\"" | head -n 1 | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')
        if [ -n "$IB" ]; then set -- $IB; input tap $((($1+$3)/2)) $((($2+$4)/2)) >/dev/null 2>&1; echo "OK_NAV=$ITEM"; return 0; fi
        input swipe $((SW / 2)) $((SH * 70 / 100)) $((SW / 2)) $((SH * 28 / 100)) 250 >/dev/null 2>&1; sleep 1; TRY=$((TRY + 1))
    done
    echo "NOT_FOUND=$ITEM"
}

# ---------- Audit read-back (hidup, bukan cache) ----------
aud() {
    AL="$1"; AE="$2"; AA="$3"
    if [ "$AE" = "-" ]; then AS="INFO"
    elif same "$AE" "$AA"; then AS="OK"
    else AS="BEDA"; fi
    echo "AUD|$AL|$AE|$AA|$AS"
}

run_audit() {
    set_profile_vals
    EA="-"; [ -f "$ACTIVE_FLAG" ] && EA="y"
    E_C="-"; E_F="-"; E_AN="-"; E_BL="-"; E_WS="-"; E_MA="-"; E_OF="-"
    if [ "$EA" = "y" ]; then
        [ "$RAM_TWEAK" = "1" ] && { E_C="$MAX_C"; E_F="true"; }
        [ "$CPU_TWEAK" = "1" ] && E_AN="$ANIM"
        [ "$GPU_TWEAK" = "1" ] && E_BL="$BLUR"
        if [ "$NET_AUTO" = "1" ]; then
            E_WS=0; E_MA=1
            [ "$NET_OFFLOAD" = "1" ] && E_OF=0
        fi
    fi
    EDNS="-"
    if [ -f "$DNS_FLAG" ]; then
        if [ "$NET_DNS" = "off" ]; then
            EDNS="off/$(get_setting global private_dns_specifier)"
        elif [ "$NET_DNS" != "keep" ]; then
            EDNS="hostname/$(dns_target)"
        fi
    fi
    EHZ="-"; [ "$EA" = "y" ] && EHZ="$(exp_hz)"
    ETHERM=$(dumpsys thermalservice 2>/dev/null | grep -iE 'Thermal Status:|Current Status:' | head -n 1 | sed 's/.*: *//' | tr -d '\r')
    aud "Max cached proses" "$E_C" "$(dc_get activity_manager max_cached_processes)"
    aud "App Freezer (efek setelah reboot)" "$E_F" "$(dc_get activity_manager_native_boot use_freezer)"
    aud "Skala animasi" "$E_AN" "$(get_setting global window_animation_scale)"
    aud "Blur jendela dimatikan" "$E_BL" "$(get_setting global disable_window_blurs)"
    aud "Refresh rate puncak" "$EHZ" "$(get_setting system peak_refresh_rate)"
    aud "Data seluler selalu aktif" "$E_MA" "$(get_setting global mobile_data_always_on)"
    aud "Scan Wi-Fi latar" "$E_WS" "$(get_setting global wifi_scan_always_enabled)"
    aud "Offload hotspot (0=aktif)" "$E_OF" "$(get_setting global tether_offload_disabled)"
    aud "Private DNS host" "$EDNS" "$(get_setting global private_dns_mode)/$(get_setting global private_dns_specifier)"
    aud "Status termal framework" "-" "${ETHERM:-n/a}"
    aud "Resolusi / DPI" "-" "$(cur_size) / $(cur_dpi)"
    aud "Performa tetap (tanpa read-back)" "-" "tergantung Power HAL"
}

# ---------- Terapkan / pulihkan ----------
apply_all() {
    load_config
    save_snapshot
    rm -f "$OFF_FLAG" "$MAXHZ_FILE" 2>/dev/null
    if [ "$RAM_TWEAK" = "1" ]; then apply_ram; else revert_ram; fi
    if [ "$CPU_TWEAK" = "1" ]; then apply_cpu; else revert_cpu; fi
    if [ "$GPU_TWEAK" = "1" ]; then apply_gpu; else revert_gpu; fi
    if [ "$CAM_TWEAK" = "1" ]; then apply_cam; else revert_cam; fi
    if [ "$DTS_AUTO" = "1" ]; then apply_dts; else revert_dts; fi
    if [ "$NET_AUTO" = "1" ]; then apply_net; else revert_net; fi
    apply_perf_state
    apply_hz "$HZ_MODE"
    [ "$NET_DNS" = "keep" ] && [ ! -f "$DNS_FLAG" ] || apply_dns >/dev/null 2>&1
    : > "$ACTIVE_FLAG"
    log_msg "Control aktif (profil=$PROFILE, thermal_guard=$THERMAL_GUARD, override=$THERMAL_OVERRIDE)"
    show_toast "T8300 Control aktif ($PROFILE)"
    echo "APPLIED"
}

clean_ram() {
    am kill-all >/dev/null 2>&1
    pm trim-caches 512M >/dev/null 2>&1 &
    log_msg "Bersihkan RAM dijalankan."
    echo "CLEAN_STARTED"
}

restore_all() {
    if [ -s "$GAMES_FILE" ]; then
        while IFS= read -r GP; do [ -n "$GP" ] && cmd game reset "$GP" >/dev/null 2>&1 </dev/null; done < "$GAMES_FILE"
    fi
    revert_ram; revert_cpu; revert_gpu; revert_cam; revert_dts; revert_net
    # DNS hanya dikembalikan jika modul yang mengubahnya (jangan timpa perubahan manual pengguna).
    [ -f "$DNS_FLAG" ] && revert_dns
    rs system min_refresh_rate ORIG_MIN_HZ
    rs system peak_refresh_rate ORIG_PEAK_HZ
    if snap_has ORIG_WM_SIZE; then
        OS=$(snap_get ORIG_WM_SIZE); OD=$(snap_get ORIG_WM_DPI)
        if [ -n "$OS" ]; then wm size "$OS" >/dev/null 2>&1; else wm size reset >/dev/null 2>&1; fi
        if [ -n "$OD" ]; then wm density "$OD" >/dev/null 2>&1; else wm density reset >/dev/null 2>&1; fi
    else
        wm size reset >/dev/null 2>&1
        wm density reset >/dev/null 2>&1
    fi
    cmd power set-fixed-performance-mode-enabled false >/dev/null 2>&1
    cmd thermalservice reset >/dev/null 2>&1
    rm -f "$ACTIVE_FLAG" "$CHARGE_FLAG" "$GAME_FLAG" "$HOT_FLAG" "$SNAP_FILE" "$MAXHZ_FILE" 2>/dev/null
    log_msg "Semua setelan dipulihkan ke kondisi asli."
    show_toast "Dipulihkan ke setelan asli"
    echo "RESTORED"
}

# ---------- Daemon ----------
daemon_alive() {
    [ -f "$PID_FILE" ] || return 1
    pid_is_self "$(cat "$PID_FILE" 2>/dev/null)"
}

screen_on() {
    SW_LINE=$(dumpsys power 2>/dev/null | grep 'mWakefulness=' | head -n 1)
    case "$SW_LINE" in *Asleep*|*Dozing*) return 1 ;; esac
    return 0
}

run_daemon() {
    daemon_alive && exit 0
    echo "$$" > "$PID_FILE"
    log_msg "Daemon v$DAEMON_VER mulai (PID=$$)"
    LAST_GAME=""; MISS=0; TICK=0
    while true; do
        [ -f "$OFF_FLAG" ] && break
        if [ ! -f "$ACTIVE_FLAG" ]; then LAST_GAME=""; MISS=0; sleep 10; continue; fi
        load_config
        read_batt
        if [ "$AUTO_ON_PLUG" = "1" ]; then
            if [ "$PLUGGED" = "1" ]; then
                [ -f "$CHARGE_FLAG" ] || enter_charge_mode
            elif [ -f "$CHARGE_FLAG" ]; then
                exit_charge_mode
            fi
        elif [ -f "$CHARGE_FLAG" ]; then
            exit_charge_mode
        fi
        thermal_tick
        if screen_on; then
            game_tick
            TICK=$((TICK + 1))
            [ $((TICK % 6)) -eq 0 ] && dts_ping
            sleep 5
        else
            sleep 20
        fi
    done
    [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] && rm -f "$PID_FILE"
}

start_daemon() {
    rm -f "$OFF_FLAG" 2>/dev/null
    if daemon_alive; then echo "RUNNING PID=$(cat "$PID_FILE")"; return 0; fi
    if command -v setsid >/dev/null 2>&1; then
        setsid nohup sh "$SELF" run >/dev/null 2>&1 < /dev/null &
    else
        nohup sh "$SELF" run >/dev/null 2>&1 < /dev/null &
    fi
    sleep 1
    if daemon_alive; then echo "STARTED PID=$(cat "$PID_FILE")"; else echo "FAILED"; fi
}

stop_daemon() {
    : > "$OFF_FLAG"
    if [ -f "$PID_FILE" ]; then
        OPID=$(cat "$PID_FILE" 2>/dev/null)
        pid_is_self "$OPID" && kill "$OPID" 2>/dev/null
        rm -f "$PID_FILE" 2>/dev/null
    fi
    echo "STOPPED"
}

# ---------- Daftar game ----------
list_apps() {
    GL=" $(tr '\n' ' ' < "$GAMES_FILE" 2>/dev/null) "
    pm list packages -3 2>/dev/null | cut -d: -f2 | tr -d '\r' | sort | while IFS= read -r P; do
        G=0
        case "$GL" in *" $P "*) G=1 ;; esac
        echo "$P|$G"
    done
}

toggle_game() {
    PKG="$1"; ACT="$2"
    case "$PKG" in ''|*[!A-Za-z0-9._]*) echo "ERR paket tidak valid"; return 1 ;; esac
    case "$ACT" in add|del) ;; *) echo "ERR aksi"; return 1 ;; esac
    TMPF="$GAMES_FILE.$$"
    grep -Fxv "$PKG" "$GAMES_FILE" > "$TMPF" 2>/dev/null
    [ "$ACT" = "add" ] && echo "$PKG" >> "$TMPF"
    mv -f "$TMPF" "$GAMES_FILE"
    if [ -f "$ACTIVE_FLAG" ] && [ "$GPU_TWEAK" = "1" ]; then sync_game_drv; fi
    echo "OK $PKG $ACT"
}

# ---------- Telemetri ----------
read_telemetry() {
    read_batt
    ACTIVE=0; [ -f "$ACTIVE_FLAG" ] && ACTIVE=1
    DAEMON_UP=0; daemon_alive && DAEMON_UP=1

    SOC=$(getprop ro.soc.model 2>/dev/null | tr -d '\r')
    [ -z "$SOC" ] && SOC=$(getprop ro.board.platform 2>/dev/null | tr -d '\r')
    MODEL=$(getprop ro.product.model 2>/dev/null | tr -d '\r')

    MEM_T=0; MEM_A=0
    while read -r MK MV _; do
        case "$MK" in MemTotal:) MEM_T="$MV" ;; MemAvailable:) MEM_A="$MV" ;; esac
    done < /proc/meminfo
    case "$MEM_T" in ''|*[!0-9]*) MEM_T=0 ;; esac
    case "$MEM_A" in ''|*[!0-9]*) MEM_A=0 ;; esac
    MEM_PCT=0; [ "$MEM_T" -gt 0 ] && MEM_PCT=$(( (MEM_T - MEM_A) * 100 / MEM_T ))

    CPU_MAX=0
    for CF in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
        [ -r "$CF" ] || continue
        read -r CX < "$CF" 2>/dev/null
        case "$CX" in ''|*[!0-9]*) continue ;; esac
        [ "$CX" -gt "$CPU_MAX" ] && CPU_MAX="$CX"
    done
    if [ "$CPU_MAX" -gt 0 ]; then CPU_MHZ="$((CPU_MAX / 1000)) MHz"; else CPU_MHZ="N/A"; fi

    RX=0; TX=0
    while IFS= read -r NL_LINE; do
        case "$NL_LINE" in *:*) ;; *) continue ;; esac
        IFN="${NL_LINE%%:*}"; IFN="${IFN##* }"
        [ "$IFN" = "lo" ] && continue
        set -- ${NL_LINE#*:}
        RX=$((RX + ${1:-0})); TX=$((TX + ${9:-0}))
    done < /proc/net/dev
    TOT_MB=$(( (RX + TX) / 1048576 ))

    GCNT=0; [ -s "$GAMES_FILE" ] && GCNT=$(wc -l < "$GAMES_FILE" 2>/dev/null | tr -d ' ')

    echo "VER=$DAEMON_VER"
    echo "ACTIVE=$ACTIVE"
    echo "DAEMON_UP=$DAEMON_UP"
    echo "CHARGE_ACTIVE=$([ -f "$CHARGE_FLAG" ] && echo 1 || echo 0)"
    AGAME=""; [ -f "$GAME_FLAG" ] && AGAME=$(cat "$GAME_FLAG" 2>/dev/null | tr -d "\r\n")
    echo "GAME_ACTIVE=$([ -f "$GAME_FLAG" ] && echo 1 || echo 0)"
    echo "ACTIVE_GAME_PKG=$AGAME"
    echo "HOT=$([ -f "$HOT_FLAG" ] && echo 1 || echo 0)"
    echo "SOC=${SOC:-Unisoc T8300}"
    echo "MODEL=${MODEL:-Android}"
    echo "CPU_MHZ=$CPU_MHZ"
    echo "MEM_PCT=$MEM_PCT"
    echo "BATT_LVL=${BATT_LVL:-0}%"
    echo "BATT_TEMP=$BATT_TEMP_STR"
    echo "CUR_MA=$CUR_MA"
    echo "VOLT=$VOLT_STR"
    echo "PWR_SRC=$PWR_SRC"
    echo "CUR_SIZE=$(cur_size)"
    echo "CUR_DPI=$(cur_dpi)"
    echo "PEAK_HZ=$(get_setting system peak_refresh_rate)"
    echo "MAX_HZ=$(detect_max_hz)"
    echo "TOT_TRAFFIC=${TOT_MB} MB"
    echo "GAMES_CNT=${GCNT:-0}"
    echo "DNS_NOW=$(get_setting global private_dns_mode)/$(get_setting global private_dns_specifier)"
    echo "PROFILE=$PROFILE"
    echo "RAM_TWEAK=$RAM_TWEAK"
    echo "CPU_TWEAK=$CPU_TWEAK"
    echo "GPU_TWEAK=$GPU_TWEAK"
    echo "CAM_TWEAK=$CAM_TWEAK"
    echo "THERMAL_GUARD=$THERMAL_GUARD"
    echo "THERMAL_OVERRIDE=$THERMAL_OVERRIDE"
    echo "MAX_SAFE_TEMP=$MAX_SAFE_TEMP"
    echo "AUTO_ON_PLUG=$AUTO_ON_PLUG"
    echo "KILL_BG_CHARGE=$KILL_BG_CHARGE"
    echo "HZ_60_CHARGE=$HZ_60_CHARGE"
    echo "GAME_AUTO=$GAME_AUTO"
    echo "GAME_PROFILE=$GAME_PROFILE"
    echo "GAME_DOWNSCALE=$GAME_DOWNSCALE"
    echo "GAME_FPS=$GAME_FPS"
    echo "DISP_PRESET=$DISP_PRESET"
    echo "HZ_MODE=$HZ_MODE"
    echo "DTS_AUTO=$DTS_AUTO"
    echo "EMMC_OPT=$EMMC_OPT"
    echo "NET_AUTO=$NET_AUTO"
    echo "NET_OFFLOAD=$NET_OFFLOAD"
    echo "NET_CAPTIVE_OFF=$NET_CAPTIVE_OFF"
    echo "NET_DNS=$NET_DNS"
    echo "NET_DNS_HOST=$NET_DNS_HOST"
}

# ---------- Dispatcher ----------
load_config
case "$1" in
    apply) apply_all ;;
    restore) restore_all ;;
    clean) clean_ram ;;
    start) start_daemon ;;
    stop) stop_daemon ;;
    restart) stop_daemon >/dev/null; start_daemon ;;
    run) run_daemon ;;
    dns) save_snapshot; apply_dns ;;
    disp) apply_display_preset "$2" ;;
    hz)
        case "$2" in
            auto|max|60|90|120) save_snapshot; set_cfg HZ_MODE "$2" >/dev/null; HZ_MODE="$2"; apply_hz "$2"; echo "HZ_APPLIED=$2" ;;
            *) echo "ERR hz tidak valid" ;;
        esac ;;
    resetsysui) reset_systemui ;;
    compile_cam) compile_camera_aot ;;
    emmc_boost) run_emmc_boost ;;
    emmc_job) emmc_job ;;
    compile_cam_job) compile_cam_job ;;
    emode_nav) emode_nav "$2" "$3" ;;
    apps) list_apps ;;
    game) toggle_game "$2" "$3" ;;
    telemetry|status) read_telemetry ;;
    audit) run_audit ;;
    setcfg) set_cfg "$2" "$3" ;;
    logs) tail -n 80 "$LOG_FILE" 2>/dev/null ;;
    clear_logs) : > "$LOG_FILE" 2>/dev/null; echo "CLEARED" ;;
    ver) echo "$DAEMON_VER" ;;
    *) echo "Usage: $0 {apply|restore|clean|start|stop|restart|dns|disp|hz|resetsysui|compile_cam|emode_nav|apps|game|telemetry|audit|setcfg|logs|clear_logs|ver}" ;;
esac
