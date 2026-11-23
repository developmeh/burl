#!/usr/bin/env bash
# rd.sh ARM  -- real-display pass of the path row's input. One arm per run.
# ARM: anc | self | gap | upd | updold
set -u
S=${OUT:?set OUT to a scratch directory}
XD=${XDOTOOL:-xdotool}
XVFB=${XVFB:-Xvfb}
IM=${MAGICK:-magick}
MESA=${MESA:?set MESA to the mesa store path}
UI=${BURL_UI:?set BURL_UI to the burl-ui binary}
arm=$1
out=$S/rd/$arm; rm -rf "$out"; mkdir -p "$out/home/.config"
case $arm in
  anc|self|gap|ctl) script='expand-all,down,down,down,down'
    case $arm in anc) cx=420; cy=11;; self) cx=600; cy=11;; gap) cx=1000; cy=11;; ctl) cx=100; cy=62;; esac;;
  upd|updold) script='expand-all,remote-age:30,enable-changes,remote-insert:-1:An agent added this line.,down,remote-insert:0:,remote-insert:1:## Ship after the check is green? {single},remote-insert:2:,remote-insert:3:- [ ] Yes,remote-insert:4:- [ ] No,click:944:790,click:600:758,click:600:130,wait:3'
    case $arm in upd) cx=950; cy=42;; updold) cx=950; cy=20;; esac;;
esac
# private Xvfb, never :0
env -u LD_LIBRARY_PATH LIBGL_DRIVERS_PATH=$MESA/lib/dri "$XVFB" -displayfd 4 -screen 0 1600x1000x24 +extension GLX +iglx 4>"$out/disp" 2>"$out/xvfb.log" &
xpid=$!; trap 'kill $xpid 2>/dev/null' EXIT
dnum=""; for i in $(seq 1 40); do dnum=$(cat "$out/disp" 2>/dev/null); [ -n "$dnum" ] && break; sleep 0.25; done
[ -n "$dnum" ] || { echo "no Xvfb"; kill $xpid; exit 4; }
export DISPLAY=:$dnum
case $DISPLAY in :|:0) echo "refusing display $DISPLAY"; exit 4;; esac
(cd "$out/home" && exec env -i PATH="$PATH" TZ=UTC LC_ALL=C DISPLAY=$DISPLAY HOME="$out/home" XDG_CONFIG_HOME="$out/home/.config" \
   LIBGL_DRIVERS_PATH=$MESA/lib/dri LIBGL_ALWAYS_SOFTWARE=1 \
   BURL_UI_SETTINGS="$out/settings.json" BURL_UI_SHADER_TRUST="$out/trust.json" BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 \
   BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo BURL_UI_NO_LAUNCH=1 BURL_UI_WINDOW=1280x800 \
   BURL_UI_SCRIPT="$script" BURL_STABLE_ID_SEED=$arm \
   "$UI" "$out/home/none.burl" >"$out/ui.log" 2>&1) &
app=$!
wid=""
for i in $(seq 1 60); do
  [ -e /proc/$app ] || { echo "app died"; tail -5 "$out/ui.log"; exit 5; }
  for w in $("$XD" search --pid $app 2>/dev/null); do
    n=$("$XD" getwindowname $w 2>/dev/null); g=$("$XD" getwindowgeometry $w 2>/dev/null | grep Geometry)
    case "$g" in *1280x800*) wid=$w;; esac
  done
  [ -n "$wid" ] && break; sleep 0.5
done
[ -n "$wid" ] || { echo "no window for pid $app"; kill $app; exit 6; }
[ "$("$XD" getwindowpid $wid)" = "$app" ] || { echo "window not ours"; kill $app; exit 6; }
echo "arm=$arm pid=$app wid=$wid $("$XD" getwindowgeometry $wid | tr '\n' ' ')"
"$XD" windowfocus --sync $wid 2>/dev/null; sleep 6
"$IM" import -window $wid "$out/before.png"
[ -e /proc/$app ] || { echo "app died before click"; exit 5; }
pin() { "$XD" mousemove --window $wid $cx $cy; }
"$XD" mousemove --window $wid 700 300; sleep 0.4; pin; sleep 0.4; pin
"$XD" mousedown 1; sleep ${DWELL:-0.2}; pin; "$XD" mouseup 1
sleep 1.5
"$IM" import -window $wid "$out/after.png"
echo "alive=$([ -e /proc/$app ] && echo yes || echo NO) click=($cx,$cy)"
echo "AE before/after: $("$IM" compare -metric AE "$out/before.png" "$out/after.png" null: 2>&1)"
kill $app 2>/dev/null; sleep 0.5
kill $xpid 2>/dev/null
exit 0
