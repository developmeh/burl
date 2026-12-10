package run

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
)

// Plan 1352, WAKEWAIT AC 2 to 5, on fakes: a clock that only Sleep moves,
// and a desktop whose ask and build path come up at chosen moments. Nothing
// here wakes, suspends or asks a real machine.

type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func newClock() *fakeClock { return &fakeClock{t: time.Unix(1_800_000_000, 0)} }

func (c *fakeClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *fakeClock) Sleep(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

func (c *fakeClock) since(start time.Time) time.Duration { return c.Now().Sub(start) }

// deskProbes is the desktop as a resuming machine: its ask answers `free`
// from askAt on, and its build path works from pathAt on, both counted from
// the clock's start. Until askAt, the first ask answers first (the route's
// look at it) and the rest answer nothing. The AWS box's spill probe passes;
// the desktop's times out when silent.
type deskProbes struct {
	fakeProbes
	clock         *fakeClock
	start         time.Time
	first         string        // the first ask's answer, "" for none
	askAt, pathAt time.Duration // -1: never
	silent        bool          // the desktop's spill probe times out
	awsSilent     bool          // the AWS box's does
	asks, paths   int
}

func (p *deskProbes) at(d time.Duration) bool { return d >= 0 && p.clock.since(p.start) >= d }

func (p *deskProbes) Ask(config.Builder) string {
	p.asks++
	if p.asks == 1 && p.first != "" {
		return p.first
	}
	if strings.HasPrefix(p.first, "busy") && p.askAt < 0 {
		return p.first
	}
	if p.at(p.askAt) {
		return "free"
	}
	return ""
}

func (p *deskProbes) Path(config.Builder) (bool, string) {
	p.paths++
	if p.at(p.pathAt) {
		return true, "Trusted: 1"
	}
	return false, "Connection timed out during banner exchange"
}

func (p *deskProbes) Spill(bs []config.Builder) []route.SpillResult {
	out := make([]route.SpillResult, len(bs))
	for i, b := range bs {
		switch {
		case b.Name == "desktop" && p.silent, b.Name == "aws" && p.awsSilent:
			out[i] = route.SpillResult{TimedOut: true}
		default:
			out[i] = route.SpillResult{OK: true}
		}
	}
	return out
}

type wakeWorld struct {
	w     *World
	p     *deskProbes
	clock *fakeClock
	out   *bytes.Buffer
	wols  int
	ran   int
}

func newWakeWorld(t *testing.T, kind string, p *deskProbes) *wakeWorld {
	t.Helper()
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	clock := newClock()
	p.clock, p.start = clock, clock.Now()
	ww := &wakeWorld{p: p, clock: clock, out: &bytes.Buffer{}}
	ww.w = &World{
		Cfg: cfg, Kind: kind, Argv: []string{"just", "check"},
		Probes:  p,
		Answers: func(config.Builder) bool { return true },
		Hold:    func(config.Builder) string { return "free" },
		WOL:     func(config.Builder) error { ww.wols++; return nil },
		Exec:    func([]string, []string, []*os.File) int { ww.ran++; return 0 },
		Stderr:  ww.out, Now: clock.Now, Sleep: clock.Sleep,
		Pid: os.Getpid(), Start: "1", Pwd: "/r", Proc: "/proc", BoxRepo: "/r",
	}
	return ww
}

func (ww *wakeWorld) desk() config.Builder {
	for _, b := range ww.w.Cfg.Remotes() {
		if b.Name == "desktop" {
			return b
		}
	}
	panic("no desktop")
}

func (ww *wakeWorld) missFile() string {
	return filepath.Join(ww.w.Cfg.SlotDir, ww.desk().NoAnswerFile)
}

// AC 2: the wait after a wake ends on a working build path, not on ask
// alone. The desktop answers free at 4 s and its path works at 10 s: the
// run takes it, and does not read "free but its build path fails".
func TestAWakeIsWaitedForUntilTheBuildPathWorks(t *testing.T) {
	p := &deskProbes{askAt: 4 * time.Second, pathAt: 10 * time.Second}
	ww := newWakeWorld(t, "boxcheck", p)
	if !ww.w.willTake(ww.desk(), nil) {
		t.Fatalf("the desktop was not taken: %q", ww.out)
	}
	if got := ww.clock.since(p.start); got < 10*time.Second || got > 14*time.Second {
		t.Fatalf("waited %v, want about the 10 s the path took", got)
	}
	if strings.Contains(ww.out.String(), "build path fails") {
		t.Fatalf("read as free-but-broken: %q", ww.out)
	}
	if _, err := os.Stat(ww.missFile()); err == nil {
		t.Fatal("a miss was remembered for a wake that worked")
	}
}

// AC 3: a wake whose build path never works says so honestly, remembers
// the miss, and uses the waiting builder. It never says "wedged" or the
// ask bound.
func TestASlowWakeSaysItWasASlowWake(t *testing.T) {
	p := &deskProbes{askAt: 4 * time.Second, pathAt: -1}
	ww := newWakeWorld(t, "boxcheck", p)
	waiter := ww.w.Cfg.Remotes()[len(ww.w.Cfg.Remotes())-1]
	if ww.w.willTake(ww.desk(), &waiter) {
		t.Fatal("a desktop with no build path was taken")
	}
	out := ww.out.String()
	for _, want := range []string{"the desktop was suspended and did not answer a build path within 120 s after a wake", "using the AWS box"} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in %q", want, out)
		}
	}
	for _, bad := range []string{"wedged", "within 10 s", "within 20 s", "build path fails"} {
		if strings.Contains(out, bad) {
			t.Fatalf("says %q: %q", bad, out)
		}
	}
	if _, err := os.Stat(ww.missFile()); err != nil {
		t.Fatalf("no miss remembered: %v", err)
	}
}

