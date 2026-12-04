#!/system/bin/sh
# GalaxyIOS boot engine: the switch from One UI to iOS (OneiOS's xnuhost, session ABI 1).
#
# GalaxyIOS's own script, written for the Galaxy S25 Ultra (and the S24 Ultra) from OneiOS's published session
# interface (akshaynexus/OneiOS, oneos/interface.md, MIT): the stage, how xnuhost is started, what the return must
# do. It is run by oneios_root.sh (the root helper, from OneOS, Apache-2.0: see NOTICE), as root, in init's mount
# namespace:
#
#   oneios_switch.sh --check    the preflight, read only: "PREFLIGHT OK" or "PREFLIGHT REFUSED: <why>"
#   oneios_switch.sh            the switch: One UI's framework stops, xnuhost starts (output: switch.log)
#   oneios_switch.sh --inner    (internal) the session's mount namespace: the stage over /data, then xnuhost
#   oneios_switch.sh --watch    (internal) returns to One UI when xnuhost ends, on session/return.request, or with
#                               no session/ready after ONEIOS_RETURN_MAX seconds (600)
#   oneios_switch.sh --keys     (internal) Volume Up + Volume Down held 3 s asks for the return (getevent, no grab)
#   oneios_switch.sh --feed     (internal) keeps Samsung's software watchdog fed while system_server is gone
#
# What is changed, and put back by oneios_return.sh: zygote is stopped (One UI's framework and apps end); the
# wakelock oneios_session; the CPU and GPU clock caps One UI had set (the hardware's own range during iOS);
# transparent_hugepage/shmem_enabled (advise). Everything else of One UI (vold, keystore2, surfaceflinger, the
# radio, SELinux) is left running as it is, and is checked by the return before zygote starts again.
#
# ONEIOS_TEST_ROOT (tests only, never as root) stands for /: --check then checks the stage only.

T="${ONEIOS_TEST_ROOT:-}"
if [ -n "$T" ] && [ "$(id -u)" = 0 ]; then
    echo "PREFLIGHT REFUSED: ONEIOS_TEST_ROOT is for tests, never as root"; exit 3
fi
STAGE="$T/data/local/tmp/oneios"
CTL="$STAGE/control"
BASE="$CTL/base"
SESSION="$STAGE/session"
SELF="$STAGE/oneios_switch.sh"
RET="$STAGE/oneios_return.sh"
SYS="${GALIOS_SYS:-$T/sys}"          # GALIOS_SYS: the stand-in phone's /sys (engine tests)
RETURN_MAX="${ONEIOS_RETURN_MAX:-600}"
OWNER=0
[ -z "$T" ] || OWNER=$(id -u)
umask 077

say() { echo "galaxyios switch: $(date +%T) $*"; }
refuse() { echo "PREFLIGHT REFUSED: $*"; exit 2; }
conf() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1; }
boot_id() { cat "$T/proc/sys/kernel/random/boot_id" 2>/dev/null; }
# Root's (the test user's in tests), and nobody else can write it.
root_only() {
    [ -e "$1" ] && [ ! -L "$1" ] || return 1
    case "$(stat -c '%u %A' "$1" 2>/dev/null)" in
        "$OWNER "?????w*|"$OWNER "????????w*) return 1 ;;
        "$OWNER "*) return 0 ;;
    esac
    return 1
}
find_bb() {
    BB="${GALIOS_BB:-}"
    [ -n "$BB" ] && return 0
    for c in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
        [ -x "$T$c" ] && { BB=$T$c; return 0; }
    done
    return 1
}
session_open() {
    if [ "$(cat "$CTL/boot" 2>/dev/null)" = "$(boot_id)" ]; then
        case "$(cat "$CTL/state" 2>/dev/null)" in starting|running|returning) return 0 ;; esac
    fi
    p=$(cat "$CTL/xnuhost.pid" 2>/dev/null)
    n=$(cat "$CTL/mntns" 2>/dev/null)
    [ -n "$p" ] && [ -n "$n" ] && [ "$(readlink "$T/proc/$p/ns/mnt" 2>/dev/null)" = "$n" ]
}
return_asked() { [ -e "$SESSION/return.request" ]; }

