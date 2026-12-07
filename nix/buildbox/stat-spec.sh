#!/usr/bin/env bash
# stat-spec.sh STAT_SH SOCKET_MAKER [--mutants]: the build box's
# buildbox.stat, run off the box with every probe faked
# (checks.burl-buildbox-stat). With --mutants, after every case holds,
# stat.sh with a mutant on the no-GPU arm must turn that case red. Each
# run is `bash -e`, as writeShellScript runs it. SOCKET_MAKER is a
# command that makes a unix socket at the path it is given (bash cannot).
# Exits 1 if any case goes wrong, naming it.
set -uo pipefail
stat_sh="$1"
make_socket="$2"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

sock="$work/daemon.sock"
$make_socket "$sock"
[ -S "$sock" ] || { echo "FAIL: the spec could not make a unix socket at $sock"; exit 1; }

printf '0.52 1.25 3.00 4/321 9999\n' >"$work/loadavg"
printf 'MemTotal:       65000000 kB\nMemFree:         1000000 kB\nMemAvailable:   48123456 kB\n' >"$work/meminfo"
# ps as the box prints it (user:14 then args). Three build users: nixbld1
# whose first line names only stdenv's own paths and whose second names
# its job, nixbld7 with stdenv paths only ("building"), nixbld3 with a job
# on its first line. root and notnixbld are not builders. h is a 32-char
# store hash.
h=0123456789abcdfghijklmnpqrsvwxyz
{
  echo "nixbld1        /nix/store/$h-bash-5.3p3/bin/bash -e /nix/store/$h-source-stdenv.sh"
  echo "root           /run/current-system/sw/bin/sshd -D"
  echo "nixbld1        /nix/store/$h-crystal-1.17.1/bin/crystal build /nix/store/$h-burl-ui-src/x.cr"
  echo "nixbld7        bash /nix/store/$h-default-builder.sh"
  echo "notnixbld      /nix/store/$h-other-1.0/bin/other"
  echo "nixbld3        /nix/store/$h-burl-spec-0.1/bin/spec"
} >"$work/ps"
printf 'root           /run/current-system/sw/bin/sshd -D\nnixbuilder     sshd: nixbuilder\n' >"$work/ps-idle"
# A job name with a character a JSON string would need escaped.
printf 'nixbld9        /nix/store/%s-evil"name/bin/x\n' "$h" >"$work/ps-quote"

# run NAME [VAR=value...]: stat.sh once, stdout to $work/NAME.out and
# stderr to $work/NAME.err, its exit status in $work/NAME.rc.
run() {
  local name="$1"
  shift
  env LOADAVG="$work/loadavg" MEMINFO="$work/meminfo" STORE="$work" \
    PS="cat $work/ps" KWIKE_SOCKET="$sock" NVIDIA_SMI="$work/no-nvidia-smi" "$@" \
    bash -e "$stat_sh" >"$work/$name.out" 2>"$work/$name.err"
  echo $? >"$work/$name.rc"
}
rc() { cat "$work/$1.rc"; }
out() { cat "$work/$1.out"; }

# The stat itself: every field, in one line. The three disk fields are
# df's live reading of a shared filesystem: store_free_kb is compared
# within 100 MB of the spec's own reading, store_free_h and
# store_used_pct by shape, and the rest exactly.
run busy
free="$(df -Pk "$work" | awk 'NR == 2 { print $4 }')"
want='{"load1":0.52,"load5":1.25,"load15":3.00,"mem_available_kb":48123456,"mem_total_kb":65000000,"store_free_kb":FREE,"store_free_h":"H","store_used_pct":P,"builds":3,"jobs":["crystal-1.17.1","building","burl-spec-0.1"]}'
got_free="$(out busy | sed -n 's/.*"store_free_kb":\([0-9]*\),.*/\1/p')"
norm="$(out busy | sed -E 's/"store_free_kb":[0-9]+,/"store_free_kb":FREE,/; s/"store_free_h":"[0-9.,]+[A-Za-z]?"/"store_free_h":"H"/; s/"store_used_pct":([0-9]|[1-9][0-9]|100),/"store_used_pct":P,/')"
if [ "$(rc busy)" != 0 ]; then
  bad "a busy box's stat" "exit $(rc busy): $(cat "$work/busy.err")"
elif [ -z "$got_free" ] || [ "$norm" != "$want" ]; then
  bad "a busy box's stat" "printed $(out busy), expected $want"
elif [ $((got_free - free)) -gt 102400 ] || [ $((free - got_free)) -gt 102400 ]; then
  bad "a busy box's stat" "store_free_kb $got_free, df here read $free"
