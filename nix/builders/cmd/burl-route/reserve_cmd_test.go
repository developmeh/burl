package main

import (
	"bytes"
	"os"
	"strings"
	"syscall"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
)

// Plan 281, RESERVESTARVE, after burl-support2's pass on 0f5fe895: the
// reserve command's give-ups, each with what it leaves behind.

var t0 = time.Date(2026, 11, 20, 3, 0, 0, 0, time.UTC)

type fixture struct {
	cfg            *config.Config
	r              reserve.Reservation
	stop           chan os.Signal
	clock          time.Time
	stdout, stderr bytes.Buffer
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	return &fixture{cfg: cfg, clock: t0, stop: make(chan os.Signal, 1),
		r: reserve.Reservation{Builder: "desktop", Owner: "burl-a", Reason: "perf sample", Start: t0, MaxAge: 8 * time.Hour}}
}

// run drives takeAndDrain with inFlight, and onSleep called at each poll
// before the fake clock moves on by it.
func (f *fixture) run(wait time.Duration, inFlight func() []string, onSleep func()) int {
	return takeAndDrain(f.cfg, f.r, false, wait, drainDeps{
		stop:     f.stop,
		inFlight: inFlight,
		now:      func() time.Time { return f.clock },
		after: func(d time.Duration) <-chan time.Time {
			if onSleep != nil {
				onSleep()
			}
			f.clock = f.clock.Add(d)
			c := make(chan time.Time, 1)
			c <- f.clock
			return c
		},
		stdout: &f.stdout, stderr: &f.stderr,
	})
}

func (f *fixture) held(t *testing.T) []reserve.Reservation {
	t.Helper()
	rs, err := reserve.Load(f.cfg.SlotDir)
	if err != nil {
		t.Fatal(err)
	}
	return rs
}

var oneRun = func() []string { return []string{"boxcheck1: check 41 in /r at D: just check start=101"} }

func TestAWaitAsLongAsTheMaxAgeIsRefused(t *testing.T) {
	if why := waitRefusal(8*time.Hour, 8*time.Hour, false); !strings.Contains(why, "not shorter than the max age") {
		t.Fatalf("waitRefusal(8h, 8h) = %q, want a refusal", why)
	}
	if why := waitRefusal(time.Hour, 8*time.Hour, false); why != "" {
		t.Fatalf("waitRefusal(1h, 8h) = %q, want none", why)
	}
	if why := waitRefusal(9*time.Hour, 8*time.Hour, true); why != "" {
		t.Fatalf("--force waits for nothing, so its --wait is not refused: %q", why)
	}
	// The default is never refused: an hour, or half a shorter max age.
	for age, want := range map[time.Duration]time.Duration{8 * time.Hour: time.Hour, time.Hour: 30 * time.Minute, 10 * time.Minute: 5 * time.Minute} {
		if got := defaultWait(age); got != want || waitRefusal(got, age, false) != "" {
			t.Fatalf("defaultWait(%s) = %s, want %s and not refused", age, got, want)
		}
	}
}

func TestAReservationIsGrantedOnceItsRunsEnd(t *testing.T) {
	f := newFixture(t)
	polls := 0
	runs := func() []string {
		if polls >= 2 {
			return nil
		}
		return oneRun()
	}
	if rc := f.run(time.Hour, runs, func() { polls++ }); rc != 0 {
		t.Fatalf("rc %d:\n%s", rc, f.stderr.String())
	}
	if rs := f.held(t); len(rs) != 1 || rs[0].Owner != "burl-a" {
		t.Fatalf("held = %+v, want burl-a's", rs)
	}
}

// Low 1: the deadline releases its own reservation only. Here the one it
// took is released by hand during the wait and the builder taken again by
// somebody else, whose reservation must survive the give-up.
func TestTheDeadlineLeavesSomebodyElsesReservation(t *testing.T) {
	f := newFixture(t)
	swapped := false
	swap := func() {
		if swapped {
			return
		}
		swapped = true
		if err := reserve.Release(f.cfg.SlotDir, "desktop"); err != nil {
			t.Fatal(err)
		}
		if err := reserve.Take(f.cfg.SlotDir, reserve.Reservation{Builder: "desktop", Owner: "burl-b", Reason: "mutation run", Start: t0.Add(time.Minute), MaxAge: time.Hour}); err != nil {
			t.Fatal(err)
		}
	}
	if rc := f.run(time.Minute, oneRun, swap); rc != 2 {
		t.Fatalf("rc %d, want 2 at the deadline:\n%s", rc, f.stderr.String())
	}
	if rs := f.held(t); len(rs) != 1 || rs[0].Owner != "burl-b" {
		t.Fatalf("held = %+v, want burl-b's to survive", rs)
	}
	if !strings.Contains(f.stderr.String(), "is not this one; left in place") {
		t.Fatalf("no word that the reservation there was left:\n%s", f.stderr.String())
	}
}

// ...and at the deadline with its own still there, it is released.
func TestTheDeadlineReleasesItsOwnReservation(t *testing.T) {
	f := newFixture(t)
	if rc := f.run(time.Minute, oneRun, nil); rc != 2 {
		t.Fatalf("rc %d, want 2:\n%s", rc, f.stderr.String())
	}
	if rs := f.held(t); len(rs) != 0 {
		t.Fatalf("held = %+v, want released", rs)
	}
	if !strings.Contains(f.stderr.String(), "boxcheck1: check 41") {
		t.Fatalf("the run it waited for is not named:\n%s", f.stderr.String())
	}
}

// Low 3: a signal caught before the drain starts, as the handler is now
// installed before Take, releases even with nothing in flight.
func TestASignalBeforeTheWaitReleases(t *testing.T) {
	f := newFixture(t)
	f.stop <- syscall.SIGINT
	if rc := f.run(time.Hour, func() []string { return nil }, nil); rc != 2 {
		t.Fatalf("rc %d, want 2:\n%s", rc, f.stderr.String())
	}
	if rs := f.held(t); len(rs) != 0 {
		t.Fatalf("held = %+v, want released", rs)
	}
}

// ...one during the wait releases at the next poll, naming the runs.
func TestASignalDuringTheWaitReleases(t *testing.T) {
	f := newFixture(t)
	f.r.MaxAge = 48 * time.Hour
	sent := false
	hup := func() {
		if !sent {
			sent = true
			f.stop <- syscall.SIGHUP
		}
	}
	// A wait so long that only the signal can end it inside the test.
	if rc := takeAndDrain(f.cfg, f.r, false, 24*time.Hour, drainDeps{
		stop: f.stop, inFlight: oneRun, now: func() time.Time { return f.clock },
		after:  func(time.Duration) <-chan time.Time { hup(); return make(chan time.Time) },
		stdout: &f.stdout, stderr: &f.stderr,
	}); rc != 2 {
		t.Fatalf("rc %d, want 2:\n%s", rc, f.stderr.String())
	}
	if rs := f.held(t); len(rs) != 0 {
		t.Fatalf("held = %+v, want released", rs)
	}
	if !strings.Contains(f.stderr.String(), "the wait was stopped") {
		t.Fatalf("no word that the wait was stopped:\n%s", f.stderr.String())
	}
}
