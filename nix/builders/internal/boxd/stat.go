package boxd

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// StatInputs are stat.sh's inputs, under its names. Empty means stat.sh's
// default; a reading stat.sh takes from `df` or `ps` is taken natively
// here (statfs, /proc), since a box unit's PATH need not hold either
// (burl-coordinator's ruling (b), 2026-11-17).
type StatInputs struct {
	LoadAvg string    // LOADAVG, /proc/loadavg
	MemInfo string    // MEMINFO, /proc/meminfo
	Store   string    // STORE, /nix/store
	PS      string    // PS: a command printing `user args...` lines; unset reads /proc
	Socket  string    // KWIKE_SOCKET, .kwike/daemon.sock
	Proc    string    // /proc, for the native process list
	SMI     string    // NVIDIA_SMI: nvidia-smi; unset, the one on PATH, else /usr/bin/nvidia-smi
	Stderr  io.Writer // where a GPU reading that failed is reported; nil drops it
}

func or(v, def string) string {
	if v == "" {
		return def
	}
	return v
}

type statErr string

func (e statErr) Error() string { return string(e) }

var (
	number = regexp.MustCompile(`^[0-9]+(\.[0-9]+)?$`)
	size   = regexp.MustCompile(`^[0-9.,]+[A-Za-z]?$`)
	safe   = regexp.MustCompile(`^[A-Za-z0-9+._?=-]+$`)
	store  = regexp.MustCompile(`/nix/store/[a-z0-9]{32}-[^ /]+`)
	stdenv = regexp.MustCompile(`^(source-stdenv\.sh|default-builder\.sh|bash-|coreutils-|stdenv-)`)
)

// Stat is stat.sh's object, one line: load, memory, the store's disk, and
// the builds running, each a nixbld user with a process and its job's
// name. Any reading that fails fails the whole stat, so kwike stores no
// event for that tick rather than one with a hole in it. The error is
// what stat.sh would print on stderr, where it prints one.
func Stat(in StatInputs) (string, error) {
	socket := or(in.Socket, ".kwike/daemon.sock")
	if st, err := os.Stat(socket); err != nil || st.Mode()&os.ModeSocket == 0 { // rule:socket
		return "", statErr("buildbox-stat: no kwike daemon socket at " + socket)
	}
	la, err := os.ReadFile(or(in.LoadAvg, "/proc/loadavg"))
	if err != nil {
		return "", err
	}
	l := strings.Fields(string(la))
	for len(l) < 3 {
		l = append(l, "")
	}
	mi, err := os.ReadFile(or(in.MemInfo, "/proc/meminfo"))
	if err != nil {
		return "", err
	}
	mem, total := meminfo(string(mi), "MemAvailable:"), meminfo(string(mi), "MemTotal:")
	var fs syscall.Statfs_t
	if err := syscall.Statfs(or(in.Store, "/nix/store"), &fs); err != nil {
		return "", err
	}
	freeKB, freeH, pct := DiskFields(uint64(fs.Frsize), fs.Blocks, fs.Bfree, fs.Bavail)
	lines, err := processes(in)
	if err != nil {
		return "", err
	}
	jobs := Jobs(lines)
	for _, v := range []string{l[0], l[1], l[2], mem, total, fmt.Sprint(freeKB), pct} {
		if !number.MatchString(v) {
			return "", statErr(fmt.Sprintf("buildbox-stat: not a number: '%s'", v))
		}
	}
	if !size.MatchString(freeH) {
		return "", statErr(fmt.Sprintf("buildbox-stat: not a size: '%s'", freeH))
	}
	quoted := make([]string, len(jobs))
	for i, j := range jobs {
		quoted[i] = `"` + j + `"`
	}
	gpu, warn := GPU(in.SMI)
	if warn != "" && in.Stderr != nil {
		fmt.Fprintln(in.Stderr, warn)
	}
	return fmt.Sprintf(`{"load1":%s,"load5":%s,"load15":%s,"mem_available_kb":%s,"mem_total_kb":%s,"store_free_kb":%d,"store_free_h":"%s","store_used_pct":%s,"builds":%d,"jobs":[%s]%s}`,
		l[0], l[1], l[2], mem, total, freeKB, freeH, pct, len(jobs), strings.Join(quoted, ","), gpu), nil
}

var (
	digits  = regexp.MustCompile(`^[0-9]+$`)
	gpuName = regexp.MustCompile(`^[A-Za-z0-9 ._+/()-]+$`)
)