elif [ "$(wc -l <"$work/busy.out")" != 1 ]; then
  bad "a busy box's stat" "printed $(wc -l <"$work/busy.out") lines, expected 1"
else
  ok "a busy box's stat: $(out busy)"
fi

# Builds are distinct nixbld users: none is 0 and an empty list.
run idle PS="cat $work/ps-idle"
if [ "$(rc idle)" = 0 ] && [[ $(out idle) == *'"builds":0,"jobs":[]}' ]]; then
  ok "no nixbld process counts 0 builds and no jobs"
else
  bad "no nixbld process counts 0 builds" "exit $(rc idle), printed $(out idle)"
fi

# A name that would need escaping is shown as "building", so the line
# stays one valid JSON object.
run quote PS="cat $work/ps-quote"
if [ "$(rc quote)" = 0 ] && [[ $(out quote) == *'"builds":1,"jobs":["building"]}' ]]; then
  ok "a job name with a quote in it is shown as building"
else
  bad "a job name with a quote in it" "exit $(rc quote), printed $(out quote)"
fi

# No daemon socket: `kwike watch` would print the event to its own stdout
# and carry on, so stat.sh has to fail instead (burl-coordinator's
# condition (a), 2026-11-08). The red arm of the case above.
run nosocket KWIKE_SOCKET="$work/absent.sock"
if [ "$(rc nosocket)" != 0 ] && [ ! -s "$work/nosocket.out" ] && grep -q 'no kwike daemon socket' "$work/nosocket.err"; then
  ok "no daemon socket: exit $(rc nosocket), nothing printed"
else
  bad "no daemon socket" "exit $(rc nosocket), printed '$(out nosocket)', stderr '$(cat "$work/nosocket.err")'"
fi

# A path that exists but is not a socket is no socket either.
: >"$work/plain-file"
run plainfile KWIKE_SOCKET="$work/plain-file"
if [ "$(rc plainfile)" != 0 ] && [ ! -s "$work/plainfile.out" ]; then
  ok "a plain file where the socket should be: exit $(rc plainfile)"
else
  bad "a plain file where the socket should be" "exit $(rc plainfile), printed '$(out plainfile)'"
fi

# A probe that reads something unexpected fails the tick rather than
# sending a stat with a hole in it.
printf 'MemTotal: 1 kB\n' >"$work/meminfo-short"
run nomem MEMINFO="$work/meminfo-short"
if [ "$(rc nomem)" != 0 ] && [ ! -s "$work/nomem.out" ]; then
  ok "no MemAvailable line: exit $(rc nomem)"
else
  bad "no MemAvailable line" "exit $(rc nomem), printed '$(out nomem)'"
fi
run noload LOADAVG="$work/absent-loadavg"
if [ "$(rc noload)" != 0 ] && [ ! -s "$work/noload.out" ]; then
  ok "no loadavg: exit $(rc noload)"
else
  bad "no loadavg" "exit $(rc noload), printed '$(out noload)'"
fi

# The GPU (plan 281, FLEETGPU). Each fake nvidia-smi answers only the
# exact query stat.sh and burl-boxd are meant to make, so a changed query
# reads as a failing nvidia-smi. The busy case above ran with no
# nvidia-smi, and its exact object holds no gpu field.
q='--query-gpu=name,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits'
fake_smi() { # path, body: an nvidia-smi that runs body for the expected query
  printf '#!%s\n[ "$*" = "%s" ] || { echo "unexpected query: $*" >&2; exit 3; }\n%s\n' "$BASH" "$q" "$2" >"$1"
  chmod +x "$1"
}
fake_smi "$work/smi-3060" "echo 'NVIDIA GeForce RTX 3060, 37, 2150, 12288'"
gpu_want=',"gpu_name":"NVIDIA GeForce RTX 3060","gpu_util_pct":37,"gpu_mem_used_mib":2150,"gpu_mem_total_mib":12288}'
run gpu NVIDIA_SMI="$work/smi-3060"
if [ "$(rc gpu)" = 0 ] && [[ $(out gpu) == *'"jobs":["crystal-1.17.1","building","burl-spec-0.1"]'"$gpu_want" ]] && [ ! -s "$work/gpu.err" ]; then
  ok "a GPU: its name, utilization and memory after the jobs: $(out gpu)"
else
  bad "a GPU" "exit $(rc gpu), printed $(out gpu), stderr '$(cat "$work/gpu.err")'"
fi

# No nvidia-smi: no gpu field at all, and nothing said about it. The AWS
# box's normal case.
if [ "$(rc busy)" = 0 ] && ! grep -q gpu "$work/busy.out" && [ ! -s "$work/busy.err" ]; then
  ok "no nvidia-smi: no gpu field, never zeros, and nothing on stderr"