# --- the staged runtime and image -----------------------------------------------------------------------------------
# Every file in <kind>.sha256 is there, root's, and as staged. The runtime is hashed in full; the image's big files
# (GBs) by the identity root recorded at staging (device, inode, size, time), its small ones hashed.
check_list() { # <runtime|image>
    k=$1
    sums="$STAGE/$k.sha256"
    [ -s "$sums" ] && root_only "$sums" || refuse "$k.sha256 is missing or not root's: stage the $k again"
    awk 'NF != 2 || length($1) != 64 || $1 ~ /[^0-9a-f]/ || $2 ~ /^\// || $2 ~ /\.\./ { bad = 1 } END { exit bad }' "$sums" ||
        refuse "$k.sha256 is malformed: stage the $k again"
    ids="$STAGE/$k.ids"
    [ "$k" = runtime ] || { [ -f "$ids" ] && root_only "$ids" || refuse "$k.ids is missing: stage the $k again"; }
    while read -r sum name; do
        f="$STAGE/$k/$name"
        [ -f "$f" ] && [ ! -L "$f" ] || refuse "$k/$name is missing: stage the $k again"
        root_only "$f" || refuse "$k/$name is not root's or others can write it"
        if [ "$k" = image ]; then
            want=$(awk -v n="$name" '$2 == n { print $1; exit }' "$ids")
            [ -n "$want" ] && [ "$(stat -c '%d:%i:%s:%Y' "$f" 2>/dev/null)" = "$want" ] ||
                refuse "image/$name changed since it was staged: stage the image again"
            awk -v b="$(stat -c %s "$f" 2>/dev/null)" 'BEGIN { exit !(b + 0 < 67108864) }' || continue
        fi
        [ "$(sha256sum "$f" 2>/dev/null | cut -d' ' -f1)" = "$sum" ] || refuse "$k/$name is not what was staged: stage the $k again"
    done < "$sums"
}