// GPU is stat.sh's gpu fields, each with its leading comma, for the first
// GPU nvidia-smi lists (plan 281, FLEETGPU). With no nvidia-smi it is
// empty: a machine with no GPU has no gpu fields, never zeros. An
// nvidia-smi that fails, hangs past 5 s or prints anything but four
// fields of the expected shape gives no fields either, and a warning, as
// stat.sh prints it on stderr. Neither fails the stat: a wedged driver
// should not hide the machine's load.
func GPU(smi string) (string, string) {
	fields := "" // rule:gpuabsent
	if smi == "" {
		if p, err := exec.LookPath("nvidia-smi"); err == nil {
			smi = p
		} else {
			smi = "/usr/bin/nvidia-smi"
		}
	}
	if st, err := os.Stat(smi); err != nil || !st.Mode().IsRegular() || st.Mode().Perm()&0o111 == 0 {
		return fields, ""
	}
	warn := "buildbox-stat: " + smi + " gave no reading; no gpu fields"
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, smi, "--query-gpu=name,utilization.gpu,memory.used,memory.total", "--format=csv,noheader,nounits").Output()
	if err != nil {
		return "", warn
	}
	first, _, _ := strings.Cut(string(out), "\n")
	f := strings.Split(first, ",")
	if len(f) != 4 {
		return "", warn
	}
	for i := range f {
		f[i] = strings.Trim(f[i], " ")
	}
	name, util, used, total := f[0], f[1], f[2], f[3]
	if !digits.MatchString(util) || !digits.MatchString(used) || !digits.MatchString(total) || name == "" {
		return "", warn
	}
	if !gpuName.MatchString(name) { // rule:gpuname
		name = "unknown"
	}
	return fmt.Sprintf(`,"gpu_name":"%s","gpu_util_pct":%s,"gpu_mem_used_mib":%s,"gpu_mem_total_mib":%s`, name, util, used, total), ""
}

// meminfo is the value after a key, as `awk '$1 == "MemAvailable:" { print $2 }'`.
func meminfo(text, key string) string {
	var vals []string
	for _, line := range strings.Split(text, "\n") {
		if f := strings.Fields(line); len(f) > 1 && f[0] == key {
			vals = append(vals, f[1])
		}
	}
	return strings.Join(vals, "\n")
}

func ceilDiv(a, b uint64) uint64 { return a/b + boolInt(a%b != 0) }

func boolInt(b bool) uint64 {
	if b {
		return 1
	}
	return 0
}

// DiskFields is the three disk fields from statfs numbers, as
// `df -Pk` and `df -h --output=avail,pcent` print them: available KiB
// rounded up, available bytes as df -h renders them, and Use% ("-" where
// df prints one). Pure, so go test can hold it to df's formulas exactly,
// with no live disk moving under the comparison (burl-support, on S2).
func DiskFields(frsize, blocks, bfree, bavail uint64) (uint64, string, string) {
	kb := ceilDiv(bavail*frsize, 1024) // rule:kb
	pct, ok := UsedPct(blocks, bfree, bavail)
	if !ok {
		pct = "-"
	}
	return kb, HumanCeil(bavail * frsize), pct
}

// UsedPct is df's Use%: used / (used + available), rounded up, where used
// is total minus free. False where df prints "-".
func UsedPct(blocks, bfree, bavail uint64) (string, bool) {
	used := blocks - bfree
	nonroot := used + bavail
	if nonroot == 0 {
		return "", false
	}
	u100 := used * 100
	return fmt.Sprint(u100/nonroot + boolInt(u100%nonroot != 0)), true // rule:pct
}

// HumanCeil is `df -h`'s rendering of a byte count: gnulib's
// human_readable with autoscale, powers of 1024, one-letter suffixes and
// rounding up. One decimal below 10, none from 10; a value that rounds up
// to 1024 of a unit is 1.0 of the next.
func HumanCeil(amount uint64) string {
	const base = 1024
	suffixes := "KMGTPEZY"
	if amount < base {
		return fmt.Sprint(amount)
	}
	amt, tenths, rounding, exponent := amount, uint64(0), uint64(0), 0
	for {
		r10 := (amt%base)*10 + tenths
		r2 := (r10%base)*2 + (rounding >> 1)
		amt /= base
		tenths = r10 / base
		// gnulib's: what is left below the printed digit, as 0 (nothing),
		// 1 (under half), 2 (exactly half) or 3 (over half).
		if r2 < base {
			rounding = boolInt(r2 != 0) + boolInt(rounding != 0)
		} else {
			rounding = 2 + boolInt(base < r2+boolInt(rounding != 0))
		}
		exponent++
		if !(base <= amt && exponent < len(suffixes)) {
			break
		}
	}
	point := ""
	if amt < 10 {
		if 0 < rounding { // rule:ceil
			tenths++
			rounding = 0
			if tenths == 10 {
				amt++
				tenths = 0
			}
		}
		if amt < 10 {
			point = fmt.Sprintf(".%d", tenths)
			tenths, rounding = 0, 0
		}
	}
	if 0 < tenths+rounding {
		amt++
		if amt == base && exponent < len(suffixes) { // rule:carry
			exponent++
			amt, point = 1, ".0"
		}
	}
	return fmt.Sprintf("%d%s%c", amt, point, suffixes[exponent-1])
}