else
  bad "no nvidia-smi" "printed $(out busy), stderr '$(cat "$work/busy.err")'"
fi

# Unset, nvidia-smi is the one on PATH (the desk's unit sets PATH).
mkdir -p "$work/smibin"
cp "$work/smi-3060" "$work/smibin/nvidia-smi"
run gpupath NVIDIA_SMI= PATH="$work/smibin:$PATH"
if [ "$(rc gpupath)" = 0 ] && [[ $(out gpupath) == *"$gpu_want" ]]; then
  ok "NVIDIA_SMI unset: the nvidia-smi on PATH is read"
else
  bad "nvidia-smi on PATH" "exit $(rc gpupath), printed $(out gpupath), stderr '$(cat "$work/gpupath.err")'"
fi

# An nvidia-smi that fails, or answers in a shape not expected: the stat
# still goes, with no gpu field, and stderr says why there is none.
fake_smi "$work/smi-fail" "echo 'NVIDIA-SMI has failed because it could not communicate with the NVIDIA driver.'; exit 9"
fake_smi "$work/smi-na" "echo 'NVIDIA GeForce RTX 3060, [N/A], 2150, 12288'"
fake_smi "$work/smi-short" "echo 'NVIDIA GeForce RTX 3060, 37'"
for c in fail na short; do
  run "gpu$c" NVIDIA_SMI="$work/smi-$c"
  if [ "$(rc "gpu$c")" = 0 ] && [[ $(out "gpu$c") == *'"jobs":["crystal-1.17.1","building","burl-spec-0.1"]}' ]] \
    && grep -qx "buildbox-stat: $work/smi-$c gave no reading; no gpu fields" "$work/gpu$c.err"; then
    ok "nvidia-smi $c: the stat goes out with no gpu field, and stderr says so"
  else
    bad "nvidia-smi $c" "exit $(rc "gpu$c"), printed $(out "gpu$c"), stderr '$(cat "$work/gpu$c.err")'"
  fi
done

# A GPU name JSON would need escaped is shown as unknown.
fake_smi "$work/smi-quote" "echo 'Evil \"GPU\", 5, 1, 2'"
run gpuquote NVIDIA_SMI="$work/smi-quote"
if [ "$(rc gpuquote)" = 0 ] && [[ $(out gpuquote) == *',"gpu_name":"unknown","gpu_util_pct":5,"gpu_mem_used_mib":1,"gpu_mem_total_mib":2}' ]]; then
  ok "a GPU name with a quote in it is shown as unknown"
else
  bad "a GPU name with a quote" "exit $(rc gpuquote), printed $(out gpuquote)"
fi

# main.tf embeds stat.sh in a Nix '' string, as it does idle.sh.
# shellcheck disable=SC2016 # the literal two characters, not an expansion
if grep -qF '${' "$stat_sh" || grep -qF "''" "$stat_sh"; then
  bad "stat.sh can be embedded in a Nix '' string" "it holds a dollar-brace or two single quotes in a row"
else
  ok "stat.sh holds no dollar-brace and no two single quotes in a row"
fi

[ "${3:-}" = --mutants ] || exit "$failed"
[ "$failed" = 0 ] || exit 1

# gpuabsent: a machine with no nvidia-smi reports zeros, as an idle GPU
# would read. The no-nvidia-smi case must go red, and by name.
sed 's/^gpu="" # rule:gpuabsent$/gpu=,\\"gpu_util_pct\\":0,\\"gpu_mem_used_mib\\":0,\\"gpu_mem_total_mib\\":0 # rule:gpuabsent/' "$stat_sh" >"$work/m-gpuabsent.sh"
if cmp -s "$stat_sh" "$work/m-gpuabsent.sh" || ! grep -qF 'gpu=,\"gpu_util_pct\":0' "$work/m-gpuabsent.sh"; then
  echo "FAIL: mutant gpuabsent did not land"
  exit 1
fi
bash "$0" "$work/m-gpuabsent.sh" "$make_socket" >"$work/m-gpuabsent.log" 2>&1
if grep -q '^FAIL: no nvidia-smi:' "$work/m-gpuabsent.log"; then
  echo "ok: mutant gpuabsent: red ($(grep -m1 '^FAIL: no nvidia-smi' "$work/m-gpuabsent.log" | cut -c1-120))"
else
  echo "FAIL: mutant gpuabsent SURVIVED: $(grep -c '^ok' "$work/m-gpuabsent.log") cases ok"
  exit 1
fi