check_stage() {
    [ -d "$STAGE" ] && root_only "$STAGE" || refuse "the stage $STAGE is missing or not root's: set up again"
    for f in oneios_switch.sh oneios_return.sh; do
        root_only "$STAGE/$f" || refuse "$f is not staged as root's: set up again"
    done
    rc="$STAGE/runtime.conf"
    [ -d "$STAGE/runtime" ] && root_only "$rc" || refuse "no runtime is staged: install the runtime first"
    [ "$(conf "$rc" session_abi)" = 1 ] || refuse "the runtime speaks session ABI $(conf "$rc" session_abi), this engine ABI 1"
    [ "$(conf "$rc" placeholder)" != 1 ] || refuse "the staged runtime is a placeholder without a real xnuhost"
    X=$(conf "$rc" xnuhost)
    case "$X" in ''|/*|*..*) refuse "runtime.conf names no usable xnuhost" ;; esac
    [ -x "$STAGE/runtime/$X" ] || refuse "the runtime's $X is missing or not executable"
    ic="$STAGE/image.conf"
    [ -d "$STAGE/image" ] && root_only "$ic" || refuse "no iOS image is staged: import the image first"
    fmt=$(conf "$ic" format)
    case ",$(conf "$rc" image_formats)," in *",$fmt,"*) ;; *) refuse "the runtime cannot boot image format $fmt" ;; esac
    check_list runtime
    check_list image
}

phone_ok() {
    model=$(getprop ro.product.model) dev=$(getprop ro.product.device)
    soc=$(getprop ro.soc.model)
    [ -n "$soc" ] || soc=$(getprop ro.board.platform)
    case "$model" in
        SM-S938*) [ "$dev" = pa3q ] && [ "$soc" = SM8750 ] || refuse "a Galaxy S25 Ultra is pa3q with SM8750; this phone says ${dev:-?}, ${soc:-?}" ;;
        SM-S928*) [ "$dev" = e3q ] && [ "$soc" = SM8650 ] || refuse "a Galaxy S24 Ultra is e3q with SM8650; this phone says ${dev:-?}, ${soc:-?}" ;;
        *) refuse "GalaxyIOS boots iOS on the Galaxy S25 Ultra and S24 Ultra; this phone is ${model:-unknown}" ;;
    esac
}

preflight() {
    check_stage
    if [ -n "$T" ]; then
        echo "TEST ROOT: stage checks passed (runtime $(conf "$STAGE/runtime.conf" version), image $(conf "$STAGE/image.conf" version) $(conf "$STAGE/image.conf" build)); nothing was started"
        exit 0
    fi
    [ "$(id -u)" = 0 ] || refuse "the switch needs root"
    [ "${ONEIOS_ACK_EXPERIMENTAL:-0}" = 1 ] || refuse "the experimental tick was not given"
    phone_ok
    session_open && refuse "an iOS session is already running"
    find_bb || refuse "no busybox at the root manager's paths (KernelSU, APatch, Magisk)"
    for a in unshare nsenter setsid mount; do
        "$BB" --list 2>/dev/null | grep -q -x "$a" || refuse "$BB lacks $a"
    done
    [ "$(getprop sys.boot_completed)" = 1 ] || refuse "One UI has not finished starting: wait a moment"
    [ "$(getprop init.svc.zygote)" = running ] || refuse "One UI's zygote is not running (state '$(getprop init.svc.zygote)')"
    pidof surfaceflinger >/dev/null 2>&1 || refuse "surfaceflinger is not running"
    command -v getevent >/dev/null 2>&1 || refuse "no getevent: Volume Up + Volume Down could not bring One UI back"
    k=$(getevent -pl 2>/dev/null)
    case "$k" in *KEY_VOLUMEUP*) ;; *) refuse "no Volume Up key found" ;; esac
    case "$k" in *KEY_VOLUMEDOWN*) ;; *) refuse "no Volume Down key found" ;; esac
    [ -w "$SYS/power/wake_lock" ] || refuse "no $SYS/power/wake_lock: the phone would sleep without One UI"
    [ -x "$RET" ] || [ -f "$RET" ] || refuse "oneios_return.sh is not staged"
    free=$(df -k "$STAGE" 2>/dev/null | awk 'NR == 2 { print $4 }')
    [ -z "$free" ] || [ "$free" -ge 1048576 ] || refuse "less than 1 GB free on the phone: iOS's Data store needs room"
    echo "PREFLIGHT OK"
}

# --- clocks: One UI's caps saved, the hardware's range for the session ------------------------------------------------
save_and_open_clocks() {
    : > "$BASE/clocks"
    for p in "$SYS"/devices/system/cpu/cpufreq/policy*; do
        [ -d "$p" ] || continue
        lo=$(cat "$p/cpuinfo_min_freq" 2>/dev/null) hi=$(cat "$p/cpuinfo_max_freq" 2>/dev/null)
        [ -n "$lo" ] && [ -n "$hi" ] || continue
        echo "$p/scaling_min_freq $(cat "$p/scaling_min_freq")" >> "$BASE/clocks"
        echo "$p/scaling_max_freq $(cat "$p/scaling_max_freq")" >> "$BASE/clocks"
        echo "$hi" > "$p/scaling_max_freq" 2>/dev/null
        echo "$lo" > "$p/scaling_min_freq" 2>/dev/null
        say "clocks: ${p##*/} $(cat "$p/scaling_min_freq")-$(cat "$p/scaling_max_freq") kHz"
    done
    kg="$SYS/class/kgsl/kgsl-3d0"
    top=$(tr ' ' '\n' < "$kg/gpu_available_frequencies" 2>/dev/null | awk '$1 > m { m = $1 } END { if (m) print m }')
    if [ -n "$top" ] && [ -f "$kg/max_gpuclk" ]; then
        echo "$kg/max_gpuclk $(cat "$kg/max_gpuclk")" >> "$BASE/clocks"
        echo "$top" > "$kg/max_gpuclk" 2>/dev/null
        say "clocks: GPU up to $(( $(cat "$kg/max_gpuclk") / 1000000 )) MHz"
    fi
    g="$SYS/kernel/gpu/gpu_max_clock"
    if [ -f "$g" ] && [ -n "$top" ]; then
        echo "$g $(cat "$g")" >> "$BASE/clocks"
        echo "$((top / 1000000))" > "$g" 2>/dev/null
    fi
    h="$SYS/kernel/mm/transparent_hugepage/shmem_enabled"
    if [ -w "$h" ]; then
        cur=$(sed -n 's/.*\[\([a-z_]*\)\].*/\1/p' "$h")
        [ -n "$cur" ] && echo "$h $cur" >> "$BASE/clocks"
        echo advise > "$h" 2>/dev/null && say "2 MiB pages for iOS's RAM: shmem_enabled advise (was ${cur:-?})"
    fi
}

