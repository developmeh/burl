// Package route decides where a build wrapper run would go, the decision
// ~/.claude/burl-buildslot.sh makes today (plan 1352, slice S1). It only
// decides. It never takes a lock, builds, wakes or sleeps anything: every
// fact it needs about the world comes through Probes, which the CLI backs
// with read-only commands and a test backs with fixed answers.
//
// The output is one line per fact, each starting with a fixed key, so a
// person can read why and the parity harness can read what:
//
//	command:        the command the wrapper would run, after its rewrites
//	env:            a variable the wrapper would set for it
//	why:            one step of the reasoning
//	route:          the decision; for a builder that must first be woken,
//	                "wake <name>", followed by wake:, if-woken-free: and
//	                if-no-answer: and if-woken-not-free:
//	fallback-wake:  whether the waiting builder would be woken, and how
//	on-wake-fail:   what the wrapper does if that wake fails
//	budget:         a budgeted builder's verdict and the reading it used,
//	                read where burl-route run reads it (plan 281, SLOTPLAN)
//	watch:          the watcher a run on a gated builder starts
//	spill:          a builder nix may hand this run's derivations to besides
//	                the route's own, probed with a bound (ROUTEPIN): nix
//	                spreads a run over every builder in /etc/nix/machines,
//	                whatever the route says
//	exit:           0 if the wrapper would run the command (its status is
//	                then the command's), 2 if it would refuse
package route

import (
	"fmt"
	"strings"
	"time"

	"burl/builders/internal/budget"
	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/telemetry"
)

// Probes is every fact about the world a decision reads.
type Probes interface {
	// Readable reports whether a file can be read (a builder's ssh key).
	Readable(path string) bool
	// Ask runs a gated builder's ask and returns its first line, or ""
	// when it printed nothing or timed out.
	Ask(b config.Builder) string
	// Path tries the builder's build path, returning whether it worked
	// and its last line of output.
	Path(b config.Builder) (bool, string)
	// Answers reports whether a gateless builder is up.
	Answers(b config.Builder) bool
	// Age is how many seconds ago a file was last modified, and false if
	// it does not exist.
	Age(path string) (int64, bool)
	// Held reports whether someone holds the flock on a lock file. It
	// must not take the lock itself, even briefly: a wrapper probing at
	// that instant would read the lock as busy and go elsewhere.
	Held(path string) bool
	// Spill tries each builder's build path (its path command, or its
	// answers command when it has none), each cut off at its own
	// ask_timeout, and returns one result per builder, in order.
	Spill(bs []config.Builder) []SpillResult
	// JustOf finds the just a flake ref's devshell carries, already on this
	// machine, or says why not (a pinned check runs it in place of nix
	// develop).
	JustOf(ref string) (string, string)
	// Stat is a builder's last reading of its memory and load, from its
	// stat_file, read as burl-route run reads it for the budget (plan 281,
	// SLOTPLAN). It reads a local file and asks the builder nothing.
	Stat(b config.Builder) telemetry.MachineStat
}

// SpillResult is one builder's spill probe.
type SpillResult struct {
	OK       bool   // the build path worked within the bound
	TimedOut bool   // it was still running at the bound, and was killed
	Last     string // its last line of output
}

// Request is one run to decide.
type Request struct {
	Kind string   // BURL_BUILD_KIND; "" is "build"
	Argv []string // the command the wrapper was given
	// Needs is the routing features a builder must carry (BURL_NEEDS),
	// such as burl-render-exact.
	Needs []string
	// Reservations are the builders held for one run's exclusive use
	// (plan 281, BOXONLY), and Now is when they are read against.
	Reservations []reserve.Reservation
	Now          time.Time
}

// Plan is the decision, as the lines described above and an exit code.
type Plan struct {
	Lines []string
	Exit  int
}

func (p *Plan) add(key, format string, a ...any) {
	p.Lines = append(p.Lines, key+": "+fmt.Sprintf(format, a...))
}

func (p *Plan) refuse(format string, a ...any) *Plan {
	p.add("why", format, a...)
	p.add("exit", "2")
	p.Exit = 2
	return p
}

