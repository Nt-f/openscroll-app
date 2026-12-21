#!/bin/sh
# Starts OpenScroll. Callers: the library entry (/mnt/us/documents/OpenScroll.sh
# runs the copy at /mnt/us/openscroll/launch.sh) and `kpm launch openscroll`.
#
#   launch.sh [fb]     (default) the Kindle UI's processes are paused
#                      (SIGSTOP) while OpenScroll drives the panel through
#                      FBInk with its own waveforms (fast DU while dragging or
#                      typing, REAGL for page turns). On exit they resume and
#                      repaint at once. Hold the top-right corner 4 s to
#                      force-quit.
#   launch.sh fbstop   as fb, but stops the Kindle UI job instead of pausing
#                      it: frees its RAM, but the UI takes a long time to come
#                      back afterwards.
#   launch.sh x11      as a window over the Kindle UI: the framework picks the
#                      (slower) waveforms; touch is still read from evdev and
#                      grabbed while the app runs.
#   launch.sh smoke    start, save screenshots to data/, quit.
#
# Updates (lib/eink/kindle_update.dart): the app downloads and verifies a new
# build in the background and offers it with a banner. Restart exits with
# 75; this script then starts again, and on the way in apply-update.sh
# installs the waiting build. A build that fails at its first start is
# rolled back (and never offered again).
ARGS="$*"
TARGET=${OPENSCROLL_TARGET:-/mnt/us/openscroll}
APP="$TARGET/app"
DATA="$TARGET/data"
MODE=${1:-fb}

mkdir -p "$DATA"
export HOME="$DATA"
# path_provider puts app data in $XDG_DATA_HOME/openscroll.
export XDG_DATA_HOME="$DATA" XDG_CONFIG_HOME="$DATA/config" XDG_CACHE_HOME="$DATA/cache"
export OPENSCROLL_EINK=1
# Where the installation is: the app checks for updates only when this is set.
export OPENSCROLL_KINDLE_ROOT="$TARGET"
# 300 ppi panel -> 2x (1072x1448 is 536x724 logical).
export OPENSCROLL_SCALE="${OPENSCROLL_SCALE:-2}"

LOG="$DATA/openscroll.log"
if [ -f "$LOG" ] && [ "$(wc -c <"$LOG")" -gt 1048576 ]; then
    mv -f "$LOG" "$LOG.1"
fi
log() { echo "--- $(date '+%F %T') $*" >>"$LOG"; }

if [ ! -x "$APP/openscroll" ]; then
    log "$APP/openscroll is missing; is OpenScroll installed?"
    exit 1
fi
if pidof openscroll >/dev/null 2>&1; then
    log "already running"
    exit 0
fi

# An update waiting: installed first, from a copy outside the installation
# (the install replaces this script), which starts OpenScroll again after.
if [ -f "$DATA/update/ready" ] && [ -f "$TARGET/apply-update.sh" ]; then
    cp -f "$TARGET/apply-update.sh" /tmp/openscroll-apply-update.sh &&
        exec /bin/sh /tmp/openscroll-apply-update.sh $ARGS
fi

if [ "$MODE" = smoke ]; then
    export OPENSCROLL_SCRIPT="15000 shot $DATA/smoke-home.ppm; 15500 tap 536 1400; 25000 shot $DATA/smoke-library.ppm; 25500 quit"
    MODE=${2:-fb}
fi