# --- the session's helpers ----------------------------------------------------------------------------------------------
case "$1" in
--check)
    preflight
    exit 0
    ;;
--inner)
    # The session's own mount namespace (unshare -m): nothing done here is seen by One UI.
    find_bb
    "$BB" mount --make-rprivate / 2>/dev/null || mount --make-rprivate / 2>/dev/null
    "$BB" mount --bind "$STAGE" /data || { echo "galaxyios inner: could not bind the stage over /data"; exit 2; }
    for d in runtime image bin; do
        [ -d "/data/$d" ] || continue
        "$BB" mount --bind "/data/$d" "/data/$d" && "$BB" mount -o remount,bind,ro "/data/$d" ||
            { echo "galaxyios inner: could not make /data/$d read-only"; exit 2; }
    done
    # The two scripts: root's only and not the guest's to change (a read-only bind of a single file is refused by
    # the S25 Ultra's kernel, so they are kept 0500 instead).
    chmod 0500 /data/oneios_switch.sh /data/oneios_return.sh 2>/dev/null
    mkdir -p /data/data /data/session/tmp
    echo $$ > "$SYS/fs/cgroup/oneios_session/cgroup.procs" 2>/dev/null
    # iOS is the one thing on the phone now: the kernel's memory killer picks other things first.
    echo -800 > /proc/self/oom_score_adj 2>/dev/null
    echo $$ > /data/session/xnuhost.pid
    cd /data || exit 2
    X=$(conf /data/runtime.conf xnuhost)
    export ONEIOS_SESSION_ABI=1 ONEIOS_MODE=takeover ONEIOS_RUNTIME=/data/runtime ONEIOS_IMAGE=/data/image \
        ONEIOS_DATA=/data/data ONEIOS_SESSION=/data/session TMPDIR=/data/session/tmp
    exec "/data/runtime/$X" --session-abi 1 --mode takeover --runtime /data/runtime --image /data/image \
        --data /data/data --session /data/session
    ;;
--feed)
    # Samsung's software watchdog: system_server kept it open and fed; with it gone the timer would reset the
    # phone. "V" closes it where the driver allows that, and is a feed where it does not.
    L="$CTL/watchdog_feeder.log" last=""
    while [ ! -e "$CTL/feeder.off" ]; do
        got=""
        for d in $(cat "$CTL/softdog_nodes" 2>/dev/null) /dev/watchdog /dev/watchdog0; do
            [ -c "$d" ] || continue
            case " $got " in *" $d:"*) continue ;; esac
            if printf V 2>/dev/null > "$d"; then got="$got $d:fed"; else got="$got $d:busy"; fi
        done
        [ "$got" = "$last" ] || { echo "$(date +%T)$got" >> "$L"; last=$got; }
        sleep 2
    done
    exit 0
    ;;
--keys)
    # getevent only reads (no EVIOCGRAB): iOS gets the keys too. Both held 3 s: a return is asked.
    n=0
    getevent -lq 2>/dev/null | while read -r a b c d; do
        case "$a $b $c $d" in *KEY_VOLUMEUP*) k=up ;; *KEY_VOLUMEDOWN*) k=down ;; *) continue ;; esac
        case "$a $b $c $d" in *" DOWN"*|*" 00000001"*) v=1 ;; *" UP"*|*" 00000000"*) v=0 ;; *) continue ;; esac
        [ $k = up ] && U=$v
        [ $k = down ] && D=$v
        if [ "${U:-0}" = 1 ] && [ "${D:-0}" = 1 ]; then
            n=$((n + 1)); echo $n > "$CTL/chord"
            ( sleep 3; [ "$(cat "$CTL/chord" 2>/dev/null)" = $n ] && echo "Volume Up + Volume Down" > "$SESSION/return.request" ) &
        else
            echo 0 > "$CTL/chord"
        fi
    done
    exit 0
    ;;