// AC 3: a desktop that never answers ask at all says the same.
func TestAWakeWithNoAnswerAtAllSaysItWasASlowWake(t *testing.T) {
	p := &deskProbes{askAt: -1, pathAt: -1}
	ww := newWakeWorld(t, "boxcheck", p)
	if ww.w.willTake(ww.desk(), nil) {
		t.Fatal("a silent desktop was taken")
	}
	if !strings.Contains(ww.out.String(), "was suspended and did not answer a build path within 120 s after a wake") || ww.wols != 1 {
		t.Fatalf("wols %d, out %q", ww.wols, ww.out)
	}
}

// AC 3: the remembered miss keeps its TTL and its message says it was a
// slow wake.
func TestARememberedMissSaysItWasASlowWake(t *testing.T) {
	p := &deskProbes{askAt: -1, pathAt: -1}
	ww := newWakeWorld(t, "boxcheck", p)
	ww.w.slowWake(ww.desk(), "")
	ww.out.Reset()
	ww.clock.Sleep(3 * time.Minute)
	if ww.w.willTake(ww.desk(), nil) || ww.wols != 0 {
		t.Fatalf("woken again inside its TTL: wols %d", ww.wols)
	}
	if !strings.Contains(ww.out.String(), "(a slow wake)") || !strings.Contains(ww.out.String(), "3 min ago") {
		t.Fatalf("out %q", ww.out)
	}
}

