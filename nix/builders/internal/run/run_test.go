package run

import (
	"bytes"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// fakeProc is a /proc with one live process, pid 4242, started at 777.
func fakeProc(t *testing.T) string {
	t.Helper()
	p := t.TempDir()
	if err := os.MkdirAll(filepath.Join(p, "4242"), 0o755); err != nil {
		t.Fatal(err)
	}
	// Field 2 holds a space and a ")", as a command name may.
	stat := "4242 (burl buildslot) x) S 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 777 19 20\n"
	if err := os.WriteFile(filepath.Join(p, "4242", "stat"), []byte(stat), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestStartOf(t *testing.T) {
	p := fakeProc(t)
	if got := StartOf(p, 4242); got != "777" {
		t.Fatalf("start %q, want 777", got)
	}
	if got := StartOf(p, 1); got != "" {
		t.Fatalf("a gone pid's start %q", got)
	}
}

// A holder line is checked against /proc: a gone pid says a child still
// holds the fd, a reused one that its holder is gone, a live one is
// printed as it stands, and a line with no pid as it stands.
func TestHolderOf(t *testing.T) {
	w := &World{Proc: fakeProc(t)}
	dir := t.TempDir()
	for _, c := range []struct{ line, want string }{
		{"4242 build in /r at D: nix build start=777", "4242 build in /r at D: nix build start=777"},
		{"check 4242 in /r at D: just check start=777", "check 4242 in /r at D: just check start=777"},
		{"4242 build in /r at D: nix build start=1", "4242 build in /r at D: nix build start=1 (pid reused; holder gone)"},
		{"999 build in /r at D: nix build start=777", "999 build in /r at D: nix build start=777 (pid gone; a child still holds the fd)"},
		{"4242 build in /r at D: nix build", "4242 build in /r at D: nix build"},
		{"someone", "someone"},
	} {
		f := filepath.Join(dir, "slot1")
		os.WriteFile(f, []byte(c.line+"\n"), 0o644)
		if got := w.holderOf(f); got != c.want {
			t.Errorf("%q: got %q, want %q", c.line, got, c.want)
		}
	}
	if got := w.holderOrUnknown(filepath.Join(dir, "missing")); got != "holder unknown" {
		t.Errorf("a missing lock file: %q", got)
	}
}

// A won lock's file is emptied before this run's line goes in, so a stale
// line from a run long gone is replaced, never appended to.
func TestClaimReplacesAStaleLine(t *testing.T) {
	f := filepath.Join(t.TempDir(), "slot1")
	os.WriteFile(f, []byte("999 build in /gone at D: old start=1\n"), 0o644)
	l := try(f)
	if l == nil {
		t.Fatal("not taken")
	}
	defer l.f.Close()
	(&World{Start: "5"}).claim(l, "42 build in /r at D: x")
	if got, _ := os.ReadFile(f); string(got) != "42 build in /r at D: x start=5\n" {
		t.Fatalf("%q", got)
	}
	// A second try on a held lock fails without touching the line.
	if try(f) != nil {
		t.Fatal("a held lock was taken twice")
	}
	if got, _ := os.ReadFile(f); string(got) != "42 build in /r at D: x start=5\n" {
		t.Fatalf("a waiter changed the line: %q", got)
	}
}

func awsBuilder() config.Builder {
	return config.Builder{Name: "aws", Answers: []string{"x"}, AskTimeout: 1, WakeCommand: []string{"up"}, WakeTimeout: 1}
}

// Two runs that find the box down at once share one wake: the second
// takes the boxup lock after the first, asks again, and finds it up.
func TestWakeBoxSharesOneWake(t *testing.T) {
	cfg := &config.Config{SlotDir: t.TempDir()}
	var mu sync.Mutex
	up, wakes := false, 0
	mk := func() *World {
		return &World{
			Cfg: cfg, Stderr: io.Discard, BoxRepo: "/r", Now: time.Now, Sleep: time.Sleep,
			Answers: func(config.Builder) bool { mu.Lock(); defer mu.Unlock(); return up },
			WakeCommand: func(config.Builder, *os.File) error {
				time.Sleep(300 * time.Millisecond)
				mu.Lock()
				wakes++
				up = true
				mu.Unlock()
				return nil
			},
		}
	}
	var wg sync.WaitGroup
	oks := make([]bool, 2)
	for i := range oks {
		wg.Add(1)
		go func() { defer wg.Done(); oks[i] = mk().wakeBox(awsBuilder()) }()
	}
	wg.Wait()
	if wakes != 1 || !oks[0] || !oks[1] {
		t.Fatalf("wakes %d, answered %v", wakes, oks)
	}
}

// A box that answers once the lock is taken is not woken, and says so in
// no message.
func TestWakeBoxAsksInsideTheLock(t *testing.T) {
	var out bytes.Buffer
	wakes := 0
	w := &World{
		Cfg: &config.Config{SlotDir: t.TempDir()}, Stderr: &out, BoxRepo: "/r", Now: time.Now, Sleep: time.Sleep,
		Answers:     func(config.Builder) bool { return true },
		WakeCommand: func(config.Builder, *os.File) error { wakes++; return nil },
	}
	if !w.wakeBox(awsBuilder()) || wakes != 0 || strings.Contains(out.String(), "waking") {
		t.Fatalf("wakes %d, out %q", wakes, out.String())
	}
}

// A holder line whose command itself holds " start=" (a just variable)
// is read at its last " start=", as the wrapper and slots.ts read it.
func TestHolderOfReadsTheLastStart(t *testing.T) {
	w := &World{Proc: fakeProc(t)}
	f := filepath.Join(t.TempDir(), "slot1")
	line := "4242 build in /r at D: just start=5 check start=777"
	os.WriteFile(f, []byte(line+"\n"), 0o644)
	if got := w.holderOf(f); got != line {
		t.Fatalf("a live holder read as %q", got)
	}
}

// fakeProbes is a desktop that answers free with a working path, and
// spill probes that all answer.
type fakeProbes struct{}

func (fakeProbes) Readable(string) bool               { return true }
func (fakeProbes) Ask(config.Builder) string          { return "free" }
func (fakeProbes) Path(config.Builder) (bool, string) { return true, "Trusted: 1" }
func (fakeProbes) Answers(config.Builder) bool        { return true }
func (fakeProbes) Age(string) (int64, bool)           { return 0, false }
func (fakeProbes) Held(string) bool                   { return false }
func (fakeProbes) JustOf(string) (string, string)     { return "/nix/store/x-just/bin/just", "" }
func (fakeProbes) Spill(bs []config.Builder) []route.SpillResult {
	return make([]route.SpillResult, len(bs))
}

// Stat has no reading: run reads the budget through World.Stat.
func (fakeProbes) Stat(config.Builder) telemetry.MachineStat { return telemetry.MachineStat{} }

// The run lets its lock go as soon as the command ends, even while its
// watcher is in the middle of waking the AWS box: the next run on the
// desktop must not wait for that wake (burl-support, F1 on S4a).
func TestTheLockGoesWhenTheCommandEnds(t *testing.T) {
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	w := &World{
		Cfg: cfg, Kind: "boxcheck", Argv: []string{"just", "check"},
		Probes:  fakeProbes{},
		Answers: func(config.Builder) bool { return false },
		// The desktop is busy at the watcher's first hold, so it wakes the
		// box, and the wake takes far longer than the command.
		Hold:        func(config.Builder) string { return "busy session 3" },
		WakeCommand: func(config.Builder, *os.File) error { time.Sleep(5 * time.Second); return nil },
		Exec: func([]string, []string, []*os.File) int {
			time.Sleep(300 * time.Millisecond)
			return 0
		},
		Stderr: io.Discard, Now: time.Now, Sleep: time.Sleep,
		Pid: os.Getpid(), Start: "1", Pwd: "/r", Proc: "/proc", BoxRepo: "/r",
	}
	start := time.Now()
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d", rc)
	}
	if el := time.Since(start); el > 2*time.Second {
		t.Fatalf("the run waited %v for its watcher's wake", el)
	}
	l := try(filepath.Join(cfg.SlotDir, "deskcheck1"))
	if l == nil {
		t.Fatal("the desktop's lock is still held after the run returned")
	}
	l.f.Close()
}

// The wake gets the boxup lock's file, held, so a wake that outlives its
// run keeps the lock, as the wrapper's inherited fd 7 does.
func TestTheWakeHoldsTheBoxupLock(t *testing.T) {
	cfg := &config.Config{SlotDir: t.TempDir()}
	held := false
	w := &World{
		Cfg: cfg, Stderr: io.Discard, BoxRepo: "/r", Now: time.Now, Sleep: time.Sleep,
		Answers: func(config.Builder) bool { return false },
		WakeCommand: func(_ config.Builder, lock *os.File) error {
			// Its own open file, and the lock is held: another try fails.
			held = lock != nil && lock.Name() == filepath.Join(cfg.SlotDir, "boxup") && try(filepath.Join(cfg.SlotDir, "boxup")) == nil
			return nil
		},
	}
	w.wakeBox(awsBuilder())
	if !held {
		t.Fatal("the wake was not handed the held boxup lock")
	}
}
