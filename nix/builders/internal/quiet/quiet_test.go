package quiet

import (
	"bytes"
	"os"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"burl/builders/internal/config"
)

// world is a slot dir of fake locks. A lock is held by another run
// (held[name], its holder line), by the window (taken[name]), or free. A
// holder leaving hands its lock to a window blocked on it, as the kernel
// hands a released flock to a waiter, so nothing else can take it in
// between; steal is a new run trying a free lock without waiting.
type world struct {
	mu      sync.Mutex
	held    map[string]string
	gone    map[string]chan struct{}
	waiting map[string]bool
	taken   map[string]bool
	ran     bool
	ranWith map[string]bool
	stderr  syncBuf
	stop    chan os.Signal
	t0      time.Time
}

type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) { s.mu.Lock(); defer s.mu.Unlock(); return s.b.Write(p) }
func (s *syncBuf) String() string              { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

type fakeLock struct {
	w    *world
	name string
}

func (l fakeLock) Release() { l.w.mu.Lock(); delete(l.w.taken, l.name); l.w.mu.Unlock() }

func newWorld() *world {
	return &world{held: map[string]string{}, gone: map[string]chan struct{}{}, waiting: map[string]bool{},
		taken: map[string]bool{}, stop: make(chan os.Signal, 1), t0: time.Now()}
}

func base(p string) string { return p[strings.LastIndex(p, "/")+1:] }

// hold makes name another run's, until leave.
func (w *world) hold(name, line string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.held[name] = line
	w.gone[name] = make(chan struct{})
}

// leave ends name's holder: a window blocked on it has it at once.
func (w *world) leave(name string) {
	w.mu.Lock()
	ch := w.gone[name]
	w.held[name] = ""
	if w.waiting[name] {
		w.taken[name] = true
	}
	w.mu.Unlock()
	close(ch)
}

// steal is a new run taking name if it is free: false when it is not.
func (w *world) steal(name string) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.held[name] != "" || w.taken[name] {
		return false
	}
	w.held[name] = "check 77 in /thief at T: a new run"
	return true
}

func (w *world) isTaken(name string) bool { w.mu.Lock(); defer w.mu.Unlock(); return w.taken[name] }

// scale: a test second is a millisecond of real time.
const scale = 1000

func (w *world) deps(rc int) Deps {
	return Deps{
		Try: func(path string) Lock {
			w.mu.Lock()
			defer w.mu.Unlock()
			n := base(path)
			if w.held[n] != "" || w.taken[n] {
				return nil
			}
			w.taken[n] = true
			return fakeLock{w, n}
		},
		Wait: func(path string) Lock {
			n := base(path)
			w.mu.Lock()
			ch := w.gone[n]
			w.waiting[n] = true
			w.mu.Unlock()
			if ch != nil {
				<-ch
			}
			w.mu.Lock()
			w.taken[n] = true
			w.mu.Unlock()
			return fakeLock{w, n}
		},
		Holder: func(path string) string { w.mu.Lock(); defer w.mu.Unlock(); return w.held[base(path)] },
		Now:    func() time.Time { return time.Unix(1_800_000_000, 0).Add(time.Since(w.t0) * scale) },
		After:  func(d time.Duration) <-chan time.Time { return time.After(d / scale) },
		Stop:   w.stop,
		Run: func() int {
			w.mu.Lock()
			defer w.mu.Unlock()
			w.ran = true
			w.ranWith = map[string]bool{}
			for k := range w.taken {
				w.ranWith[k] = true
			}
			return rc
		},
		Stderr: &w.stderr,
	}
}

// deskOf4 is the example config with the desktop at four slots, so a run
// holding one has three others to take.
func deskOf4(t *testing.T) *config.Config {
	t.Helper()
	c, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	c.SlotDir = "/slots"
	for i := range c.Builders {
		if c.Builders[i].Name == "desktop" {
			c.Builders[i].Slots = 4
		}
	}
	return c
}

