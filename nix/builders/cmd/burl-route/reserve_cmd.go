package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/route"
)

// waitRefusal is why `--wait` cannot go with this max age, or "" (plan
// 281, RESERVESTARVE). A wait as long as the reservation's own max age
// would end on a reservation already expired, which every run treats as
// a question for its owner rather than as held.
func waitRefusal(wait, age time.Duration, force bool) string {
	if force || wait < age { // rule:waitunderage
		return ""
	}
	return fmt.Sprintf("--wait %s is not shorter than the max age %s, so the wait could outlast the reservation; give a shorter --wait or a longer max age", wait, age)
}

// defaultWait is the wait when `--wait` is not given: an hour, or half the
// max age when that is shorter, so a default never meets waitRefusal.
func defaultWait(age time.Duration) time.Duration {
	return min(time.Hour, age/2)
}

// drainDeps is what takeAndDrain reads from outside, so a test can drive
// it: the signals caught from before the reservation is taken, the runs
// in flight, the clock and the timer.
type drainDeps struct {
	stop     <-chan os.Signal
	inFlight func() []string
	now      func() time.Time
	after    func(time.Duration) <-chan time.Time
	stdout   io.Writer
	stderr   io.Writer
}

// takeAndDrain takes r, then waits up to wait for the runs that can still
// reach its builder (route.InFlight) to end, and answers the exit status
// (plan 281, RESERVESTARVE).
//
// The reservation is taken FIRST. From then every run that starts is
// pinned away from the builder, or refuses, because a run reads the
// reservations again with its lock held (internal/run, rule:runreread).
// Refusing while any run was in flight, as reserve did before, starved:
// in a busy fleet new runs kept starting, and two hours of retries were
// refused at every try.
//
// A reservation this command cannot hand over must not outlive it: at the
// deadline, or on a signal caught at any point after the reservation was
// taken, it is released, and only if the file is still the one taken
// here (reserve.ReleaseIf), so the release never ends somebody else's.
func takeAndDrain(cfg *config.Config, r reserve.Reservation, force bool, wait time.Duration, d drainDeps) int {
	switch err := reserve.Take(cfg.SlotDir, r); {
	case errors.Is(err, reserve.ErrHeld):
		rs, _ := reserve.Load(cfg.SlotDir)
		for _, held := range rs {
			if held.Builder == r.Builder {
				fmt.Fprintf(d.stderr, "burl-route: %s. Release it first if it is yours to end.\n", held.Describe(route.BuilderLabel(cfg, r.Builder), r.Start))
			}
		}
		return 2
	case err != nil:
		fmt.Fprintf(d.stderr, "burl-route: %v\n", err)
		return 2
	}
	label := route.BuilderLabel(cfg, r.Builder)
	say := "these runs read the reservations before it was taken and are not pinned away from it; nix may still hand their derivations to it"
	stopped := false
	pending := func() bool {
		select {
		case <-d.stop:
			stopped = true
		default:
		}
		return stopped
	}
	giveUp := func(why string, left []string) int {
		if err := reserve.ReleaseIf(cfg.SlotDir, r); err != nil { // rule:giveuprelease
			fmt.Fprintf(d.stderr, "burl-route: %v\n", err)
		}
		fmt.Fprintf(d.stderr, "burl-route: not reserved, and released: %s", why)
		if len(left) > 0 {
			fmt.Fprintf(d.stderr, "; %s:\n  %s\n  Reserve again with a longer --wait, or reserve anyway: burl-route reserve --force %s ...\n",
				say, strings.Join(left, "\n  "), reserve.Quote(r.Builder))
		} else {
			fmt.Fprintln(d.stderr)
		}
		return 2
	}

	at := d.inFlight()
	if pending() {
		return giveUp("it was stopped", at)
	}
	if len(at) > 0 && force {
		fmt.Fprintf(d.stderr, "burl-route: reserved without waiting (--force); %s:\n  %s\n", say, strings.Join(at, "\n  "))
	} else if len(at) > 0 {
		deadline := d.now().Add(wait)
		sleep := func(dur time.Duration) {
			select {
			case <-d.stop:
				stopped = true
			case <-d.after(dur):
			}
		}
		current := func() []string {
			if stopped {
				return at // the deadline below ends the wait
			}
			return d.inFlight()
		}
		clock := func() time.Time {
			if stopped {
				return deadline
			}
			return d.now()
		}
		fmt.Fprintf(d.stderr, "burl-route: %s is reserved; no run that starts now reaches it. Waiting up to %s for the runs that can still reach it:\n", label, wait)
		left := route.Drain(at, current, deadline, clock, sleep, 10*time.Second, func(w []string) {
			fmt.Fprintf(d.stderr, "  waiting on %d:\n    %s\n", len(w), strings.Join(w, "\n    "))
		})
		if len(left) > 0 {
			why := fmt.Sprintf("they were still running after %s", wait)
			if stopped {
				why = "the wait was stopped"
			}
			return giveUp(why, left)
		}
	}
	// A stop that arrived in the last poll asked for no reservation, even
	// though the runs it waited for had ended.
	if pending() {
		return giveUp("it was stopped", nil)
	}
	fmt.Fprintf(d.stdout, "%s\n", r.Describe(label, d.now()))
	return 0
}