// Decide is the whole decision for one run.
func Decide(cfg *config.Config, req Request, pr Probes) *Plan {
	p := &Plan{}
	kind := req.Kind
	if kind == "" {
		kind = "build"
	}
	p.add("kind", "%s", kind)
	if why := Refusal(cfg, req.Reservations, kind, req.Now); why != "" { // rule:reserverefuse
		return p.refuse("%s", why)
	}
	if kind == "boxstore" {
		return decideStore(cfg, req, p)
	}
	if kind == "boxcheck" || kind == "boxbuild" {
		return decideRemote(cfg, kind, req, pr, p)
	}
	return decideLocal(cfg, kind, req, p, pr)
}

// Shape rewrites a boxbuild's command so nothing it builds runs here, or
// refuses it. It is the wrapper's rule word for word: `nix build ...`,
// `nix flake check ...`, `just check ...` and `just check-commit ...` (plan
// 281 slice 2: the same nix calls, in a worktree of a commit), or `nix develop [ref...]`
// whose FIRST -c or --command is followed by either of those. A nix command
// gets `--max-jobs 0` appended, since the last spelling of a job count
// wins; `nix develop` gets it just before its -c, since its shell is built
// here first. A `--` that would put that flag out of nix's reach refuses.
func Shape(argv []string) ([]string, string) {
	at := func(i int) string {
		if i < len(argv) {
			return argv[i]
		}
		return ""
	}
	shape, commandAt := "", 0
	switch {
	case at(0) == "nix" && at(1) == "build":
		shape = "nix"
	case at(0) == "nix" && at(1) == "flake" && at(2) == "check":
		shape = "nix"
	case at(0) == "just" && (at(1) == "check" || at(1) == "check-commit"):
		shape = "just"
	case at(0) == "nix" && at(1) == "develop":
		for i := 2; i < len(argv); i++ {
			if argv[i] == "-c" || argv[i] == "--command" {
				if at(i+1) == "just" && (at(i+2) == "check" || at(i+2) == "check-commit") {
					shape, commandAt = "develop", i
				}
				break
			}
		}
	}
	all := strings.Join(argv, " ")
	switch shape {
	case "":
		return nil, fmt.Sprintf("a boxbuild runs only `nix build`, `nix flake check`, `just check …` or `just check-commit …` (optionally as `nix develop … -c just check …`), whose builds go to the box; this would run here: %s", all) // rule:shape
	case "nix":
		for _, a := range argv {
			if a == "--" { // rule:dashdash
				return nil, "a boxbuild appends `--max-jobs 0` to a nix command, which a `--` would put out of nix's reach; drop the `--`"
			}
		}
		out := append([]string(nil), argv...)
		if at(1) == "build" {
			out = realiseDrvs(out)
		}
		return append(out, "--max-jobs", "0"), ""
	case "develop":
		for _, a := range argv[2:commandAt] {
			if a == "--" {
				return nil, "a boxbuild puts `--max-jobs 0` before nix develop's `-c`, which a `--` would put out of nix's reach; drop the `--`"
			}
		}
		out := append([]string(nil), argv[:commandAt]...)
		out = append(out, "--max-jobs", "0")
		return append(out, argv[commandAt:]...), ""
	}
	return argv, ""
}

// decideStore is a boxstore run: the box's pool, its store flags, and no
// ask of any other builder.
func decideStore(cfg *config.Config, req Request, p *Plan) *Plan {
	var box *config.Builder
	for _, b := range cfg.Remotes() {
		if b.Lock == "wait" {
			box = &b
		}
	}
	if box == nil {
		return p.refuse("boxstore needs a remote builder that waits for a lock; builders.toml has none")
	}
	argv, why := StoreShape(req.Argv, StoreURI(*box))
	if why != "" {
		return p.refuse("%s", why)
	}
	if IsReserved(req.Reservations, box.Name) {
		return p.refuse("%s is reserved; nothing is built", BuilderLabel(cfg, box.Name))
	}
	p.add("command", "%s", strings.Join(argv, " "))
	p.add("env", "BURL_CHECK_JOBS=0")
	p.add("route", "%s pool=%s lock=wait", box.Name, box.Pool)
	p.add("spill", "none: built in the box's own store; no other builder is asked")
	p.add("exit", "0")
	return p
}

