// Package quiet is `burl-route quiet` (plan 281, PERF-QUIET-B'): a run's
// command that needs its builder to itself, briefly, takes every other
// lock of the pool its run holds, waiting while their holders finish,
// runs, and lets them go. The perf gate uses it: on a shared builder,
// load moves the gate's timings more than most changes do.
//
// It is not a reservation. `burl-route reserve` drains every run that can
// reach its builder, and a command inside a run is one of them, so a
// reserve from inside a run waits on itself. A run names its own lock in
// BURL_ROUTE_LOCK (internal/run), and the window takes the others.
package quiet

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// Lock is a lock the window holds.
type Lock interface{ Release() }

// Deps is everything Window reads from outside, so a test can drive it.
type Deps struct {
	// Try takes path's lock without waiting, or answers nil.
	Try func(path string) Lock
	// Wait takes path's lock, waiting as long as its holder keeps it (a
	// blocking flock), or answers nil if it cannot.
	Wait func(path string) Lock
	// Holder is a lock file's holder line, for the waiting message.
	Holder func(path string) string
	Now    func() time.Time
	// After is time.After, on the window's clock.
	After func(time.Duration) <-chan time.Time
	// Stop delivers a signal caught while the window waits.
	Stop <-chan os.Signal
	// Run runs the command and answers its exit status.
	Run    func() int
	Stderr io.Writer
	// Trace, when set, gets the window's span (never content).
	Trace *telemetry.Trace
}

// beat is how often a long wait says it is still waiting: the run's stall
// watchdog takes 20 minutes with no log write for a dead run.
const beat = 5 * time.Minute

// got is one lock a wait won.
type got struct {
	path string
	lock Lock
}

// Window takes every other lock of own's pool, for up to wait, then runs
// the command and answers its status. The locks free now are taken at
// once; the window then waits on every other one at the same time (a
// blocking flock each) and keeps each the moment its holder lets go, so a
// new run cannot take a freed lock from it between two tries (QUIET-HOLD;
// the 10 s poll before lost one that way on the desk, 2026-12-08). At the
// deadline it lets go of what it took, names the holders left, and runs
// the command unquiet; a lock won after that goes straight back. A signal
// while it waits lets go and runs nothing (128 + the signal). Outside a
// run (own "") or for a lock of no remote builder, the command runs and
// nothing is taken.
func Window(cfg *config.Config, own string, wait time.Duration, d Deps) int {
	span := d.Trace.Start("burl.route.quiet.window")
	end := func(verdict string, rc int) int {
		span.Set("burl.route.quiet.verdict", verdict)
		span.Set("burl.route.quiet.exit", rc)
		d.Trace.End(span)
		return rc
	}
	if own == "" { // rule:quietnorun
		fmt.Fprintln(d.Stderr, "burl-route quiet: not inside a routed run (no BURL_ROUTE_LOCK); nothing to quiet")
		return end("no_run", d.Run())
	}
	b, others := poolOf(cfg, own)
	if b == nil { // rule:quietnobuilder
		fmt.Fprintf(d.Stderr, "burl-route quiet: BURL_ROUTE_LOCK=%s is no remote builder's lock; nothing to quiet\n", own)
		return end("unknown_lock", d.Run())
	}
	span.Set("burl.route.builder", b.Name)
	span.Set("burl.route.quiet.others", len(others))
	label := route.BuilderLabel(cfg, b.Name)
	start := d.Now()

	// taken is the window's, under mu with done: a wait that wins after
	// the window has given up (done) lets its lock go at once.
	var mu sync.Mutex
	taken := map[string]Lock{}
	done := false
	giveUp := func() {
		mu.Lock()
		done = true
		for p, l := range taken {
			l.Release()
			delete(taken, p)
		}
		mu.Unlock()
	}
	for _, p := range others {
		if l := d.Try(p); l != nil {
			taken[p] = l
		}
	}
	won := make(chan got, len(others))
	// Read before any wait starts: the waits write taken.
	var busy []string
	for _, p := range others {
		if taken[p] == nil {
			busy = append(busy, p)
		}
	}
	left := len(busy) // rule:quietall
	if left > 0 {
		fmt.Fprintf(d.Stderr, "burl-route quiet: waiting up to %d s for %s's other runs to end:\n%s", int(wait.Seconds()), label, held(others, taken, d.Holder))
		for _, p := range busy {
			go func(p string) {
				l := d.Wait(p)
				mu.Lock()
				defer mu.Unlock()
				if l == nil {
					return
				}
				if done { // rule:quietlate
					l.Release()
					return
				}
				taken[p] = l
				won <- got{p, l}
			}(p)
		}
	}
	deadline := d.After(wait)
	beatC := d.After(beat)
	beats := 0
	for left > 0 {
		select {
		case <-won:
			left--
		case <-deadline: // rule:quietdeadline
			mu.Lock()
			still := held(others, taken, d.Holder)
			mu.Unlock()
			giveUp()
			fmt.Fprintf(d.Stderr, "burl-route quiet: %s was not free of other runs within %d s; running unquiet. Still held:\n%s", label, int(wait.Seconds()), still)
			span.Set("burl.route.quiet.waited_s", int(d.Now().Sub(start).Seconds()))
			return end("timed_out", d.Run())
		case <-beatC: // rule:quietbeat
			beats++
			beatC = d.After(beat)
			mu.Lock()
			still := held(others, taken, d.Holder)
			mu.Unlock()
			fmt.Fprintf(d.Stderr, "burl-route quiet: still waiting after %d s; still held:\n%s", beats*int(beat.Seconds()), still)
		case sig := <-d.Stop: // rule:quietstop
			giveUp()
			n := 15
			if s, ok := sig.(syscall.Signal); ok {
				n = int(s)
			}
			fmt.Fprintf(d.Stderr, "burl-route quiet: %v while waiting; let go of %s's locks, and ran nothing\n", sig, label)
			return end("stopped", 128+n)
		}
	}
	waited := int(d.Now().Sub(start).Seconds())
	span.Set("burl.route.quiet.waited_s", waited)
	fmt.Fprintf(d.Stderr, "burl-route quiet: %s to itself after %d s (its %d other lock(s) taken)\n", label, waited, len(others))
	rc := d.Run()
	giveUp()
	return end("alone", rc)
}

// poolOf is the remote builder whose pool own is a lock of, and the paths
// of that pool's other locks.
func poolOf(cfg *config.Config, own string) (*config.Builder, []string) {
	base := filepath.Base(own)
	for _, b := range cfg.Remotes() {
		for c := 1; c <= b.Slots; c++ {
			if route.LockName(b.Pool, c, false) != base {
				continue
			}
			var others []string
			for o := 1; o <= b.Slots; o++ {
				if o != c {
					others = append(others, filepath.Join(cfg.SlotDir, route.LockName(b.Pool, o, false)))
				}
			}
			b := b
			return &b, others
		}
	}
	return nil, nil
}

// held is the locks not yet taken, one "  name: holder" line each.
func held(others []string, taken map[string]Lock, holder func(string) string) string {
	var sb strings.Builder
	for _, p := range others {
		if taken[p] == nil {
			h := strings.TrimSpace(holder(p))
			if h == "" {
				h = "(no holder line)"
			}
			fmt.Fprintf(&sb, "  %s: %s\n", filepath.Base(p), h)
		}
	}
	return sb.String()
}
