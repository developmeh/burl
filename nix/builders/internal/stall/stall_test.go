package stall

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

// out makes a regular file to be a run's stdout, as `> LOG` makes one.
func out(t *testing.T) *os.File {
	t.Helper()
	f, err := os.Create(filepath.Join(t.TempDir(), "LOG"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { f.Close() })
	return f
}

func sh(script string, stdout *os.File) *exec.Cmd {
	cmd := exec.Command("sh", "-c", script)
	cmd.Stdout, cmd.Stderr = stdout, stdout
	return cmd
}

// alive is whether pid still runs: a zombie, killed and waiting for its
// new parent to reap it, does not.
func alive(pid int) bool {
	raw, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/stat")
	if err != nil {
		return false
	}
	s := string(raw)
	i := strings.LastIndexByte(s, ')')
	return i >= 0 && i+2 < len(s) && s[i+2] != 'Z' && s[i+2] != 'X'
}

// The first arm: a command that stops writing is killed, with what it
// started, the line says when it stopped and what it said last, and the
// slot it held can be taken at once.
func TestStalledRunIsKilledAndItsSlotFreed(t *testing.T) {
	dir := t.TempDir()
	log := out(t)
	// The slot: a lock file held as World holds one, passed to the
	// command as World passes it, so the command's tree holds it too.
	slot := filepath.Join(dir, "boxcheck1")
	held, err := os.Create(slot)
	if err != nil {
		t.Fatal(err)
	}
	if err := syscall.Flock(int(held.Fd()), syscall.LOCK_EX); err != nil {
		t.Fatal(err)
	}
	pidfile := filepath.Join(dir, "grandchild")
	// A grandchild that inherits the lock and would outlive a kill of
	// the shell alone; 20 s, so the timer-removed mutant ends in 20 s.
	cmd := sh(`sleep 20 & echo $! >`+pidfile+`; echo "copying path '/nix/store/x' from 'ssh-ng://box'..."; wait`, log)
	cmd.ExtraFiles = []*os.File{held}
	var report bytes.Buffer
	w := Watch{Timeout: 1 * time.Second, Poll: 50 * time.Millisecond, Grace: 2 * time.Second, Out: log, Report: &report}

	stalled, err := w.Run(cmd)
	if !stalled {
		t.Fatalf("not stalled (err %v); report: %q", err, report.String())
	}
	line := report.String()
	if !regexp.MustCompile(`STALLED: no log write since \d\d:\d\d \(\d+ min\), last line: copying path '/nix/store/x' from 'ssh-ng://box'\.\.\.`).MatchString(line) {
		t.Fatalf("report: %q", line)
	}
	raw, err := os.ReadFile(pidfile)
	if err != nil {
		t.Fatal(err)
	}
	grandchild, _ := strconv.Atoi(strings.TrimSpace(string(raw)))
	if !alive(os.Getpid()) { // the ruler: it sees a live process
		t.Fatal("alive() does not see this test running")
	}
	if grandchild == 0 || alive(grandchild) {
		t.Fatalf("grandchild %d still alive after the kill", grandchild)
	}
	// The next waiter: our own hold let go, a fresh open of the slot
	// takes it without waiting only if nothing in the killed tree holds it.
	held.Close()
	next, err := os.Open(slot)
	if err != nil {
		t.Fatal(err)
	}
	defer next.Close()
	if err := syscall.Flock(int(next.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		t.Fatalf("slot still held after the stall kill: %v", err)
	}
}

// The control: a slow command that keeps writing is not touched, even
// when it writes only the inner log its output names, as `just check`
// writes nix's output to the file its `logs -> PATH` line gives.
func TestSlowRunWritingItsNamedLogIsUntouched(t *testing.T) {
	log := out(t)
	inner := filepath.Join(t.TempDir(), "burl-flake-check-XXXX.log")
	// 3 s of runtime against a 1 s timeout, writing the inner log every
	// 100 ms and the run's own output never again after the name.
	cmd := sh(`echo "logs  ->  `+inner+`"; i=0; while [ $i -lt 30 ]; do echo "building $i" >>`+inner+`; sleep 0.1; i=$((i+1)); done`, log)
	var report bytes.Buffer
	w := Watch{Timeout: 1 * time.Second, Poll: 50 * time.Millisecond, Out: log, Report: &report}
	stalled, err := w.Run(cmd)
	if stalled || err != nil {
		t.Fatalf("stalled %v, err %v; report: %q", stalled, err, report.String())
	}
	if want := "burl-buildslot: stall watchdog on: 1 s, watching 1 file(s)\n"; report.String() != want {
		t.Fatalf("report: %q, want only %q", report.String(), want)
	}
}

// A healthy silent phase shorter than the timeout, such as one large
// `copying path` that writes nothing while it copies, is not a stall.
func TestSilentPhaseUnderTheTimeoutIsNotAStall(t *testing.T) {
	log := out(t)
	cmd := sh(`echo "copying path '/nix/store/big' from 'ssh-ng://box'..."; sleep 0.5; echo copied`, log)
	var report bytes.Buffer
	w := Watch{Timeout: 2 * time.Second, Poll: 50 * time.Millisecond, Out: log, Report: &report}
	stalled, err := w.Run(cmd)
	if stalled || err != nil {
		t.Fatalf("stalled %v, err %v; report: %q", stalled, err, report.String())
	}
}

// Nothing to watch: stdout and stderr on a pipe. The run says so once and
// runs as it always did, in burl-route's own process group.
func TestNothingToWatchRunsUnwatched(t *testing.T) {
	r, wp, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	cmd := exec.Command("sh", "-c", `echo hi`)
	cmd.Stdout = wp
	var report bytes.Buffer
	w := Watch{Timeout: 1 * time.Second, Out: wp, Err: wp, Report: &report}
	stalled, err := w.Run(cmd)
	wp.Close()
	got := new(bytes.Buffer)
	_, _ = got.ReadFrom(r)
	if stalled || err != nil || got.String() != "hi\n" {
		t.Fatalf("stalled %v, err %v, output %q", stalled, err, got.String())
	}
	if !strings.Contains(report.String(), "stall watchdog off: no log file to watch") {
		t.Fatalf("report: %q", report.String())
	}
	if cmd.SysProcAttr != nil && cmd.SysProcAttr.Setpgid {
		t.Fatal("an unwatched run was moved to its own process group")
	}
}

// A zero timeout is off: one line says so and why, and the command runs as it always did.
func TestZeroTimeoutIsOff(t *testing.T) {
	log := out(t)
	var report bytes.Buffer
	w := Watch{Timeout: 0, Out: log, Report: &report}
	stalled, err := w.Run(sh(`sleep 0.2`, log))
	if want := "burl-buildslot: stall watchdog off: stall_timeout is 0\n"; report.String() != want {
		t.Fatalf("report %q, want %q", report.String(), want)
	}
	if stalled || err != nil {
		t.Fatalf("stalled %v, err %v, report %q", stalled, err, report.String())
	}
}

// An armed watchdog says so once, with its timeout and what it watches,
// so a log that goes silent shows whether the watchdog ever started. The
// same file given as stdout and stderr is one file.
func TestArmedWatchdogSaysWhatItWatches(t *testing.T) {
	log := out(t)
	var report bytes.Buffer
	w := Watch{Timeout: 1200 * time.Second, Poll: 50 * time.Millisecond, Out: log, Err: log, Report: &report}
	if _, err := w.Run(sh(`echo hi`, log)); err != nil {
		t.Fatal(err)
	}
	if want := "burl-buildslot: stall watchdog on: 1200 s, watching 1 file(s)\n"; report.String() != want {
		t.Fatalf("report %q, want %q", report.String(), want)
	}
	// Two different files are two.
	other := out(t)
	report.Reset()
	w = Watch{Timeout: 7 * time.Second, Poll: 50 * time.Millisecond, Out: log, Err: other, Report: &report}
	if _, err := w.Run(sh(`echo hi`, log)); err != nil {
		t.Fatal(err)
	}
	if want := "burl-buildslot: stall watchdog on: 7 s, watching 2 file(s)\n"; report.String() != want {
		t.Fatalf("report %q, want %q", report.String(), want)
	}
}
