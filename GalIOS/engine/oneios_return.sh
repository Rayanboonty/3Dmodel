#!/system/bin/sh
# GalaxyIOS boot engine: the return from iOS to One UI.
#
# GalaxyIOS's own script, written from OneiOS's published session interface (oneos/interface.md, "Stop and return",
# MIT). Run by the watcher (xnuhost ended, session/return.request, no picture in time), by Volume Up + Volume Down,
# by the app through oneios_root.sh ("return", argument app), or by hand: oneios_return.sh [who]
#
#   1. xnuhost gets SIGTERM and 20 s to stop; then every process left in its mount namespace and in the cgroup
#      oneios_session gets SIGKILL.
#   2. wlan0 is put back if xnuhost could not do it itself (session/wifi.state), and the clocks and shmem_enabled
#      go back to One UI's values.
#   3. Checks: same boot, vold, keystore2 and surfaceflinger the same processes as at the switch, SELinux as it was,
#      nothing of the session left. Then One UI's zygote starts again in place.
#   4. Any failed check: the phone restarts (always a correct way back). return.outcome says which it was.
T="${ONEIOS_TEST_ROOT:-}"
STAGE="$T/data/local/tmp/oneios"
CTL="$STAGE/control"
BASE="$CTL/base"
SESSION="$STAGE/session"
SYS="${GALIOS_SYS:-$T/sys}"
WHO="${1:-hand}"
case "$WHO" in *[!a-z-]*) WHO=hand ;; esac
umask 077

say() { echo "galaxyios return: $(date +%T) $*"; }
boot_id() { cat "$T/proc/sys/kernel/random/boot_id" 2>/dev/null; }
outcome() { echo "$1 $WHO $(date +%s) $2" > "$STAGE/return.outcome"; }
failsafe() {
    say "!!! $1: the phone restarts into One UI (the failsafe)"
    outcome failsafe "$1"
    echo returned > "$CTL/state"
    sync
    [ -n "$T" ] && exit 5
    setprop sys.powerctl reboot,galaxyios
    sleep 15
    reboot
    exit 5
}

# One return at a time; a second caller (the chord pressed again) hurries the first one's SIGTERM along.
if ! mkdir "$CTL/return.lock" 2>/dev/null; then
    o=$(cat "$CTL/return.lock/pid" 2>/dev/null)
    if [ -n "$o" ] && kill -0 "$o" 2>/dev/null; then
        say "a return is already under way (pid $o, $WHO asked again): xnuhost is stopped at once"
        kill -9 "$(cat "$CTL/xnuhost.pid" 2>/dev/null)" 2>/dev/null
        exit 0
    fi
    rm -rf "$CTL/return.lock"; mkdir "$CTL/return.lock" 2>/dev/null
fi
echo $$ > "$CTL/return.lock/pid"
trap 'rm -rf "$CTL/return.lock"' EXIT

st=$(cat "$CTL/state" 2>/dev/null)
if [ ! -e "$CTL/stopped" ] && [ ! -s "$CTL/xnuhost.pid" ]; then
    case "$st" in starting|running|failed|returning) ;; *) say "no session ($WHO): nothing to do"; exit 0 ;; esac
fi
say "=== GalaxyIOS boot engine: iOS -> One UI (asked by $WHO, state ${st:-none}) ==="
same_boot=1
[ "$(cat "$CTL/boot" 2>/dev/null)" = "$(boot_id)" ] || same_boot=0
echo returning > "$CTL/state"

# The chord reader ends now (a press during the return must not ask again).
kp=$(cat "$CTL/keys.pid" 2>/dev/null)
[ -n "$kp" ] && kill -9 -- "-$kp" 2>/dev/null; kill -9 "$kp" 2>/dev/null
[ -n "$kp" ] && pkill -9 -f "getevent -lq" 2>/dev/null

# 1. xnuhost: SIGTERM, 20 s, then SIGKILL for everything of the session.
XP=$(cat "$CTL/xnuhost.pid" 2>/dev/null)
XNS=$(cat "$CTL/mntns" 2>/dev/null)
in_ns() { [ -n "$XNS" ] && [ "$(readlink "$T/proc/$1/ns/mnt" 2>/dev/null)" = "$XNS" ]; }
if [ -n "$XP" ] && in_ns "$XP"; then
    kill -TERM "$XP" 2>/dev/null
    n=0
    while [ $n -lt 100 ] && in_ns "$XP"; do sleep 0.2; n=$((n + 1)); done
    if in_ns "$XP"; then say "xnuhost did not stop in 20 s: SIGKILL"; else say "xnuhost stopped after $((n / 5)) s"; fi