// StoreShape is a boxstore run's command: `nix build ...` with the box's
// store flags appended. The flags are its own, so a command that brings
// its own store, or a `--` that would put them out of nix's reach, or any
// other command, is refused (plan 1352, BOXSTORE).
func StoreShape(argv []string, store string) ([]string, string) {
	if len(argv) < 2 || argv[0] != "nix" || argv[1] != "build" { // rule:storeshape
		return nil, fmt.Sprintf("a boxstore run is `nix build ...` only, built in the box's own store; this is not: %s", strings.Join(argv, " "))
	}
	for _, a := range argv {
		switch {
		case a == "--": // rule:storedashdash
			return nil, "a boxstore run appends its store flags to a nix command, which a `--` would put out of nix's reach; drop the `--`"
		case a == "--store" || a == "--eval-store" || strings.HasPrefix(a, "--store=") || strings.HasPrefix(a, "--eval-store="): // rule:storeown
			return nil, "a boxstore run sets --store and --eval-store itself; drop " + a
		}
	}
	return append(append([]string(nil), argv...), "--eval-store", "auto", "--store", store), ""
}

func decideRemote(cfg *config.Config, kind string, req Request, pr Probes, p *Plan) *Plan {
	argv := req.Argv
	if kind == "boxbuild" {
		var why string
		if argv, why = Shape(argv); why != "" {
			return p.refuse("%s", why)
		}
	}
	pinned := len(req.Reservations) > 0
	if pinned { // rule:pincommand
		var why string
		if argv, why = PinCommand(argv, pr.JustOf); why != "" {
			return p.refuse("%s", why)
		}
	}
	p.add("command", "%s", strings.Join(argv, " "))
	p.add("env", "BURL_CHECK_JOBS=0")
	if kind == "boxbuild" {
		p.add("env", "NIX_CONFIG+=max-jobs = 0")
	}

	var remotes []config.Builder
	for _, b := range cfg.Remotes() {
		if IsReserved(req.Reservations, b.Name) { // rule:reserveskip
			p.add("why", "%s: reserved; not used", b.Name)
			continue
		}
		if missing := missingFeature(b, req.Needs); missing != "" { // rule:features
			p.add("why", "%s: lacks the feature %s; not used", b.Name, missing)
			continue
		}
		remotes = append(remotes, b)
	}
	if len(remotes) == 0 {
		return p.refuse("no remote builder carries %s", strings.Join(req.Needs, ", "))
	}
	tried, waiter := remotes, (*config.Builder)(nil)
	if last := remotes[len(remotes)-1]; last.Lock == "wait" {
		tried, waiter = remotes[:len(remotes)-1], &last // rule:tryfirst
	}
	decideFrom(cfg, tried, waiter, pr, p)
	switch {
	case p.Exit != 0: // rule:spillafter
	case pinned:
		pin(cfg, remotes, req, p)
	default:
		spill(cfg, pr, p)
	}
	return p
}

// pin states the store each builder the run may land on would pin, in
// place of the spill probe: a pinned run builds in one builder's store, so
// no other builder can be handed its derivations. The lines go before the
// exit line.
func pin(cfg *config.Config, remotes []config.Builder, req Request, p *Plan) {
	exit := p.Lines[len(p.Lines)-1]
	p.Lines = p.Lines[:len(p.Lines)-1]
	named := map[string]bool{}
	for _, l := range p.Lines {
		for _, key := range []string{"route: ", "if-woken-free: ", "if-no-answer: ", "if-woken-not-free: "} {
			if r, ok := strings.CutPrefix(l, key); ok && !strings.HasPrefix(r, "wake ") {
				name, _, _ := strings.Cut(r, " ")
				named[name] = true
			}
		}
	}
	held := make([]string, 0, len(req.Reservations))
	for _, r := range req.Reservations {
		held = append(held, BuilderLabel(cfg, r.Builder))
	}
	for _, b := range remotes {
		if named[b.Name] {
			p.add("pin", "on %s: NIX_CONFIG+=store = %s", b.Name, StoreURI(b))
		}
	}
	p.add("spill", "none: pinned to one builder's store while %s is reserved", strings.Join(held, ", "))
	p.Lines = append(p.Lines, exit)
}

