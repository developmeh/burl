package route

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/telemetry"
)

// fake is a world with fixed answers. Every call is counted, so a test can
// show what a decision did NOT ask.
type fake struct {
	keyOK    bool
	ask      string
	pathOK   bool
	pathLast string
	answers  bool
	missAge  int64 // seconds since the no-answer file was touched; -1: none
	held     map[string]bool
	calls    []string
	// spill is each builder's spill probe by name; absent is OK.
	spill   map[string]SpillResult
	spilled []string
	// just is JustOf's answer: a path, or "" for the refusal justWhy.
	just, justWhy string
	// stat is each builder's reading by name; absent is none.
	stat map[string]telemetry.MachineStat
}

func (f *fake) Readable(string) bool { f.calls = append(f.calls, "readable"); return f.keyOK }
func (f *fake) Ask(config.Builder) string {
	f.calls = append(f.calls, "ask")
	return f.ask
}
func (f *fake) Path(config.Builder) (bool, string) {
	f.calls = append(f.calls, "path")
	return f.pathOK, f.pathLast
}
func (f *fake) Answers(config.Builder) bool { f.calls = append(f.calls, "answers"); return f.answers }
func (f *fake) Age(string) (int64, bool)    { return f.missAge, f.missAge >= 0 }
func (f *fake) Held(p string) bool          { return f.held[filepath.Base(p)] }
func (f *fake) JustOf(string) (string, string) {
	f.calls = append(f.calls, "justof")
	return f.just, f.justWhy
}
func (f *fake) Stat(b config.Builder) telemetry.MachineStat {
	f.calls = append(f.calls, "stat")
	return f.stat[b.Name]
}
func (f *fake) Spill(bs []config.Builder) []SpillResult {
	out := make([]SpillResult, len(bs))
	for i, b := range bs {
		f.spilled = append(f.spilled, b.Name)
		r, ok := f.spill[b.Name]
		if !ok {
			r = SpillResult{OK: true}
		}
		out[i] = r
	}
	return out
}

