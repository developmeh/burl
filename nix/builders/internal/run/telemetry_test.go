package run

import (
	"bytes"
	"os"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// telWorld is a boxcheck run on the example builders, with tracing on and
// a machine reading for every builder: the desktop has 30 GB free, the box
// 100 GB, the laptop 8 GB.
func telWorld(t *testing.T, kind string, rc int) (*World, *[]*telemetry.Trace) {
	t.Helper()
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	clock := newClock()
	shipped := &[]*telemetry.Trace{}
	w := &World{
		Cfg: cfg, Kind: kind, Argv: []string{"just", "check", "--flag"},
		Probes:  fakeProbes{},
		Answers: func(config.Builder) bool { return true },
		Hold:    func(config.Builder) string { return "free" },
		WOL:     func(config.Builder) error { return nil },
		Exec: func([]string, []string, []*os.File) int {
			clock.Sleep(90 * time.Second)
			return rc
		},
		Stderr: &bytes.Buffer{}, Now: clock.Now, Sleep: clock.Sleep,
		Pid: os.Getpid(), Start: "1", Pwd: "/home/u/repos/burl-lane-x", Proc: "/proc", BoxRepo: "/r",
		Trace: telemetry.New(clock.Now),
		Machine: func(b config.Builder) telemetry.MachineStat {
			gb := map[string]int64{"desktop": 30, "aws": 100, "laptop": 8}[b.Name]
			return telemetry.MachineStat{OK: true, MemAvailable: gb << 30, MemTotal: 64 << 30, Load1: 4, Age: 10 * time.Second}
		},
		SlotsHeld: func(paths []string) int { return len(paths) },
		Ship:      func(tr *telemetry.Trace) { *shipped = append(*shipped, tr) },
	}
	return w, shipped
}

func attrs(s *telemetry.Span) map[string]any {
	m := map[string]any{}
	for _, a := range s.Attrs {
		m[a.Key] = a.Val
	}
	return m
}

func spansNamed(tr *telemetry.Trace, name string) []*telemetry.Span {
	var out []*telemetry.Span
	for _, s := range tr.Spans() {
		if s.Name == name {
			out = append(out, s)
		}
	}
	return out
}

func builderOf(cfg *config.Config, name string) config.Builder {
	for _, b := range cfg.Builders {
		if b.Name == name {
			return b
		}
	}
	panic(name)
}

// Every desktop slot held: the desktop is passed over as slots_busy with
// its memory on the span, and the box takes the run. The root span carries
// the outcome. This is the case ROUTETEL exists to count.
func TestTelemetryRecordsADeskPassedOverForBusySlots(t *testing.T) {
	w, shipped := telWorld(t, "boxcheck", 0)
	desk := builderOf(w.Cfg, "desktop")
	for c := 1; c <= desk.Slots; c++ {
		l := try(w.slot(route.LockName(desk.Pool, c, false)))
		if l == nil {
			t.Fatal("could not hold a desk slot")
		}
		defer l.f.Close()
	}
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d: %s", rc, w.Stderr)
	}
	if len(*shipped) != 1 {
		t.Fatalf("shipped %d traces, want 1", len(*shipped))
	}
	tr := (*shipped)[0]
	cons := spansNamed(tr, "burl.route.consider")
	if len(cons) != 2 {
		t.Fatalf("%d consider spans, want the desktop and the box", len(cons))
	}
	d, a := attrs(cons[0]), attrs(cons[1])
	if d["burl.route.builder"] != "desktop" || d["burl.route.verdict"] != "slots_busy" {
		t.Fatalf("desktop: %v", d)
	}
	if d["burl.machine.mem_available_bytes"] != int64(30<<30) || d["burl.machine.slots"] != int64(desk.Slots) || d["burl.machine.slots_held"] != int64(desk.Slots) {
		t.Fatalf("desktop machine: %v", d)
	}
	if a["burl.route.builder"] != "aws" || a["burl.route.verdict"] != "taken" {
		t.Fatalf("box: %v", a)
	}
	root := spansNamed(tr, "burl.route.run")
	if len(root) != 1 {
		t.Fatalf("%d roots", len(root))
	}
	r := attrs(root[0])
	for k, v := range map[string]any{
		"burl.route.kind": "boxcheck", "burl.route.builder": "aws", "burl.route.slot": route.LockName(builderOf(w.Cfg, "aws").Pool, 1, false),
		"burl.route.outcome": "ran", "burl.route.exit_code": int64(0), "burl.route.command": "just check",
		"burl.route.worktree": "burl-lane-x", "burl.route.command_ms": int64(90_000), "burl.route.wait_ms": int64(0),
		"burl.machine.mem_available_bytes": int64(100 << 30),
	} {
		if r[k] != v {
			t.Errorf("root %s = %#v, want %#v", k, r[k], v)
		}
	}
	if root[0].Error {
		t.Error("a run that exited 0 is marked an error")
	}
	if !root[0].End.After(root[0].Start) {
		t.Error("the root span was not ended")
	}
}