// Jobs is stat.sh's job list: one name per nixbld user with a process, in
// the order the users first appear. A user's name is the first store path
// its processes name, other than stdenv's own scripts, as <name> from
// /nix/store/<hash>-<name>, or "building". A name a JSON string would need
// escaped is shown as "building".
func Jobs(lines []string) []string {
	var order []string
	job := map[string]string{}
	seen := map[string]bool{}
	for _, line := range lines {
		f := strings.Fields(line)
		if len(f) == 0 || !strings.HasPrefix(f[0], "nixbld") { // rule:nixbld
			continue
		}
		u := f[0]
		if !seen[u] {
			seen[u] = true
			order = append(order, u)
		}
		if job[u] != "" {
			continue
		}
		for _, m := range store.FindAllString(" "+strings.Join(f[1:], " "), -1) {
			p := m[44:]
			if stdenv.MatchString(p) { // rule:stdenv
				continue
			}
			job[u] = p
			break
		}
	}
	out := make([]string, 0, len(order))
	for _, u := range order {
		j := job[u]
		if j == "" || !safe.MatchString(j) { // rule:safe
			j = "building"
		}
		out = append(out, j)
	}
	return out
}

// processes is one `user args...` line per process: PS's output when PS is
// set (word-split, as stat.sh's unquoted $ps_cmd), or else /proc read in
// pid order, as `ps -eo user:14,args` lists it.
func processes(in StatInputs) ([]string, error) {
	if in.PS != "" {
		argv := strings.Fields(in.PS)
		out, err := exec.Command(argv[0], argv[1:]...).Output()
		if err != nil {
			return nil, err
		}
		return strings.Split(string(out), "\n"), nil
	}
	proc := or(in.Proc, "/proc")
	ents, err := os.ReadDir(proc)
	if err != nil {
		return nil, err
	}
	var pids []int
	for _, e := range ents {
		if n, err := strconv.Atoi(e.Name()); err == nil {
			pids = append(pids, n)
		}
	}
	sort.Ints(pids)
	names := map[string]string{}
	var lines []string
	for _, pid := range pids {
		dir := filepath.Join(proc, strconv.Itoa(pid))
		uid, ok := euid(dir)
		if !ok {
			continue // gone
		}
		cmdline, err := os.ReadFile(filepath.Join(dir, "cmdline"))
		if err != nil {
			continue
		}
		args := strings.Join(strings.Split(strings.TrimRight(string(cmdline), "\x00"), "\x00"), " ")
		if args == "" {
			// No cmdline: a kernel thread or a zombie, which ps shows as
			// "[comm]" and "[comm] <defunct>". A nixbld zombie still counts
			// as a build to stat.sh, so it must here (burl-support, D1).
			comm, state, ok := commState(dir)
			if !ok {
				continue
			}
			args = "[" + comm + "]"
			if state == "Z" { // rule:zombie
				args += " <defunct>"
			}
		}
		name, ok := names[uid]
		if !ok {
			name = uid
			if u, err := user.LookupId(uid); err == nil {
				name = u.Username
			}
			names[uid] = name
		}
		lines = append(lines, name+" "+args)
	}
	return lines, nil
}

// euid is a process's effective uid, the second field of status's Uid:
// line, which is what ps's user column shows. Not the owner of
// /proc/<pid>, which the kernel makes root for a process that is not
// dumpable (burl-support, D2).
func euid(dir string) (string, bool) {
	status, err := os.ReadFile(filepath.Join(dir, "status"))
	if err != nil {
		return "", false
	}
	for _, line := range strings.Split(string(status), "\n") {
		if rest, ok := strings.CutPrefix(line, "Uid:"); ok {
			if f := strings.Fields(rest); len(f) > 1 {
				return f[1], true
			}
		}
	}
	return "", false
}

// commState is the command name and state from /proc/<pid>/stat, whose
// name sits in parentheses and may itself hold spaces or parentheses.
func commState(dir string) (string, string, bool) {
	stat, err := os.ReadFile(filepath.Join(dir, "stat"))
	if err != nil {
		return "", "", false
	}
	s := string(stat)
	open, end := strings.IndexByte(s, '('), strings.LastIndexByte(s, ')')
	if open < 0 || end < open {
		return "", "", false
	}
	rest := strings.Fields(s[end+1:])
	if len(rest) == 0 {
		return "", "", false
	}
	return s[open+1 : end], rest[0], true
}

// ReadLines is a small helper for tests and callers that hold text.
func ReadLines(text string) []string {
	var out []string
	sc := bufio.NewScanner(strings.NewReader(text))
	for sc.Scan() {
		out = append(out, sc.Text())
	}
	return out
}