# dart:io ignores SSL_CERT_FILE and reads fixed paths, the first being
# /etc/ssl/certs/ca-certificates.crt: lay a current bundle over the
# firmware's while the app runs (OPENSCROLL_SYSTEM_CA=1 to skip).
#
# On the Kindle that path is a symlink, and a bind mount lands on what it
# points to. So everything here goes by the resolved path. A mount left from
# an earlier run is taken down first: if what it bound was replaced since
# (an install or update rewrites app/), the old mount points at a deleted
# file, the firmware's bundle is gone too, and every HTTPS connection on the
# Kindle fails, not only ours.
CA=/etc/ssl/certs/ca-certificates.crt
# One level of the link, read as written: `readlink -f` cannot resolve it
# when what it points to is a dead mount, which is the case to recover from.
CA_REAL=$CA
if [ -L "$CA" ]; then
    t=$(readlink "$CA")
    case $t in
        /*) CA_REAL=$t ;;
        *) CA_REAL=$(dirname "$CA")/$t ;;
    esac
fi
ca_unmount() {
    for p in "$CA_REAL" "$CA"; do
        n=0
        while grep -q " $p " /proc/mounts 2>/dev/null && [ $n -lt 5 ]; do
            umount "$p" 2>/dev/null || umount -l "$p" 2>/dev/null
            n=$((n + 1))
        done
    done
}
ca_unmount
ca_mounted=
if [ -z "$OPENSCROLL_SYSTEM_CA" ] && [ -f "$CA_REAL" ] && [ -f "$APP/data/cacert.pem" ]; then
    mount --bind "$APP/data/cacert.pem" "$CA_REAL" && ca_mounted=1
fi

# The Kindle UI's drawing processes: the apps, pop-ups (pillowd) and the
# status bar with its clock (JunoStatusBarDriver, matched by its full path:
# its name is too long for BusyBox's killall). Paused they leave the panel
# and touch to us; resumed they carry on where they were. The X server and
# blanket (the sleep screen) keep running: powerd hands sleep to blanket and
# waits for it, so with either paused the power button does nothing.
UI_PROCS="KPPMainApp mesquite OOBEApplication awesome kb pillowd"
STATUSBAR='^/app/bin/JunoStatusBarDriver$'
ui_paused=
signal_ui() {
    for p in $UI_PROCS; do killall "-$1" "$p" 2>/dev/null; done
    for p in $(pgrep -f "$STATUSBAR"); do kill "-$1" "$p" 2>/dev/null; done
}
pause_ui() { signal_ui STOP; }
cont_ui() { signal_ui CONT; }
resume_ui() {
    [ -n "$ui_paused" ] || return 0
    ui_paused=
    cont_ui
    # Have every window repaint over what we left on the panel.
    DISPLAY=:0 xrefresh 2>/dev/null
    log "Kindle UI resumed"
}

framework_stopped=
if [ "$MODE" = fb ]; then
    pause_ui
    ui_paused=1
    # Resume even if we are killed or the app crashes.
    trap 'resume_ui' EXIT
    trap 'exit 130' INT TERM HUP
    log "Kindle UI paused"
    export OPENSCROLL_BACKEND=fb
elif [ "$MODE" = fbstop ]; then
    log "stopping the Kindle UI"
    if stop lab126_gui >>"$LOG" 2>&1; then
        framework_stopped=1
        sleep 2
        export OPENSCROLL_BACKEND=fb
    else
        log "could not stop lab126_gui; running as a window"
    fi
fi
[ -z "$framework_stopped" ] && [ -z "$ui_paused" ] && export DISPLAY=:0
# Sleep works as on the Kindle itself: the power button, the cover and the
# idle timeout all go through powerd (the app resets its idle timer on
# touches, since it holds the touchscreen). An earlier preventScreenSaver
# made powerd ignore even the power button.
lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null

# Sleep and wake. Going to sleep, the app stops drawing and lets go of touch
# (SIGUSR1) and the paused Kindle UI runs again: the window manager has to
# map blanket's sleep-screen window, and powerd waits for the UI's processes
# to agree before it suspends (paused, they kept the Kindle awake forever).
# Back out, the UI is paused again and the app takes the panel back with a
# full redraw (SIGUSR2) once blanket has cleared its screen.
WATCH_PID_FILE="$DATA/.power-watch.pid"
(
    lipc-wait-event -m com.lab126.powerd goingToScreenSaver,outOfScreenSaver &
    echo $! >"$WATCH_PID_FILE"
    wait
) | while read -r event _; do
    case $event in
        goingToScreenSaver)
            log "sleep"
            killall -USR1 openscroll 2>/dev/null
            [ -n "$ui_paused" ] && cont_ui
            ;;
        outOfScreenSaver)
            log "wake"
            sleep 1
            [ -n "$ui_paused" ] && pause_ui
            killall -USR2 openscroll 2>/dev/null
            ;;
    esac
done &

log "starting ($MODE)"
cd "$TARGET" || exit 1
started=$(date +%s)
"$APP/openscroll" >>"$LOG" 2>&1
status=$?
log "exited with $status"

# The first start of a newly installed build: if it failed within a minute,
# the build before it comes back and this one is never offered again.
UPD="$DATA/update"
if [ -f "$UPD/just-updated" ]; then
    read -r new_build old_build <"$UPD/just-updated"
    rm -f "$UPD/just-updated"
    if [ "$status" -ne 0 ] && [ "$status" -ne 75 ] && [ $(($(date +%s) - started)) -lt 60 ] && [ -d "$TARGET/app.prev" ]; then
        log "build $new_build failed at its first start; back to build $old_build"
        rm -rf "$APP"
        mv "$TARGET/app.prev" "$APP"
        echo "$new_build" >>"$UPD/bad-builds"
    fi
fi

# Stop our watcher: only if that pid is still our lipc-wait-event.
watch_pid=$(cat "$WATCH_PID_FILE" 2>/dev/null)
if [ -n "$watch_pid" ] && grep -q goingToScreenSaver "/proc/$watch_pid/cmdline" 2>/dev/null; then
    kill "$watch_pid"
fi
rm -f "$WATCH_PID_FILE"
resume_ui
[ -n "$framework_stopped" ] && start lab126_gui >>"$LOG" 2>&1
[ -n "$ca_mounted" ] && ca_unmount
# Restart (to apply an update): start again with the same arguments.
if [ "$status" -eq 75 ]; then
    log "restarting"
    exec /bin/sh "$TARGET/launch.sh" $ARGS
fi
exit $status