// The desktop answering busy (someone logged in) is passed over as
// logged_in, and the busy reason, which can name a user, is not sent.
func TestTelemetryLoggedInKeepsNoReason(t *testing.T) {
	w, shipped := telWorld(t, "boxcheck", 0)
	w.Probes = &deskProbes{first: "busy paul on seat0", askAt: -1, pathAt: -1, clock: newClock()}
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d: %s", rc, w.Stderr)
	}
	tr := (*shipped)[0]
	d := attrs(spansNamed(tr, "burl.route.consider")[0])
	if d["burl.route.verdict"] != "logged_in" {
		t.Fatalf("%v", d)
	}
	for _, s := range tr.Spans() {
		for _, at := range s.Attrs {
			if str, ok := at.Val.(string); ok && bytes.Contains([]byte(str), []byte("paul")) {
				t.Fatalf("%s carries the busy reason: %s=%q", s.Name, at.Key, str)
			}
		}
	}
}

// A failing command is an error span with its exit code; a refused run is
// outcome refused, and is still shipped.
func TestTelemetryFailureAndRefusal(t *testing.T) {
	w, shipped := telWorld(t, "boxcheck", 3)
	if rc := w.Run(); rc != 3 {
		t.Fatalf("rc %d", rc)
	}
	r := spansNamed((*shipped)[0], "burl.route.run")[0]
	if !r.Error || attrs(r)["burl.route.exit_code"] != int64(3) {
		t.Fatalf("%+v", attrs(r))
	}

	w, shipped = telWorld(t, "boxbuild", 0)
	w.Argv = []string{"rm", "-rf", "/"} // not a shape a boxbuild runs
	if rc := w.Run(); rc != 2 {
		t.Fatalf("rc %d", rc)
	}
	r = spansNamed((*shipped)[0], "burl.route.run")[0]
	if a := attrs(r); a["burl.route.outcome"] != "refused" || a["burl.route.exit_code"] != int64(2) || !r.Error {
		t.Fatalf("%v", a)
	}
}

// A local build that waits for a slot records the wait and the slot it
// got, with the laptop's own reading.
func TestTelemetryLocalWait(t *testing.T) {
	w, shipped := telWorld(t, "build", 0)
	l := w.Cfg.Local()
	var held []*lock
	for i := 1; i <= l.Slots; i++ {
		h := try(w.slot(route.LockName(l.Pool, i, false)))
		held = append(held, h)
	}
	orig := w.Sleep
	w.Sleep = func(d time.Duration) {
		orig(d)
		if held[0] != nil {
			held[0].f.Close()
			held[0] = nil
		}
	}
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d", rc)
	}
	tr := (*shipped)[0]
	r := attrs(spansNamed(tr, "burl.route.run")[0])
	if r["burl.route.builder"] != "laptop" || r["burl.route.slot"] != route.LockName(l.Pool, 1, false) || r["burl.route.wait_ms"] != int64(10_000) {
		t.Fatalf("%v", r)
	}
	if r["burl.machine.mem_available_bytes"] != int64(8<<30) {
		t.Fatalf("%v", r)
	}
	if len(spansNamed(tr, "burl.route.wait")) != 1 {
		t.Fatal("no wait span")
	}
}

// Tracing off: no trace, nothing shipped, and stderr byte-identical to a
// traced run's (the parity harness compares it with the bash wrapper's).
func TestTelemetryOffChangesNothing(t *testing.T) {
	on, shipped := telWorld(t, "boxcheck", 0)
	on.Run()
	off, _ := telWorld(t, "boxcheck", 0)
	off.Trace, off.Ship = nil, func(*telemetry.Trace) { t.Fatal("shipped with tracing off") }
	off.Run()
	if on.Stderr.(*bytes.Buffer).String() != off.Stderr.(*bytes.Buffer).String() {
		t.Fatalf("stderr differs:\n%s\n---\n%s", on.Stderr, off.Stderr)
	}
	if len(*shipped) != 1 {
		t.Fatal("the traced run shipped nothing")
	}
}

// A box found stopped is woken: one wake span, answered, and its time on
// the root's wake_ms.
func TestTelemetryRecordsABoxWake(t *testing.T) {
	w, shipped := telWorld(t, "boxstore", 0)
	w.Argv = []string{"nix", "build", ".#x"}
	up := false
	w.Answers = func(config.Builder) bool { return up }
	w.WakeCommand = func(config.Builder, *os.File) error { w.Sleep(40 * time.Second); up = true; return nil }
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d: %s", rc, w.Stderr)
	}
	tr := (*shipped)[0]
	wakes := spansNamed(tr, "burl.route.wake")
	if len(wakes) != 1 || attrs(wakes[0])["burl.route.answered"] != true || attrs(wakes[0])["burl.route.builder"] != "aws" {
		t.Fatalf("wakes: %d %v", len(wakes), wakes)
	}
	if r := attrs(spansNamed(tr, "burl.route.run")[0]); r["burl.route.wake_ms"] != int64(40_000) {
		t.Fatalf("wake_ms %v", r["burl.route.wake_ms"])
	}
}
