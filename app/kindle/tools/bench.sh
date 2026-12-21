#!/bin/sh
# On-device benchmark: home, library scrolls, a daf with pinch-zooms and a
# pan, then quit; samples RSS and free RAM every 0.5 s.
# usage (on the Kindle): sh bench.sh <label> <GRAY8 0|1> [VAR=value]
export OPENSCROLL_GRAY8=$2
[ -n "$3" ] && export $3
export OPENSCROLL_SCRIPT="12000 tap 536 1400; 16000 drag 536 1100 536 500; 19000 drag 536 1100 536 500; 22000 drag 536 1100 536 500; 26000 tap 178 1400; 30000 tap 290 760; 50000 pinch 536 800 200 600; 57000 pinch 536 800 200 700; 64000 drag 400 900 700 500; 70000 pinch 536 800 700 150; 78000 shot /mnt/us/openscroll/bench/bench-$1.ppm; 78500 quit"
L=/mnt/us/openscroll/data/openscroll.log
start=$(wc -l < $L)
sh /mnt/us/openscroll/launch.sh &
sleep 1
peak=0; minfree=999999; ticks=0; n=0
while :; do
  p=$(pidof openscroll) || break
  r=$(awk '/VmRSS/{print $2}' /proc/$p/status 2>/dev/null)
  f=$(free | awk '/buffers\/cache/{print $4}')
  t=$(awk '{print $14+$15}' /proc/$p/stat 2>/dev/null)
  [ -n "$r" ] && [ "$r" -gt "$peak" ] && peak=$r
  [ -n "$f" ] && [ "$f" -lt "$minfree" ] && minfree=$f
  [ -n "$t" ] && ticks=$t
  usleep 500000
done
wait
echo "== $1 (GRAY8=$2): sampled peak RSS ${peak} kB, min free RAM ${minfree} kB, CPU $((ticks))0 ms"
tail -n +$((start+1)) $L | grep -E "memory:|stats:|rendering|Killed|exited"