fi
left() {
    for p in "$T"/proc/[0-9]*; do
        p=${p##*/}
        [ "$p" = $$ ] && continue
        in_ns "$p" && echo "$p"
    done
    cat "$SYS/fs/cgroup/oneios_session/cgroup.procs" "$CTL/display.pid" 2>/dev/null |
        while read -r d; do [ "$d" != $$ ] && kill -0 "$d" 2>/dev/null && echo "$d"; done
}
for round in 1 2 3 4 5 6 7 8 9 10; do
    ps_left=$(left | sort -u | tr '\n' ' ')
    [ -n "${ps_left% }" ] || break
    kill -9 $ps_left 2>/dev/null
    sleep 0.5
done
ps_left=$(left | sort -u | tr '\n' ' ')
rmdir "$SYS/fs/cgroup/oneios_session" 2>/dev/null
[ -z "${ps_left% }" ] && say "nothing of the session is left" || say "!!! still running after SIGKILL: $ps_left"

# 2. What the session changed.
W="$STAGE/runtime/bin/wifictl"
if [ -f "$SESSION/wifi.state" ] && [ -x "$W" ]; then
    "$W" restore "$SESSION/wifi.state" && say "wlan0 put back (GRO, IPv6) from session/wifi.state"
fi
if [ -f "$BASE/clocks" ]; then
    # In reverse: min before max where a policy's new max is below the session's min.
    tac "$BASE/clocks" 2>/dev/null > "$BASE/clocks.rev" || sed '1!G;h;$!d' "$BASE/clocks" > "$BASE/clocks.rev"
    while read -r f v; do
        case "$f" in "$SYS"/*) ;; *) continue ;; esac
        echo "$v" > "$f" 2>/dev/null
    done < "$BASE/clocks.rev"
    # A max first lowered below the min above may have been refused: once more in order.
    while read -r f v; do
        case "$f" in "$SYS"/*) ;; *) continue ;; esac
        echo "$v" > "$f" 2>/dev/null
    done < "$BASE/clocks"
    rm -f "$BASE/clocks" "$BASE/clocks.rev"
    say "clocks and shmem_enabled: One UI's values again"
fi

# 3. One UI again, in place, when everything it relies on is as it was.
if [ ! -e "$CTL/stopped" ]; then
    say "One UI's framework was never stopped: tidied up only"
    echo -n oneios_session > "$SYS/power/wake_unlock" 2>/dev/null
    outcome inplace "the switch ended before One UI stopped"
    echo returned > "$CTL/state"
    exit 0
fi
[ $same_boot = 1 ] || failsafe "the phone restarted since the switch"
[ -z "${ps_left% }" ] || failsafe "processes of the session could not be ended: $ps_left"
[ "$(getenforce 2>/dev/null)" = "$(cat "$BASE/selinux" 2>/dev/null)" ] || failsafe "SELinux is $(getenforce), was $(cat "$BASE/selinux")"
while read -r s was; do
    now=$(pidof "$s" | tr ' ' ',')
    [ -n "$was" ] && [ "$now" = "$was" ] || failsafe "$s is not the process it was at the switch (now '${now:-gone}', was '${was:-none}')"
done < "$BASE/services"

# The watchdog feeder hands over to system_server: a last feed, then it ends before zygote starts, so the device is
# free for system_server to open.
touch "$CTL/feeder.off"
fp=$(cat "$CTL/feeder.pid" 2>/dev/null)
n=0
while [ -n "$fp" ] && [ $n -lt 15 ] && kill -0 "$fp" 2>/dev/null; do sleep 0.2; n=$((n + 1)); done
kill -9 "$fp" 2>/dev/null
for d in $(cat "$CTL/softdog_nodes" 2>/dev/null) /dev/watchdog; do [ -c "$d" ] && printf V 2>/dev/null > "$d"; done

say "starting One UI's zygote"
setprop ctl.start zygote
[ "$(cat "$BASE/zygote_secondary" 2>/dev/null)" = 1 ] && setprop ctl.start zygote_secondary
rm -f "$CTL/stopped"
n=0
while [ $n -lt 120 ] && ! pidof system_server >/dev/null 2>&1; do sleep 1; n=$((n + 1)); done
pidof system_server >/dev/null 2>&1 || failsafe "One UI's system_server did not start in 120 s"
say "system_server is up after $n s"
outcome inplace "One UI started again in place"
echo returned > "$CTL/state"
# The wakelock goes once One UI's power manager has had time to take over.
sleep 20
echo -n oneios_session > "$SYS/power/wake_unlock" 2>/dev/null
say "=== back on One UI ==="
exit 0