// spill probes every other remote builder in builders.toml, which is what
// `burl-route machines` writes /etc/nix/machines from: the ones nix may
// hand this run's derivations to whatever the route says
// (ROUTEPIN, measured 2026-11-17: a desktop route's derivations went to a
// wedged AWS box and hung there 20 min). Each probe is bounded at the
// builder's ask_timeout and all run at once, so the plan waits at most
// the longest bound. It only reports; acting on a dead one is S4's. The
// lines go before the exit line.
func spill(cfg *config.Config, pr Probes, p *Plan) {
	routed := ""
	for _, l := range p.Lines {
		if r, ok := strings.CutPrefix(l, "route: "); ok && !strings.HasPrefix(r, "wake ") {
			routed, _, _ = strings.Cut(r, " ")
		}
	}
	var others []config.Builder
	for _, b := range cfg.Remotes() {
		if b.Name != routed { // rule:spillset
			others = append(others, b)
		}
	}
	if len(others) == 0 {
		return
	}
	exit := p.Lines[len(p.Lines)-1]
	p.Lines = p.Lines[:len(p.Lines)-1]
	for i, r := range pr.Spill(others) {
		b := others[i]
		switch {
		case r.OK:
			p.add("spill", "%s answers within its %d-s bound; nix may build some of this run there", b.Name, b.AskTimeout)
		case r.TimedOut: // rule:spilltimeout
			p.add("spill", "%s did not answer within %d s; nix may hand it derivations and hang on them (ROUTEPIN)", b.Name, b.AskTimeout)
		default:
			why := "no output"
			if r.Last != "" {
				why = r.Last
			}
			p.add("spill", "%s fails within its %d-s bound (%s); nix gets an error from it, not a hang", b.Name, b.AskTimeout, why)
		}
	}
	p.Lines = append(p.Lines, exit)
}

// decideFrom walks the try builders in order and settles on the first that
// takes the run, or on the waiting builder. A gated builder that does not
// answer would first be woken, which cannot be decided without waking it,
// so the plan names both outcomes and goes on to decide the second.
func decideFrom(cfg *config.Config, tried []config.Builder, waiter *config.Builder, pr Probes, p *Plan) {
	for i, b := range tried {
		switch state := tryBuilder(cfg, b, pr, p); state {
		case taken:
			lock := freeLock(cfg, b, pr)
			p.add("route", "%s pool=%s lock=%s", b.Name, b.Pool, lock)
			watch(b, waiter, p)
			p.add("exit", "0")
			return
		case wakeFirst:
			p.add("route", "wake %s", b.Name)
			p.add("wake", "%s by %s, then wait up to %d s for an answer", b.Name, wakeHow(b), b.WakeTimeout)
			p.add("if-woken-free", "%s pool=%s (if its build path works and one of its %d lock(s) is free)", b.Name, b.Pool, b.Slots)
			watch(b, waiter, p)
			rest := "the next builder"
			if i+1 < len(tried) {
				rest = tried[i+1].Name
			} else if waiter != nil {
				rest = waiter.Name
			}
			p.add("if-no-answer", "%s (the miss is remembered for %d s, so the next run does not wait)", rest, b.NoAnswerTTL)
			p.add("if-woken-not-free", "%s (an answer, so no miss is remembered and any earlier one is cleared)", rest)
			decideFrom(cfg, tried[i+1:], waiter, pr, p)
			return
		}
	}
	if waiter == nil {
		p.add("why", "no builder took the run, and none waits for a lock")
		p.add("exit", "2")
		p.Exit = 2
		return
	}
	w := *waiter
	// A gated waiter, the desktop with the AWS box reserved (plan 281,
	// DESK-WAIT), keeps its gate: a login refuses rather than waits, and
	// one that does not answer is woken first. Nothing is left after it.
	if w.Gate == "login" { // rule:waitgate
		switch gateOf(cfg, w, pr, p) {
		case passed:
			p.add("why", "%s is the last builder left, and it cannot take the run now; refused rather than waited on", w.Name)
			p.add("exit", "2")
			p.Exit = 2
			return
		case wakeFirst:
			p.add("route", "wake %s", w.Name)
			p.add("wake", "%s by %s, then wait up to %d s for an answer", w.Name, wakeHow(w), w.WakeTimeout)
			p.add("if-woken-free", "%s pool=%s, waiting up to %d s for one of its %d lock(s) (if its build path works)", w.Name, w.Pool, w.WaitTimeout, w.Slots)
			watch(w, nil, p)
			p.add("if-no-answer", "refused (the miss is remembered for %d s); no builder is left to wait on", w.NoAnswerTTL)
			p.add("if-woken-not-free", "refused; no builder is left to wait on")
			p.add("exit", "0")
			return
		}
	}
	lock := freeLock(cfg, w, pr)
	if v := planBudget(w, pr, p); v.Over() { // rule:planbudgetwait
		lock = "wait"
		p.add("why", "%s; the wrapper would wait, reading it again every 10 s, up to %d s (wait_timeout)", v.Why(w.Name), w.WaitTimeout)
	} else if lock == "wait" {
		p.add("why", "%s: all %d lock(s) busy; the wrapper would wait for one, up to %d s (wait_timeout)", w.Name, w.Slots, w.WaitTimeout)
	}
	p.add("route", "%s pool=%s lock=%s", w.Name, w.Pool, lock)
	if w.Gate == "login" {
		watch(w, nil, p)
		p.add("exit", "0")
		return
	}
	switch {
	case pr.Answers(w): // rule:down
		p.add("fallback-wake", "no (%s answers)", w.Name)
	case w.Wake == "none":
		p.add("fallback-wake", "no (%s does not answer and has no wake method)", w.Name)
		p.add("why", "%s does not answer, and nothing can wake it; refused rather than built here", w.Name)
		p.add("exit", "2")
		p.Exit = 2
		return
	default:
		p.add("fallback-wake", "yes, %s by %s", w.Name, wakeHow(w))
		p.add("on-wake-fail", "exit 2 (refused, never built here)")
	}
	p.add("exit", "0")
}