func cfg(t *testing.T) *config.Config {
	t.Helper()
	c, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func free() *fake { return &fake{keyOK: true, ask: "free", pathOK: true, answers: true, missAge: -1} }

func line(p *Plan, key string) string {
	for _, l := range p.Lines {
		if strings.HasPrefix(l, key+": ") {
			return strings.TrimPrefix(l, key+": ")
		}
	}
	return ""
}

func decide(t *testing.T, f *fake, kind string, argv ...string) *Plan {
	t.Helper()
	return Decide(cfg(t), Request{Kind: kind, Argv: argv}, f)
}

func TestPreferenceOrderDesktopFirst(t *testing.T) {
	p := decide(t, free(), "boxcheck", "just", "check")
	if r := line(p, "route"); !strings.HasPrefix(r, "desktop pool=deskcheck lock=deskcheck1") {
		t.Fatalf("route = %q\n%s", r, strings.Join(p.Lines, "\n"))
	}
	if p.Exit != 0 || line(p, "fallback-wake") != "" {
		t.Fatalf("a desktop run asks nothing of aws: %v", p.Lines)
	}
}

func TestLoginGate(t *testing.T) {
	f := free()
	f.ask = "busy session 3 is a local login"
	p := decide(t, f, "boxcheck", "just", "check")
	if r := line(p, "route"); !strings.HasPrefix(r, "aws pool=boxcheck lock=boxcheck1") {
		t.Fatalf("route = %q", r)
	}
	if !strings.Contains(strings.Join(p.Lines, "\n"), "someone is logged in there (session 3 is a local login)") {
		t.Fatalf("no reason: %v", p.Lines)
	}
	for _, c := range f.calls {
		if c == "path" {
			t.Fatal("a busy desktop's build path was tried")
		}
	}
}

func TestFinishThenAWSWatcherAndHold(t *testing.T) {
	p := decide(t, free(), "boxcheck", "just", "check")
	w := line(p, "watch")
	if !strings.Contains(w, "every 15 s") || !strings.Contains(w, "wakes aws") || !strings.Contains(w, "for 60 s after a login") {
		t.Fatalf("watch = %q", w)
	}
	f := free()
	f.ask = "busy x"
	if w := line(decide(t, f, "boxcheck", "just", "check"), "watch"); w != "" {
		t.Fatalf("an aws run starts no watcher: %q", w)
	}
}

func TestDownBuilderIsWokenAndRefusedIfTheWakeFails(t *testing.T) {
	f := free()
	f.ask, f.answers = "busy x", false
	p := decide(t, f, "boxcheck", "just", "check")
	if !strings.HasPrefix(line(p, "fallback-wake"), "yes, aws by aws") || line(p, "on-wake-fail") == "" {
		t.Fatalf("%v", p.Lines)
	}
	// With no wake method, a down builder is refused outright.
	c := cfg(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "aws" {
			c.Builders[i].Wake = "none"
		}
	}
	p = Decide(c, Request{Kind: "boxcheck", Argv: []string{"just", "check"}}, f)
	if p.Exit != 2 || line(p, "exit") != "2" {
		t.Fatalf("exit %d: %v", p.Exit, p.Lines)
	}
	f.answers = true
	if p := decide(t, f, "boxcheck", "just", "check"); !strings.HasPrefix(line(p, "fallback-wake"), "no") {
		t.Fatalf("%v", p.Lines)
	}
}

func TestFeatureRouting(t *testing.T) {
	c := cfg(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "desktop" {
			c.Builders[i].Features = nil
		}
	}
	p := Decide(c, Request{Kind: "boxcheck", Argv: []string{"just", "check"}, Needs: []string{"burl-render-exact"}}, free())
	if r := line(p, "route"); !strings.HasPrefix(r, "aws") {
		t.Fatalf("a builder without the feature took it: %v", p.Lines)
	}
	p = Decide(c, Request{Kind: "boxcheck", Argv: []string{"just", "check"}, Needs: []string{"no-such-feature"}}, free())
	if p.Exit != 2 {
		t.Fatalf("no builder has it, yet exit %d: %v", p.Exit, p.Lines)
	}
}

func TestNoAnswerWakesOnceThenIsRemembered(t *testing.T) {
	f := free()
	f.ask = ""
	p := decide(t, f, "boxcheck", "just", "check")
	if line(p, "route") != "wake desktop" || !strings.Contains(line(p, "wake"), "6c02e041fb95") || !strings.HasPrefix(line(p, "if-no-answer"), "aws") {
		t.Fatalf("%v", p.Lines)
	}
	f.missAge = 120
	p = decide(t, f, "boxcheck", "just", "check")
	if r := line(p, "route"); !strings.HasPrefix(r, "aws") || !strings.Contains(strings.Join(p.Lines, "\n"), "did not answer a wake 2 min ago") {
		t.Fatalf("%v", p.Lines)
	}
	f.missAge = 601
	if r := line(decide(t, f, "boxcheck", "just", "check"), "route"); r != "wake desktop" {
		t.Fatalf("a stale miss still suppressed the wake: %q", r)
	}
}

func TestBrokenBuildPath(t *testing.T) {
	f := free()
	f.pathOK, f.pathLast = false, "Failed to inhibit: Access denied"
	p := decide(t, f, "boxcheck", "just", "check")
	if !strings.HasPrefix(line(p, "route"), "aws") || !strings.Contains(strings.Join(p.Lines, "\n"), "free, but its build path fails (Failed to inhibit: Access denied)") {
		t.Fatalf("%v", p.Lines)
	}
}

func TestDesktopLockIsTriedNeverWaited(t *testing.T) {
	f := free()
	f.held = map[string]bool{"deskcheck1": true}
	if r := line(decide(t, f, "boxcheck", "just", "check"), "route"); !strings.HasPrefix(r, "aws pool=boxcheck lock=boxcheck1") {
		t.Fatalf("route = %q", r)
	}
	f.held = map[string]bool{"boxcheck1": true, "boxcheck2": true, "boxcheck3": true}
	if r := line(decide(t, f, "boxcheck", "just", "check"), "route"); !strings.HasPrefix(r, "desktop") {
		t.Fatalf("a full aws pool held up a free desktop: %q", r)
	}
	f.ask = "busy x"
	if r := line(decide(t, f, "boxcheck", "just", "check"), "route"); r != "aws pool=boxcheck lock=wait" {
		t.Fatalf("route = %q", r)
	}
}

func TestNoKeyNeverAsks(t *testing.T) {
	f := free()
	f.keyOK = false
	p := decide(t, f, "boxcheck", "just", "check")
	for _, c := range f.calls {
		if c == "ask" {
			t.Fatal("asked with no key")
		}
	}
	if !strings.HasPrefix(line(p, "route"), "aws") {
		t.Fatalf("%v", p.Lines)
	}
}

func TestShapes(t *testing.T) {
	cases := []struct {
		argv string
		want string // the rewritten command, or "refuse"
	}{
		{"nix build .#checks.x86_64-linux.burl-lint", "nix build .#checks.x86_64-linux.burl-lint --max-jobs 0"},
		{"nix build -Lj2 .#x", "nix build -Lj2 .#x --max-jobs 0"},
		{"nix flake check", "nix flake check --max-jobs 0"},
		{"just check backend", "just check backend"},
		// Plan 281 slice 2: check-commit makes check's nix calls in a worktree of a
		// commit, so it routes as check does. A look-alike is still refused.
		{"just check-commit", "just check-commit"},
		{"just check-commit 1ef87e1c ui", "just check-commit 1ef87e1c ui"},
		{"nix develop -c just check-commit HEAD repo", "nix develop --max-jobs 0 -c just check-commit HEAD repo"},
		{"just checkx", "refuse"},
		{"just spec", "refuse"},
		{"nix develop -j4 -c just check", "nix develop -j4 --max-jobs 0 -c just check"},
		{"nix develop .#x --command just check ui", "nix develop .#x --max-jobs 0 --command just check ui"},
		{"nix develop -c just check -- x", "nix develop --max-jobs 0 -c just check -- x"},
		{"nix build -- .#x", "refuse"},
		{"nix develop -- -c just check", "refuse"},
		{"nix develop -c make check -c just check", "refuse"},
		{"make check", "refuse"},
		{"nix", "refuse"},
		{"", "refuse"},
	}
	for _, tc := range cases {
		got, why := Shape(strings.Fields(tc.argv))
		g := strings.Join(got, " ")
		if why != "" {
			g = "refuse"
		}
		if g != tc.want {
			t.Errorf("Shape(%q) = %q, want %q", tc.argv, g, tc.want)
		}
	}
	// A boxcheck has no shape rule: the wrapper runs whatever it is given.
	if p := decide(t, free(), "boxcheck", "make", "check"); p.Exit != 0 || line(p, "command") != "make check" {
		t.Fatalf("%v", p.Lines)
	}
	if p := decide(t, free(), "boxbuild", "make", "check"); p.Exit != 2 {
		t.Fatalf("%v", p.Lines)
	}
}

func TestLocalKinds(t *testing.T) {
	p := decide(t, free(), "build", "nix", "build", ".#x")
	if r := line(p, "route"); r != "laptop pool=slot order=slot1,slot2,slot3,slot4 lock=slot1" {
		t.Fatalf("route = %q", r)
	}
	f := free()
	f.held = map[string]bool{"slot4": true}
	p = decide(t, f, "check", "just", "check")
	if r := line(p, "route"); r != "laptop pool=slot order=slot4,slot3,slot2,slot1 lock=slot3" || line(p, "check-lock") != "check" {
		t.Fatalf("%v", p.Lines)
	}
	f.held = map[string]bool{"check": true}
	if l := line(decide(t, f, "check", "just", "check"), "check-lock"); l != "wait" {
		t.Fatalf("check-lock = %q", l)
	}
}

// Held finds a flock through the holder's fdinfo and never opens the file.
func TestHeldReadsFdinfo(t *testing.T) {
	dir := t.TempDir()
	lock := filepath.Join(dir, "boxcheck1")
	if err := os.WriteFile(lock, nil, 0o644); err != nil {
		t.Fatal(err)
	}
	if (Live{}).Held(lock) {
		t.Fatal("an unlocked file read as held")
	}
	// Take a flock in this process and read it back off /proc.
	f, err := os.OpenFile(lock, os.O_RDWR, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if err := flock(f); err != nil {
		t.Skipf("no flock here: %v", err)
	}
	if !(Live{}).Held(lock) {
		t.Fatal("a held flock read as free")
	}
	if (Live{}).Held(filepath.Join(dir, "nonexistent")) {
		t.Fatal("a missing file read as held")
	}
	other := filepath.Join(dir, "boxcheck2")
	os.WriteFile(other, nil, 0o644)
	if (Live{}).Held(other) {
		t.Fatal("an unlocked file read as held")
	}
}

// ROUTEPIN's fail-fast, reported (S3 AC 7a): a run that takes a route
// probes every OTHER remote builder nix may spill onto, each with a bound,
// and says which did not answer. The exit line stays last.
func TestSpillProbesTheOtherBuilders(t *testing.T) {
	f := free()
	f.spill = map[string]SpillResult{"aws": {TimedOut: true}}
	p := decide(t, f, "boxcheck", "just", "check")
	if line(p, "route") != "desktop pool=deskcheck lock=deskcheck1" {
		t.Fatalf("route: %q", line(p, "route"))
	}
	if strings.Join(f.spilled, ",") != "aws" {
		t.Fatalf("spill probed %v, want aws alone (not the route's own builder)", f.spilled)
	}
	if want := "aws did not answer within 10 s; nix may hand it derivations and hang on them (ROUTEPIN)"; line(p, "spill") != want {
		t.Fatalf("spill: %q, want %q", line(p, "spill"), want)
	}
	if last := p.Lines[len(p.Lines)-1]; last != "exit: 0" || p.Exit != 0 {
		t.Fatalf("last line %q exit %d: a spill report never changes the exit", last, p.Exit)
	}

	f = free()
	f.ask = "busy session 3"
	f.spill = map[string]SpillResult{"desktop": {Last: "Failed to inhibit: Access denied"}}
	p = decide(t, f, "boxcheck", "just", "check")
	if strings.Join(f.spilled, ",") != "desktop" {
		t.Fatalf("an aws route probed %v, want desktop", f.spilled)
	}
	if want := "desktop fails within its 10-s bound (Failed to inhibit: Access denied); nix gets an error from it, not a hang"; line(p, "spill") != want {
		t.Fatalf("spill: %q", line(p, "spill"))
	}
}

func TestSpillOnlyOnARunThatGoes(t *testing.T) {
	f := free()
	p := decide(t, f, "boxbuild", "make", "check")
	if p.Exit != 2 || len(f.spilled) != 0 || line(p, "spill") != "" {
		t.Fatalf("a refused run probed %v (exit %d)", f.spilled, p.Exit)
	}
	f = free()
	p = decide(t, f, "check", "just", "check")
	if len(f.spilled) != 0 {
		t.Fatalf("a laptop run probed %v", f.spilled)
	}
	// Refused after the builders were tried: the desktop busy, aws down
	// with no wake method. The refusals above end before any builder is
	// tried; this one passes through the same code a run that goes does.
	c := cfg(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "aws" {
			c.Builders[i].Wake = "none"
		}
	}
	f = free()
	f.ask, f.answers = "busy session 3", false
	p = Decide(c, Request{Kind: "boxcheck", Argv: []string{"just", "check"}}, f)
	if p.Exit != 2 {
		t.Fatalf("the setup did not refuse: exit %d %v", p.Exit, p.Lines)
	}
	if len(f.spilled) != 0 || line(p, "spill") != "" {
		t.Fatalf("a run refused at aws probed %v: %v", f.spilled, p.Lines)
	}
}

// The bound is real: a probe whose command holds its output open past
// ask_timeout (an ssh silent at the banner, its ProxyCommand a child) is
// killed and reads as timed out, within the bound and the 1-s wait delay.
func TestSpillProbeIsBounded(t *testing.T) {
	b := config.Builder{Name: "wedged", Answers: []string{"sh", "-c", "sleep 30 & echo connecting; wait"}, AskTimeout: 1}
	start := time.Now()
	r := SpillProbe(b)
	if el := time.Since(start); el > 4*time.Second {
		t.Fatalf("took %v", el)
	}
	if r.OK || !r.TimedOut {
		t.Fatalf("%+v, want timed out", r)
	}
	b.Answers = []string{"sh", "-c", "echo refused; exit 1"}
	if r := SpillProbe(b); r.OK || r.TimedOut || r.Last != "refused" {
		t.Fatalf("%+v, want a fast failure", r)
	}
	b.Path = []string{"true"}
	if r := SpillProbe(b); !r.OK {
		t.Fatalf("%+v: the path command, when set, is the probe", r)
	}
}