--watch)
    echo $$ > "$CTL/watch.pid"
    XP=$(cat "$CTL/xnuhost.pid") XNS=$(cat "$CTL/mntns")
    t=0 why=""
    while :; do
        case "$(cat "$CTL/state" 2>/dev/null)" in starting|running) ;; *) exit 0 ;; esac
        if [ "$(readlink "/proc/$XP/ns/mnt" 2>/dev/null)" != "$XNS" ]; then
            why="xnuhost ended ($(grep -a 'xnuhost I exit\|xnuhost I stopping' "$SESSION/xnuhost.log" 2>/dev/null | tail -n 1 | cut -c1-160))"
        elif return_asked; then
            why="asked: $(head -c 120 "$SESSION/return.request" 2>/dev/null)"
        elif [ ! -e "$SESSION/ready" ] && [ $t -ge "$RETURN_MAX" ]; then
            why="iOS showed nothing in $RETURN_MAX s"
        fi
        [ -z "$why" ] || break
        sleep 1; t=$((t + 1))
    done
    echo "$(date '+%F %T') galaxyios watcher: back to One UI: $why" >> "$STAGE/return.log"
    exec /system/bin/sh "$RET" watcher >> "$STAGE/return.log" 2>&1
    ;;
'') ;;
*) echo "usage: oneios_switch.sh [--check]"; exit 3 ;;
esac

# --- the switch ---------------------------------------------------------------------------------------------------------
[ -z "$T" ] || { echo "a switch is never run against ONEIOS_TEST_ROOT"; exit 3; }
out=$(preflight) || { echo "$out"; exit 2; }
find_bb
say "=== GalaxyIOS boot engine: One UI -> iOS ==="
INIT_NS=$(readlink /proc/1/ns/mnt)
mkdir -p "$CTL" "$BASE" "$SESSION" "$STAGE/logs" "$STAGE/data"
rm -f "$CTL/stopped" "$CTL/feeder.off" "$CTL/xnuhost.pid" "$CTL/mntns" "$CTL/watch.pid" "$CTL/chord" "$CTL/return.lock"
boot_id > "$CTL/boot"
echo starting > "$CTL/state"

# Last session's log aside (the last five kept), this session's state fresh.
if [ -s "$SESSION/xnuhost.log" ]; then
    mv "$SESSION/xnuhost.log" "$STAGE/logs/xnuhost-$(date +%s).log"
    ls -1t "$STAGE"/logs/xnuhost-*.log 2>/dev/null | tail -n +6 | while read -r o; do rm -f "$o"; done
fi
if [ -f "$SESSION/wifi.state" ] && [ -x "$STAGE/runtime/bin/wifictl" ]; then
    "$STAGE/runtime/bin/wifictl" restore "$SESSION/wifi.state" && say "wlan0 put back from an earlier session's wifi.state"
fi
rm -rf "$SESSION/tmp" "$SESSION/ready" "$SESSION/return.request" "$SESSION/xnuhost.pid"
mkdir -p "$SESSION/tmp"
[ ! -f "$CTL/display.log" ] || mv -f "$CTL/display.log" "$CTL/display.log.1"

# One UI's baseline, which the return checks before it starts zygote again.
getenforce > "$BASE/selinux" 2>/dev/null
for s in vold keystore2 surfaceflinger; do echo "$s $(pidof $s | tr ' ' ',')"; done > "$BASE/services"
{ getprop init.svc.zygote_secondary | grep -q running && echo 1 || echo 0; } > "$BASE/zygote_secondary"
say "One UI: SELinux $(cat "$BASE/selinux"); $(tr '\n' ';' < "$BASE/services")"
say "phone: $(getprop ro.product.model) $(getprop ro.product.device) $(getprop ro.soc.model), Android $(getprop ro.build.version.release), $(uname -r)"
say "runtime $(conf "$STAGE/runtime.conf" version), image $(conf "$STAGE/image.conf" version) $(conf "$STAGE/image.conf" build)"