type tryState int

const (
	passed tryState = iota
	taken
	wakeFirst
)

// tryBuilder is one try builder's verdict: it takes the run, it must be
// woken first, or the run passes it by (saying why).
func tryBuilder(cfg *config.Config, b config.Builder, pr Probes, p *Plan) tryState {
	if b.Gate == "login" {
		if s := gateOf(cfg, b, pr, p); s != taken {
			return s
		}
	} else if !pr.Answers(b) {
		p.add("why", "%s: does not answer", b.Name)
		return passed
	}
	// The budget is read where burl-route run reads it: after the gate, before
	// the locks (SLOTPLAN).
	if v := planBudget(b, pr, p); v.Over() { // rule:planbudget
		p.add("why", "%s; passed over", v.Why(b.Name))
		return passed
	}
	if freeLock(cfg, b, pr) == "wait" { // rule:trylock
		p.add("why", "%s: its %d lock(s) are busy; never waited for", b.Name, b.Slots)
		return passed
	}
	return taken
}

// gateOf is a gated builder's gate: open ("taken": it answered free and
// its build path works), to be woken first, or closed ("passed", saying
// why). A try builder and a gated waiter both ask it.
func gateOf(cfg *config.Config, b config.Builder, pr Probes, p *Plan) tryState {
	if !pr.Readable(b.SSHKey) {
		p.add("why", "%s: no builder key (%s); not asked", b.Name, b.SSHKey)
		return passed
	}
	answer := pr.Ask(b)
	if answer == "" {
		age, ok := pr.Age(cfg.SlotDir + "/" + b.NoAnswerFile)
		if ok && age < int64(b.NoAnswerTTL) { // rule:noanswer
			p.add("why", "%s: did not answer a wake %d min ago; not woken again for %d s", b.Name, age/60, b.NoAnswerTTL)
			return passed
		}
		if b.Wake == "none" {
			p.add("why", "%s: does not answer, and has no wake method", b.Name)
			return passed
		}
		p.add("why", "%s: does not answer", b.Name)
		return wakeFirst // rule:wol
	}
	// Only "free" builds there. A login says busy, with its reason; any
	// other answer is not free either.
	if answer != "free" { // rule:login
		if strings.HasPrefix(answer, "busy") {
			p.add("why", "%s: someone is logged in there (%s)", b.Name, strings.TrimPrefix(strings.TrimPrefix(answer, "busy"), " "))
		} else {
			p.add("why", "%s: answered %q, which is not \"free\"", b.Name, answer)
		}
		return passed
	}
	p.add("why", "%s: answered \"free\"", b.Name)
	if ok, last := pr.Path(b); !ok { // rule:path
		p.add("why", "%s: free, but its build path fails (%s)", b.Name, last)
		return passed
	}
	p.add("why", "%s: its build path works", b.Name)
	return taken
}

// watch is the watcher a run on a gated builder starts: it asks again at
// once and every watch_poll s, and wakes the waiting builder on the first
// answer but "free". Running builds finish where they are, and the gate's
// hold makes the next derivation land on the waiting builder.
func watch(b config.Builder, waiter *config.Builder, p *Plan) {
	if b.Gate != "login" { // rule:watch
		return
	}
	to := "nothing (no builder waits)"
	if waiter != nil {
		to = waiter.Name
	}
	p.add("watch", "%s, at once and every %d s; on any answer but \"free\" it wakes %s. Running builds finish on %s, and its gate refuses new ones for %d s after a login, so the rest go to %s", b.Name, b.WatchPoll, to, b.Name, b.HoldSeconds, to) // rule:hold
}

