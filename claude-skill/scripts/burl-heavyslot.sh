#!/usr/bin/env bash
# Cap concurrent heavy processes -- PlantUML JVMs and ImageMagick -- started
# OUTSIDE nix, across every session.
#
# Why (the owner, 2026-10-11: "we have to be careful with concurrent java its
# very heavy"): each oracle run is a fresh JVM, CPU-bound through JIT
# start-up. Measured the same day: one full check's plantuml-oracle phase
# alone keeps 7-8 JVMs live (ORACLE_WORKERS defaults to cpu_count clamped
# to 8), and with lanes' own differentials on top the box sat at load
# 65 on 14 cores. Lanes' differentials (txt-diff, burl-ff's fuzz,
# cosmetic-diff, ad-hoc probes) share THIS pool so the total stays
# bounded no matter how many sessions run them.
#
# ImageMagick is the heavier of the two (the owner, same day: "java and magick
# the latter seems heavier"): `magick` defaults to 13 OpenMP threads per
# process, measured at 4-8 processes = 21-52 threads, load 72-75 on 14
# cores. So every command run here gets MAGICK_THREAD_LIMIT=1: the pool
# supplies the parallelism, one thread per slot.
#
# Usage:  burl-heavyslot.sh <command...>     e.g.
#         burl-heavyslot.sh java -jar tool.jar -pipe < in > out
#         burl-heavyslot.sh magick in.png -resize 50% out.png
# Slots:  BURL_HEAVY_SLOTS=n (default 4). A run waits for a free slot; it
#         never fails for want of one. Exit status is the command's.
#
# Parallel harnesses: launch as many workers as you like, wrap each JVM or magick
# call in this, and the pool does the limiting. Do not also add your own
# -P8; the pool is the limit.
set -u
n=${BURL_HEAVY_SLOTS:-4}
export MAGICK_THREAD_LIMIT=1
dir=${XDG_RUNTIME_DIR:-/tmp}/burl-heavyslot
mkdir -p "$dir"
# Without flock no slot can be held, so nothing runs: refuse, and say how
# to get it. macOS has none; Linux has it in util-linux.
command -v flock >/dev/null 2>&1 || { echo "burl-heavyslot: needs flock, and there is none on PATH. On macOS: brew install flock. On Linux it is part of util-linux." >&2; exit 127; }
while :; do
  for i in $(seq 1 "$n"); do
    exec 8>>"$dir/slot$i"
    if flock -n 8; then
      "$@"; rc=$?
      exec 8>&-
      exit $rc
    fi
    exec 8>&-
  done
  sleep 0.2
done