echo oneios_session > "$SYS/power/wake_lock" 2>/dev/null && say "wakelock oneios_session held"
mkdir -p "$SYS/fs/cgroup/oneios_session" 2>/dev/null
"$BB" setsid /system/bin/sh "$SELF" --keys </dev/null >/dev/null 2>&1 &
echo $! > "$CTL/keys.pid"
say "Volume Up + Volume Down held 3 s brings One UI back at any time"

give_back() { # <why>: something failed after One UI's framework stopped: the return puts it back
    say "!!! $1: back to One UI"
    echo failed > "$CTL/state"
    /system/bin/sh "$RET" switch-failed >> "$STAGE/return.log" 2>&1
    exit 4
}
if return_asked; then
    say "a return was asked before One UI stopped: nothing to do"
    /system/bin/sh "$RET" switch-ended >> "$STAGE/return.log" 2>&1
    exit 4
fi

say "=== stopping One UI's framework ==="
for p in $(pidof system_server); do
    for fd in /proc/$p/fd/*; do
        case "$(readlink "$fd" 2>/dev/null)" in /dev/watchdog*|/dev/softdog*) readlink "$fd" ;; esac
    done
done 2>/dev/null | sort -u > "$CTL/softdog_nodes"
date +%s > "$CTL/stopped"
setprop ctl.stop zygote
[ "$(cat "$BASE/zygote_secondary")" = 1 ] && setprop ctl.stop zygote_secondary
n=0
while [ $n -lt 50 ] && pidof system_server >/dev/null 2>&1; do sleep 0.2; n=$((n + 1)); done
kill -9 $(pidof system_server) $(pidof zygote64) $(pidof zygote) 2>/dev/null
"$BB" setsid /system/bin/sh "$SELF" --feed </dev/null >/dev/null 2>&1 &
echo $! > "$CTL/feeder.pid"
save_and_open_clocks
say "One UI's framework stopped (system_server $(pidof system_server >/dev/null && echo 'still there' || echo gone)); surfaceflinger $(pidof surfaceflinger) kept"
return_asked && give_back "a return was asked"

say "=== starting xnuhost ==="
"$BB" setsid "$BB" unshare -m /system/bin/sh "$SELF" --inner </dev/null >>"$SESSION/xnuhost.log" 2>&1 &
IP=$!
n=0
while [ $n -lt 150 ] && [ ! -s "$SESSION/xnuhost.pid" ]; do
    kill -0 $IP 2>/dev/null || [ -s "$SESSION/xnuhost.pid" ] || break
    sleep 0.2; n=$((n + 1))
done
sleep 0.3
XP=$(cat "$SESSION/xnuhost.pid" 2>/dev/null)
XNS=$(readlink "/proc/$XP/ns/mnt" 2>/dev/null)
[ -n "$XP" ] && [ -n "$XNS" ] && [ "$XNS" != "$INIT_NS" ] ||
    give_back "xnuhost did not start: $(tail -n 4 "$SESSION/xnuhost.log" 2>/dev/null | tr '\n' '|')"
echo "$XP" > "$CTL/xnuhost.pid"
echo "$XNS" > "$CTL/mntns"
echo running > "$CTL/state"
say "xnuhost: pid $XP, its own mount namespace, log $SESSION/xnuhost.log"

DH="$STAGE/runtime/bin/oneios-display"
if [ -x "$DH" ] && root_only "$DH"; then
    "$BB" setsid "$DH" --session "$SESSION" --takeover --wait 60 </dev/null >>"$CTL/display.log" 2>&1 &
    DP=$!
    echo "$DP" > "$CTL/display.pid"
    echo "$DP" > "$SYS/fs/cgroup/oneios_session/cgroup.procs" 2>/dev/null
    echo -800 > "/proc/$DP/oom_score_adj" 2>/dev/null
    say "display helper: pid $DP, log $CTL/display.log"
else
    say "the runtime has no display helper: iOS runs without a picture"
fi

"$BB" setsid /system/bin/sh "$SELF" --watch </dev/null >/dev/null 2>&1 &
say "watcher: back to One UI when xnuhost ends, on session/return.request, or with no picture in $RETURN_MAX s"
say "=== ONEIOS SESSION LAUNCHED ==="
exit 0