func after(d time.Duration, f func()) { go func() { time.Sleep(d); f() }() }

// within runs a window and fails the test by name if it has not returned
// within real, so a window that never gives up fails here, named, instead
// of hanging the package until go test's own timeout.
func within(t *testing.T, real time.Duration, f func() int) int {
	t.Helper()
	done := make(chan int, 1)
	go func() { done <- f() }()
	select {
	case rc := <-done:
		return rc
	case <-time.After(real):
		t.Fatalf("the window had not returned after %v of real time: it does not end at its deadline or on a signal", real)
		return 0
	}
}

func TestOutsideARunTheCommandRunsAndNothingIsTaken(t *testing.T) {
	w := newWorld()
	if rc := Window(deskOf4(t), "", time.Hour, w.deps(7)); rc != 7 || !w.ran {
		t.Fatalf("rc %d, ran %v", rc, w.ran)
	}
	if len(w.ranWith) != 0 || !strings.Contains(w.stderr.String(), "not inside a routed run (no BURL_ROUTE_LOCK); nothing to quiet") {
		t.Fatalf("took %v; stderr %q", w.ranWith, w.stderr.String())
	}
}

func TestTheWindowTakesEveryOtherLockOfItsPoolThenRuns(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck1", "check 11 in /a at T: nix build x")
	w.hold("deskcheck3", "check 13 in /b at T: just check")
	after(20*time.Millisecond, func() { w.leave("deskcheck1") })
	after(40*time.Millisecond, func() { w.leave("deskcheck3") })
	rc := Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w.deps(0))
	if rc != 0 || !w.ran {
		t.Fatalf("rc %d, ran %v:\n%s", rc, w.ran, w.stderr.String())
	}
	if !w.ranWith["deskcheck1"] || !w.ranWith["deskcheck3"] || !w.ranWith["deskcheck4"] || w.ranWith["deskcheck2"] {
		t.Fatalf("the command ran holding %v, want deskcheck1, 3 and 4", w.ranWith)
	}
	if w.isTaken("deskcheck1") || w.isTaken("deskcheck3") || w.isTaken("deskcheck4") {
		t.Fatal("still held after the command")
	}
	s := w.stderr.String()
	if !strings.Contains(s, "deskcheck1: check 11 in /a at T: nix build x") || !strings.Contains(s, "burl-route quiet: the desktop to itself after ") {
		t.Fatalf("stderr %q", s)
	}
}

// QUIET-HOLD: the window waits on every lock at once and keeps each the
// moment it frees, so a new run cannot take one between two tries, as it
// did on the desk (2026-12-08: p4b re-took deskcheck3 within the window's
// 10 s poll).
func TestALockFreedWhileTheWindowWaitsIsTheWindowsNotANewRuns(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck1", "check 11")
	w.hold("deskcheck3", "check 13")
	stolen := make(chan bool, 1)
	after(20*time.Millisecond, func() { w.leave("deskcheck3"); stolen <- w.steal("deskcheck3") })
	after(60*time.Millisecond, func() { w.leave("deskcheck1") })
	rc := Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w.deps(0))
	if s := <-stolen; s {
		t.Fatal("a new run took deskcheck3 after its holder left and before the window had it")
	}
	if rc != 0 || !w.ranWith["deskcheck3"] || !w.ranWith["deskcheck1"] {
		t.Fatalf("rc %d, ran holding %v:\n%s", rc, w.ranWith, w.stderr.String())
	}
}

func TestAtItsDeadlineTheWindowLetsGoNamesTheHoldersAndRunsUnquiet(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck4", "check 44 in /c at T: just check ui")
	rc := within(t, 2*time.Second, func() int { return Window(deskOf4(t), "/slots/deskcheck2", 60*time.Second, w.deps(3)) })
	if rc != 3 || !w.ran {
		t.Fatalf("rc %d, ran %v", rc, w.ran)
	}
	if len(w.ranWith) != 0 {
		t.Fatalf("an unquiet run still held %v: the locks it took must go back first", w.ranWith)
	}
	s := w.stderr.String()
	if !strings.Contains(s, "burl-route quiet: the desktop was not free of other runs within 60 s; running unquiet. Still held:") ||
		!strings.Contains(s, "deskcheck4: check 44 in /c at T: just check ui") {
		t.Fatalf("stderr %q", s)
	}
}