// AC 4 (b), (c): the AWS route finds the desktop's build path silent at its
// bound. The desktop is asleep (no answer), so the run wakes it, waits for
// a working path, and goes on: not refused, not sent elsewhere.
func TestASpillDesktopIsWokenAndWaitedFor(t *testing.T) {
	p := &deskProbes{first: "busy session 3", askAt: 6 * time.Second, pathAt: 12 * time.Second, silent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	if rc := ww.w.Run(); rc != 0 || ww.ran != 1 {
		t.Fatalf("rc %d, ran %d: %q", rc, ww.ran, ww.out)
	}
	if ww.wols != 1 || !strings.Contains(ww.out.String(), "Wake-on-LAN") {
		t.Fatalf("wols %d: %q", ww.wols, ww.out)
	}
	if strings.Contains(ww.out.String(), "Refused") {
		t.Fatalf("refused a desktop that came up: %q", ww.out)
	}
	if _, err := os.Stat(ww.missFile()); err == nil {
		t.Fatal("a miss was remembered for a wake that worked")
	}
}

// A desktop that answers free but whose path stays silent is waited for as
// well, with no wake packet (it is awake).
func TestASpillDesktopThatAnswersButHasNoPathYetIsWaitedFor(t *testing.T) {
	p := &deskProbes{first: "free", askAt: 0, pathAt: 8 * time.Second, silent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	// The route would take a free desktop, so its first look reads busy.
	ww.w.Probes = &routeSkips{deskProbes: p}
	if rc := ww.w.Run(); rc != 0 || ww.wols != 0 {
		t.Fatalf("rc %d, wols %d: %q", rc, ww.wols, ww.out)
	}
}

// routeSkips makes the route's first look at the desktop read busy, so the
// run takes the AWS box and the desktop is only a spill builder; every
// later look is the wrapped probes'.
type routeSkips struct {
	*deskProbes
	looked bool
}

func (r *routeSkips) Ask(b config.Builder) string {
	if !r.looked {
		r.looked = true
		return "busy session 3"
	}
	return r.deskProbes.Ask(b)
}

// AC 4 (d): no working path by wake_timeout is the kept refusal, with AC
// 3's message, the miss remembered, and nothing run or sent elsewhere.
func TestASpillDesktopThatNeverComesUpIsRefusedNotSpilled(t *testing.T) {
	p := &deskProbes{askAt: -1, pathAt: -1, silent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	ww.w.Probes = &routeSkips{deskProbes: p}
	if rc := ww.w.Run(); rc != 2 || ww.ran != 0 {
		t.Fatalf("rc %d, ran %d: %q", rc, ww.ran, ww.out)
	}
	out := ww.out.String()
	for _, want := range []string{"was suspended and did not answer a build path within 120 s after a wake", "Refused, not sent elsewhere"} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in %q", want, out)
		}
	}
	if strings.Contains(out, "did not answer within 10 s") {
		t.Fatalf("says the ask bound: %q", out)
	}
	if _, err := os.Stat(ww.missFile()); err != nil {
		t.Fatalf("no miss remembered: %v", err)
	}
	if ww.clock.since(p.start) > 120*time.Second+2*time.Duration(ww.desk().AskTimeout)*time.Second+5*time.Second {
		t.Fatalf("took %v", ww.clock.since(p.start))
	}
}

// AC 4 (a): someone logged in is the gate's refusal, not a wake. Refused as
// before, with the ask bound's message and no wake packet.
func TestASpillDesktopWithSomeoneLoggedInStaysRefused(t *testing.T) {
	p := &deskProbes{first: "busy session 3", askAt: -1, pathAt: -1, silent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	if rc := ww.w.Run(); rc != 2 || ww.wols != 0 || ww.ran != 0 {
		t.Fatalf("rc %d, wols %d, ran %d: %q", rc, ww.wols, ww.ran, ww.out)
	}
	if strings.Contains(ww.out.String(), "waiting up to") {
		t.Fatalf("waited for a desktop with someone logged in: %q", ww.out)
	}
	if !strings.Contains(ww.out.String(), "desktop did not answer within 10 s") {
		t.Fatalf("out %q", ww.out)
	}
}

// AC 4: a miss inside its TTL is not woken again by a spill probe either.
func TestASpillDesktopWithAFreshMissIsNotWokenAgain(t *testing.T) {
	p := &deskProbes{askAt: -1, pathAt: -1, silent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	// The route sees the cached miss and takes the AWS box; a busy look would
	// clear the miss, as a real answer does.
	ww.w.slowWake(ww.desk(), "")
	ww.out.Reset()
	if rc := ww.w.Run(); rc != 2 || ww.wols != 0 {
		t.Fatalf("rc %d, wols %d: %q", rc, ww.wols, ww.out)
	}
	if !strings.Contains(ww.out.String(), "(a slow wake)") {
		t.Fatalf("out %q", ww.out)
	}
}

// AC 4 (e): the AWS box, which has no gate, is refused as before when it is
// silent at its bound, within that bound, with no wake wait.
func TestASilentAWSBoxIsRefusedAtOnce(t *testing.T) {
	p := &deskProbes{askAt: 0, pathAt: 0, awsSilent: true}
	ww := newWakeWorld(t, "boxcheck", p)
	if rc := ww.w.Run(); rc != 2 || ww.ran != 0 {
		t.Fatalf("rc %d, ran %d: %q", rc, ww.ran, ww.out)
	}
	if !strings.Contains(ww.out.String(), "aws did not answer within 10 s") || ww.wols != 0 {
		t.Fatalf("wols %d: %q", ww.wols, ww.out)
	}
	if got := ww.clock.since(p.start); got > 15*time.Second {
		t.Fatalf("took %v", got)
	}
}
