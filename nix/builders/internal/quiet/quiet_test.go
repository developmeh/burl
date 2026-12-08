package quiet

import (
	"bytes"
	"os"
	"strings"
	"syscall"
	"testing"
	"time"

	"burl/builders/internal/config"
)

// world is a slot dir of fake locks: held[name] is another run's holder
// line ("" when free); taken is what the window holds.
type world struct {
	held    map[string]string
	taken   map[string]bool
	now     time.Time
	sleeps  int
	onSleep func(n int)
	ran     bool
	ranWith map[string]bool // what the window held when the command ran
	stderr  bytes.Buffer
	stop    chan os.Signal
}

type fakeLock struct {
	w    *world
	name string
}

func (l fakeLock) Release() { delete(l.w.taken, l.name) }

func newWorld() *world {
	return &world{held: map[string]string{}, taken: map[string]bool{}, now: time.Unix(1_800_000_000, 0), stop: make(chan os.Signal, 1)}
}

func (w *world) deps(rc int) Deps {
	return Deps{
		Try: func(path string) Lock {
			n := path[strings.LastIndex(path, "/")+1:]
			if w.held[n] != "" || w.taken[n] {
				return nil
			}
			w.taken[n] = true
			return fakeLock{w, n}
		},
		Holder: func(path string) string { return w.held[path[strings.LastIndex(path, "/")+1:]] },
		Now:    func() time.Time { return w.now },
		Sleep: func(d time.Duration) {
			w.now = w.now.Add(d)
			w.sleeps++
			if w.onSleep != nil {
				w.onSleep(w.sleeps)
			}
			if w.sleeps > 1000 {
				panic("the wait has no end")
			}
		},
		Stop: w.stop,
		Run: func() int {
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
	w.held["deskcheck1"] = "check 11 in /a at T: nix build x"
	w.held["deskcheck3"] = "check 13 in /b at T: just check"
	w.onSleep = func(n int) { // the other runs end, one per try
		if n == 1 {
			w.held["deskcheck1"] = ""
		}
		if n == 2 {
			w.held["deskcheck3"] = ""
		}
	}
	rc := Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w.deps(0))
	if rc != 0 || !w.ran {
		t.Fatalf("rc %d, ran %v:\n%s", rc, w.ran, w.stderr.String())
	}
	if !w.ranWith["deskcheck1"] || !w.ranWith["deskcheck3"] || !w.ranWith["deskcheck4"] || w.ranWith["deskcheck2"] {
		t.Fatalf("the command ran holding %v, want deskcheck1, 3 and 4", w.ranWith)
	}
	if len(w.taken) != 0 {
		t.Fatalf("still held after the command: %v", w.taken)
	}
	if !strings.Contains(w.stderr.String(), "burl-route quiet: the desktop to itself after 20 s (its 3 other lock(s) taken)") {
		t.Fatalf("stderr %q", w.stderr.String())
	}
	if !strings.Contains(w.stderr.String(), "deskcheck1: check 11 in /a at T: nix build x") {
		t.Fatalf("the holders waited for are not named:\n%s", w.stderr.String())
	}
}

func TestAtItsDeadlineTheWindowLetsGoNamesTheHoldersAndRunsUnquiet(t *testing.T) {
	w := newWorld()
	w.held["deskcheck4"] = "check 44 in /c at T: just check ui"
	rc := Window(deskOf4(t), "/slots/deskcheck2", 60*time.Second, w.deps(3))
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

func TestASignalDuringTheWaitLetsGoAndRunsNothing(t *testing.T) {
	w := newWorld()
	w.held["deskcheck4"] = "check 44"
	w.onSleep = func(n int) {
		if n == 2 {
			w.stop <- syscall.SIGTERM
		}
	}
	rc := Window(deskOf4(t), "/slots/deskcheck2", time.Hour, w.deps(0))
	if rc != 143 || w.ran || len(w.taken) != 0 {
		t.Fatalf("rc %d, ran %v, still held %v", rc, w.ran, w.taken)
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

// A one-slot builder has nothing else to take: the window is open at once.
func TestAOneSlotBuilderIsAloneAtOnce(t *testing.T) {
	w := newWorld()
	c := deskOf4(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "desktop" {
			c.Builders[i].Slots = 1
		}
	}
	if rc := Window(c, "/slots/deskcheck1", time.Hour, w.deps(0)); rc != 0 || w.sleeps != 0 {
		t.Fatalf("rc %d, slept %d", rc, w.sleeps)
	}
}

// A long wait says it is still waiting every 5 minutes, so the run's stall
// watchdog (20 minutes of no log write) does not take it for a dead run.
func TestALongWaitSaysItIsStillWaitingEveryFiveMinutes(t *testing.T) {
	w := newWorld()
	w.held["deskcheck4"] = "check 44 in /c at T: just check ui"
	Window(deskOf4(t), "/slots/deskcheck2", 11*time.Minute, w.deps(0))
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