// A lock the window wins after its deadline goes straight back: it must not
// sit on a lock while the command runs unquiet, or after.
func TestALockWonAfterTheDeadlineGoesStraightBack(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck4", "check 44")
	within(t, 2*time.Second, func() int { return Window(deskOf4(t), "/slots/deskcheck2", 30*time.Second, w.deps(0)) })
	w.leave("deskcheck4")
	time.Sleep(20 * time.Millisecond)
	if w.isTaken("deskcheck4") {
		t.Fatal("a lock won after the deadline is still held")
	}
}

func TestASignalDuringTheWaitLetsGoAndRunsNothing(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck4", "check 44")
	after(20*time.Millisecond, func() { w.stop <- syscall.SIGTERM })
	rc := within(t, 2*time.Second, func() int { return Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w.deps(0)) })
	if rc != 143 || w.ran || w.isTaken("deskcheck1") || w.isTaken("deskcheck3") {
		t.Fatalf("rc %d, ran %v", rc, w.ran)
	}
}

func TestALockOfNoRemoteBuilderRunsUnquiet(t *testing.T) {
	w := newWorld()
	if rc := Window(deskOf4(t), "/slots/slot2", time.Hour, w.deps(0)); rc != 0 || !w.ran || len(w.ranWith) != 0 {
		t.Fatalf("rc %d, ran %v with %v", rc, w.ran, w.ranWith)
	}
	if !strings.Contains(w.stderr.String(), "BURL_ROUTE_LOCK=/slots/slot2 is no remote builder's lock; nothing to quiet") {
		t.Fatalf("stderr %q", w.stderr.String())
	}
}

// A one-slot builder has nothing else to take: the window is open at once,
// and so is one whose other locks are all free.
func TestAOneSlotBuilderIsAloneAtOnce(t *testing.T) {
	w := newWorld()
	c := deskOf4(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "desktop" {
			c.Builders[i].Slots = 1
		}
	}
	if rc := Window(c, "/slots/deskcheck1", time.Hour, w.deps(0)); rc != 0 || strings.Contains(w.stderr.String(), "waiting") {
		t.Fatalf("rc %d:\n%s", rc, w.stderr.String())
	}
	w2 := newWorld()
	if rc := Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w2.deps(0)); rc != 0 || len(w2.ranWith) != 3 || strings.Contains(w2.stderr.String(), "waiting") {
		t.Fatalf("free locks: rc %d, ran holding %v:\n%s", rc, w2.ranWith, w2.stderr.String())
	}
}

// A long wait says it is still waiting every 5 minutes, so the run's stall
// watchdog (20 minutes of no log write) does not take it for a dead run.
func TestALongWaitSaysItIsStillWaitingEveryFiveMinutes(t *testing.T) {
	w := newWorld()
	w.hold("deskcheck4", "check 44 in /c at T: just check ui")
	within(t, 3*time.Second, func() int { return Window(deskOf4(t), "/slots/deskcheck2", 11*time.Minute, w.deps(0)) })
	s := w.stderr.String()
	for _, n := range []string{"300", "600"} {
		if !strings.Contains(s, "burl-route quiet: still waiting after "+n+" s; still held:\n  deskcheck4: check 44") {
			t.Errorf("no still-waiting line at %s s:\n%s", n, s)
		}
	}
	if strings.Count(s, "still waiting after") != 2 {
		t.Errorf("%d still-waiting lines in 660 s, want 2:\n%s", strings.Count(s, "still waiting after"), s)
	}
}
