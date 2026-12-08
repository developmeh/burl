package run

import (
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/route"
)

// Plan 281, DESK-WAIT: with the AWS box reserved, a run waits for one of
// the desktop's locks instead of being refused, for at most its
// wait_timeout. A login at the desktop refuses before the wait and ends
// it during the wait: the desktop is never waited on while someone is
// logged in there.

// clock is a world clock the wait's sleeps move on. It fails the test
// once a run has slept more than limit times, so a wait with no end fails
// rather than hangs.
type clock struct {
	mu      sync.Mutex
	t       time.Time
	sleeps  int
	limit   int
	onFirst func()
}

func (c *clock) now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }

func (c *clock) sleep(t *testing.T) func(time.Duration) {
	return func(d time.Duration) {
		c.mu.Lock()
		c.t = c.t.Add(d)
		c.sleeps++
		n, f := c.sleeps, c.onFirst
		c.onFirst = nil
		c.mu.Unlock()
		if f != nil {
			f()
		}
		if n > c.limit {
			// The wait loop sleeps on the test goroutine, so this ends the test.
			t.Fatalf("still waiting after %d sleeps: the wait has no end", n)
		}
	}
}

// askSeq answers the gate's asks in turn, repeating the last answer.
type askSeq struct {
	fakeProbes
	mu      *sync.Mutex
	answers []string
	n       *int
}

func (a askSeq) Ask(config.Builder) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	i := *a.n
	*a.n++
	if i >= len(a.answers) {
		i = len(a.answers) - 1
	}
	return a.answers[i]
}

func asks(answers ...string) askSeq {
	return askSeq{mu: &sync.Mutex{}, answers: answers, n: new(int)}
}

func reserveBox(t *testing.T, w *World) {
	t.Helper()
	if err := reserve.Take(w.Cfg.SlotDir, reserve.Reservation{Builder: "aws", Owner: "paul-box-off",
		Reason: "off by default", Start: time.Now().Add(-time.Hour), MaxAge: 8760 * time.Hour}); err != nil {
		t.Fatal(err)
	}
}

// deskWorld is a boxbuild with the box reserved and the desktop's one
// lock held by another run.
func deskWorld(t *testing.T) (*World, *ran, *clockedLock) {
	t.Helper()
	w, r, _, _ := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveBox(t, w)
	c := &clock{t: time.Now(), limit: 2000}
	w.Now, w.Sleep = c.now, c.sleep(t)
	held := try(w.slot(route.LockName("deskcheck", 1, false)))
	if held == nil {
		t.Fatal("could not hold the desktop's lock")
	}
	t.Cleanup(func() { held.f.Close() })
	return w, r, &clockedLock{c, held}
}

type clockedLock struct {
	c    *clock
	held *lock
}

func TestARunWaitsForTheDesktopWhileTheBoxIsReserved(t *testing.T) {
	w, r, cl := deskWorld(t)
	cl.c.onFirst = func() { cl.held.f.Close() } // the other run ends
	stderr := w.Stderr.(interface{ String() string })
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr.String())
	}
	if !strings.Contains(stderr.String(), "all 1 of the desktop's lock(s) busy, waiting up to 7200 s (wait_timeout). Holders:") {
		t.Fatalf("the wait is not said:\n%s", stderr.String())
	}
	if nc := envOf(r.env, "NIX_CONFIG"); !strings.HasSuffix(nc, "store = ssh-ng://samuraipanzer@deskbox?ssh-key=/home/paulscoder/.ssh/deskbox_builder_ed25519") {
		t.Fatalf("not pinned to the desktop's store: %q", nc)
	}
}

func TestALoggedInDesktopIsRefusedAndNeverWaitedOn(t *testing.T) {
	w, r, cl := deskWorld(t)
	w.Probes = asks("busy session 3")
	stderr := w.Stderr.(interface{ String() string })
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr.String())
	}
	if !strings.Contains(stderr.String(), "someone is logged in there (session 3)") {
		t.Fatalf("no reason:\n%s", stderr.String())
	}
	if cl.c.sleeps != 0 {
		t.Fatalf("slept %d times: a logged-in desktop was waited on", cl.c.sleeps)
	}
}

func TestALoginDuringTheWaitEndsIt(t *testing.T) {
	w, r, _ := deskWorld(t)
	w.Probes = asks("free", "free", "busy session 3")
	stderr := w.Stderr.(interface{ String() string })
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr.String())
	}
	if !strings.Contains(stderr.String(), "the desktop became busy while this run waited for one of its locks (session 3); nothing was built") {
		t.Fatalf("no reason:\n%s", stderr.String())
	}
}

func TestTheDesktopWaitEndsAtItsWaitTimeout(t *testing.T) {
	w, r, cl := deskWorld(t)
	stderr := w.Stderr.(interface{ String() string })
	start := cl.c.now()
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr.String())
	}
	if !strings.Contains(stderr.String(), "waited 7200 s for one of the desktop's 1 lock(s), its wait_timeout; nothing was built") {
		t.Fatalf("no reason:\n%s", stderr.String())
	}
	if waited := cl.c.now().Sub(start); waited < 7200*time.Second || waited > 7220*time.Second {
		t.Fatalf("waited %v", waited)
	}
}

// The box's own wait has the same bound.
func TestTheBoxWaitEndsAtItsWaitTimeoutToo(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveDesk(t, w, time.Hour)
	c := &clock{t: time.Now(), limit: 2000}
	w.Now, w.Sleep = c.now, c.sleep(t)
	for i := 1; i <= 3; i++ {
		l := try(w.slot(route.LockName("boxcheck", i, false)))
		if l == nil {
			t.Fatal("could not hold a box lock")
		}
		t.Cleanup(func() { l.f.Close() })
	}
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if !strings.Contains(stderr.String(), "waited 7200 s for one of the AWS box's 3 lock(s), its wait_timeout; nothing was built") {
		t.Fatalf("no reason:\n%s", stderr)
	}
}

// A run that waited for the desktop and took its lock is watched as one
// routed there is: its watcher renews the desktop's lease.
func TestARunThatWaitedForTheDesktopIsWatched(t *testing.T) {
	w, r, cl := deskWorld(t)
	cl.c.limit = 1 << 30 // the watcher sleeps on its own goroutine, many times
	cl.c.onFirst = func() { cl.held.f.Close() }
	held := make(chan struct{}, 1)
	w.Hold = func(config.Builder) string {
		select {
		case held <- struct{}{}:
		default:
		}
		return "free"
	}
	w.Exec = func(a, e []string, _ []*os.File) int {
		r.argv, r.env, r.called = a, e, true
		select {
		case <-held:
		case <-time.After(5 * time.Second):
			t.Error("the run's watcher never sent hold")
		}
		return 0
	}
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d", rc)
	}
}