func wakeHow(b config.Builder) string {
	switch b.Wake {
	case "wol":
		return fmt.Sprintf("Wake-on-LAN (%s to %s)", b.WOLMAC, b.WOLAddress)
	case "aws":
		return "aws (" + strings.Join(b.WakeCommand, " ") + ")"
	}
	return b.Wake
}

func missingFeature(b config.Builder, needs []string) string {
	for _, f := range needs {
		if !b.HasFeature(f) {
			return f
		}
	}
	return ""
}

// LockName is a pool's n-th lock file. The local check pool's first lock
// keeps the bare name `check`, which other tools read.
func LockName(pool string, n int, bareFirst bool) string {
	if bareFirst && n == 1 {
		return pool
	}
	return fmt.Sprintf("%s%d", pool, n)
}

// freeLock is the lock a run would take, the pool walked in order, or
// "wait" when every one is held.
func freeLock(cfg *config.Config, b config.Builder, pr Probes) string {
	for n := 1; n <= b.Slots; n++ {
		name := LockName(b.Pool, n, false)
		if !pr.Held(cfg.SlotDir + "/" + name) {
			return name
		}
	}
	return "wait"
}

func decideLocal(cfg *config.Config, kind string, req Request, p *Plan, pr Probes) *Plan {
	l := cfg.Local()
	if l == nil {
		return p.refuse("no local builder is configured for a %s run", kind)
	}
	p.add("command", "%s", strings.Join(req.Argv, " "))
	if kind != "build" && kind != "check" {
		p.add("why", "kind %q is not one the wrapper knows; it runs as a plain build", kind)
	}
	order := make([]int, l.Slots)
	for i := range order {
		order[i] = i + 1
	}
	if kind == "check" {
		ck := "wait"
		for n := 1; n <= l.CheckSlots; n++ {
			if name := LockName(l.CheckPool, n, true); !pr.Held(cfg.SlotDir + "/" + name) {
				ck = name
				break
			}
		}
		p.add("why", "a check takes a %s lock first, then walks the slots in reverse, landing on the one a plain build reaches last", l.CheckPool)
		p.add("check-lock", "%s", ck)
		for i := range order {
			order[i] = l.Slots - i // rule:reverse
		}
	}
	slot := "wait"
	for _, n := range order {
		if name := LockName(l.Pool, n, false); !pr.Held(cfg.SlotDir + "/" + name) {
			slot = name
			break
		}
	}
	names := make([]string, len(order))
	for i, n := range order {
		names[i] = LockName(l.Pool, n, false)
	}
	p.add("route", "%s pool=%s order=%s lock=%s", l.Name, l.Pool, strings.Join(names, ","), slot)
	p.add("exit", "0")
	return p
}

// realiseDrvs turns each bare `.drv` installable of a `nix build` into
// `.drv^*`. A bare derivation names the file, so nix copies it and builds
// nothing ("copying 0 paths", measured 2026-11-27), and a pinned run's
// store has never seen it ("don't know how to build"). The `^*` asks for
// its outputs, which is what a build of it means (plan 281, ROUTEEXPR).
// What follows --expr or -E is an expression's text, never an installable.
func realiseDrvs(argv []string) []string {
	for i := 2; i < len(argv); i++ {
		a := argv[i]
		switch {
		case a == "--expr" || a == "-E":
			i++
		case strings.HasPrefix(a, "-") || strings.Contains(a, "^"):
		case strings.HasSuffix(a, ".drv"): // rule:drvform
			argv[i] = a + "^*"
		}
	}
	return argv
}

// planBudget is a builder's budget verdict, read as burl-route run reads it
// (plan 281, SLOTPLAN), with a budget: line when the builder has one. A
// builder with no budget is not read at all.
func planBudget(b config.Builder, pr Probes, p *Plan) budget.Verdict {
	if !budget.Budgeted(b) {
		return budget.Check(b, telemetry.MachineStat{})
	}
	v := budget.Check(b, pr.Stat(b))
	p.add("budget", "%s: %s", b.Name, v.Reading())
	return v
}
