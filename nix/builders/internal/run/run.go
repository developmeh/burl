// Package run is `burl-route run`: it does what ~/.claude/burl-buildslot.sh
// does, rule for rule, so that the wrapper can become a two-line shim
// (plan 1352, slice S4a). It takes the locks, decides the route, wakes
// what must be woken, runs the command, watches a gated builder while the
// command runs, and passes the command's exit status through.
//
// Its messages are the wrapper's, word for word and with the wrapper's
// prefix, and so are its lock files and the holder lines in them, which
// the burl mod's fleet board parses (claude-mod/hooks/slots.ts). The
// parity harness runs both against one stubbed world and compares them.
//
// Two things differ from the wrapper, on purpose (ROUTEPIN, as Paul ruled:
// "Only fail fast on a dead builder; keep the spill-over between
// machines"):
//   - A gateless builder's answers check is cut off at its ask_timeout.
//     The wrapper's has no bound, so a box that accepts a connection and
//     then says nothing (wedged) hangs it. A booting box that takes longer
//     than the bound costs one extra wake_command, which finds it starting.
//   - Before the command runs, every other remote builder nix may spill
//     the run onto is probed, each at its ask_timeout. One that is still
//     silent at its bound refuses the run with exit 2, naming it, rather
//     than leaving nix to hang on it. One that fails at once (stopped, or
//     refusing) is no risk: nix gets an error from it, not a hang.
package run

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"burl/builders/internal/budget"
	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// World is everything a run touches, each replaceable for a test.
type World struct {
	Cfg  *config.Config
	Kind string   // BURL_BUILD_KIND; "" is "build"
	Argv []string // the command
	// Needs is the routing features a builder must carry (BURL_NEEDS).
	Needs []string

	// Probes answers Readable, Ask, Path and Spill, as burl-route plan's do.
	Probes route.Probes
	// Answers is a gateless builder's answers check, bounded.
	Answers func(config.Builder) bool
	// Hold is a gated builder's renewing ask (its hold command, or its ask
	// when it has none): the first line of output, or "".
	Hold func(config.Builder) string
	// WOL sends a builder its Wake-on-LAN packet.
	WOL func(config.Builder) error
	// WakeCommand runs a builder's wake_command, its output on stderr, with
	// the boxup lock's file open in it.
	WakeCommand func(b config.Builder, lock *os.File) error
	// Exec runs the command with this environment, the lock files open in
	// it, and returns its exit status as a shell would report it.
	Exec func(argv, env []string, keep []*os.File) int

	Environ []string
	Stderr  io.Writer
	Now     func() time.Time
	Sleep   func(time.Duration)
	// Pid, Start and Pwd go into the holder lines: the wrapper's $$, its
	// start time (field 22 of /proc/<pid>/stat) and its working directory.
	Pid   int
	Start string
	Pwd   string
	// Proc is /proc, read for a holder's liveness.
	Proc string
	// BoxRepo is where the AWS box's wake runs from, as the wrapper says
	// in its message (BURL_BOX_REPO).
	BoxRepo string

	// Trace is this run's spans (ADR-0068), or nil for tracing off. Ship
	// hands the finished trace to the exporter; Machine reads a builder's
	// memory and load, SlotsHeld counts the lock files held, and MaxRSS is
	// the local peak RSS of the command, in KiB. Any may be nil.
	Trace     *telemetry.Trace
	Ship      func(*telemetry.Trace)
	Machine   func(config.Builder) telemetry.MachineStat
	SlotsHeld func(paths []string) int
	// Stat reads a remote builder's stat_file for its budget (plan 281,
	// SLOTBUDGET), whether or not tracing is on. Nil reads nothing, which
	// skips the budget.
	Stat   func(config.Builder) telemetry.MachineStat
	MaxRSS func() int64
	t      tel

	// reservations are the builders reserved when the run began (plan 281,
	// BOXONLY); while there are any, a box run pins its store.
	reservations []reserve.Reservation
}

func (w *World) say(format string, a ...any) {
	fmt.Fprintf(w.Stderr, "burl-buildslot: "+format+"\n", a...)
}

func (w *World) slot(name string) string { return filepath.Join(w.Cfg.SlotDir, name) }

// run is Run without its spans.
func (w *World) run() int {
	if err := os.MkdirAll(w.Cfg.SlotDir, 0o755); err != nil {
		w.say("%v", err)
		return 2
	}
	kind := w.Kind
	if kind == "" {
		kind = "build"
	}
	rs, err := reserve.Load(w.Cfg.SlotDir)
	if err != nil {
		w.say("%v", err)
		return 2
	}
	if why := route.Refusal(w.Cfg, rs, kind, w.Now()); why != "" { // rule:runreserverefuse
		w.say("%s", why)
		return 2
	}
	w.reservations = rs
	if kind == "boxstore" { // rule:runboxstore
		return w.boxstore()
	}
	if kind == "boxcheck" || kind == "boxbuild" {
		return w.remote(kind)
	}
	return w.local(kind)
}

// lock is one held lock file.
type lock struct {
	f    *os.File
	path string
}

// try takes a lock without waiting, opening the file for appending: a
// waiter must never truncate the holder's line (#488).
func try(path string) *lock {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
	if err != nil {
		return nil
	}
	if syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil { // rule:runtrylock
		f.Close()
		return nil
	}
	return &lock{f, path}
}

// claim truncates a won lock's file, only now that it is won, and writes
// this run's holder line into it.
func (w *World) claim(l *lock, line string) {
	_ = l.f.Truncate(0) // rule:runclaim
	fmt.Fprintf(l.f, "%s start=%s\n", line, w.Start)
}

// clear empties a lock file as the run lets it go.
func clear(l *lock) { _ = l.f.Truncate(0) }

func (w *World) date() string { return w.Now().Format("2006-01-02T15:04:05-07:00") }

// StartOf is field 22 of /proc/<pid>/stat, a process's start time, or ""
// when the process is gone. Fields are counted after the last ")", since
// the command name may hold spaces.
func StartOf(proc string, pid int) string {
	raw, err := os.ReadFile(filepath.Join(proc, strconv.Itoa(pid), "stat"))
	if err != nil {
		return ""
	}
	s := string(raw)
	i := strings.LastIndex(s, ") ")
	if i < 0 {
		return ""
	}
	f := strings.Fields(s[i+2:])
	if len(f) < 20 {
		return ""
	}
	return f[19]
}

// holderOf is who holds a lock, as the holder recorded it, checked against
// /proc: a line naming a gone pid says a child still holds the fd, and one
// whose pid now names another process says its holder is gone.
func (w *World) holderOf(path string) string {
	raw, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	line := strings.TrimRight(string(raw), "\n")
	if line == "" {
		return ""
	}
	pid := strings.TrimPrefix(line, "check ")
	pid, _, _ = strings.Cut(pid, " ")
	want := ""
	// The last " start=", as the wrapper's ${line##* start=} and slots.ts
	// read it: the command before it may hold one too (burl-support, F2).
	if i := strings.LastIndex(line, " start="); i >= 0 { // rule:runlaststart
		want, _, _ = strings.Cut(line[i+len(" start="):], " ")
	}
	n, err := strconv.Atoi(pid)
	if err != nil || pid == "" || strings.ContainsAny(pid, "+-") {
		return line
	}
	if _, err := os.Stat(filepath.Join(w.Proc, pid)); err != nil { // rule:runholdergone
		return line + " (pid gone; a child still holds the fd)"
	}
	if want != "" && StartOf(w.Proc, n) != want { // rule:runholderreused
		return line + " (pid reused; holder gone)"
	}
	return line
}

func (w *World) holderOrUnknown(path string) string {
	if f, err := os.Open(path); err == nil {
		f.Close()
		return w.holderOf(path)
	}
	return "holder unknown"
}

// local is a plain build or a check: the check lock first for a check,
// then a build slot, walked in reverse for a check.
func (w *World) local(kind string) int {
	l := w.Cfg.Local()
	if l == nil {
		w.say("no local builder is configured for a %s run", kind)
		return 2
	}
	all := strings.Join(w.Argv, " ")
	order := make([]int, l.Slots)
	for i := range order {
		order[i] = i + 1
	}
	cs, waitStart := w.consider(*l), w.Now()
	var ws *telemetry.Span
	var ck *lock
	if kind == "check" {
		announced := false
		for ck == nil {
			for c := 1; c <= l.CheckSlots && ck == nil; c++ {
				ck = try(w.slot(route.LockName(l.CheckPool, c, true)))
			}
			if ck == nil {
				ws = w.waitSpan(ws, *l)
				if !announced {
					announced = true
					w.say("all %d check lock(s) busy, waiting. Holders:", l.CheckSlots)
					for c := 1; c <= l.CheckSlots; c++ {
						name := route.LockName(l.CheckPool, c, true)
						fmt.Fprintf(w.Stderr, "  %s: %s\n", name, w.holderOrUnknown(w.slot(name)))
					}
				}
				w.Sleep(10 * time.Second)
			}
		}
		w.claim(ck, fmt.Sprintf("check %d in %s at %s: %s", w.Pid, w.Pwd, w.date(), all))
		for i := range order {
			order[i] = l.Slots - i // rule:runreverse
		}
	}
	announced, waited := false, 0
	for {
		for _, i := range order {
			name := route.LockName(l.Pool, i, false)
			s := try(w.slot(name))
			if s == nil {
				continue
			}
			w.claim(s, fmt.Sprintf("%d %s in %s at %s: %s", w.Pid, kind, w.Pwd, w.date(), all))
			if waited > 0 {
				w.say("waited %ds for %s", waited, name)
			}
			w.Trace.End(ws)
			w.decide(cs, *l, "taken")
			w.grant(*l, s, w.Now().Sub(waitStart))
			keep := []*os.File{s.f}
			if ck != nil {
				keep = append(keep, ck.f)
			}
			rc := w.execute(w.Argv, w.Environ, keep)
			clear(s)
			if ck != nil {
				clear(ck)
			}
			return rc
		}
		ws = w.waitSpan(ws, *l)
		if !announced {
			announced = true
			w.say("all %d slot(s) busy, waiting. Holders:", l.Slots)
			for _, i := range order {
				name := route.LockName(l.Pool, i, false)
				fmt.Fprintf(w.Stderr, "  %s: %s\n", name, w.holderOf(w.slot(name)))
			}
		}
		w.Sleep(10 * time.Second)
		waited += 10
	}
}

// boxstore is the counted box-only route (plan 1352, BOXSTORE): the
// hand-typed `nix build --eval-store auto --store ssh-ng://<box> <attr>`
// that ROUTEPIN's refusal sends a lane to, with a box pool slot held while
// it runs. It never asks the desktop, so no spill builder can refuse it,
// and the store flags are its own, so nix hands nothing to /etc/nix/machines.
func (w *World) boxstore() int {
	var box *config.Builder
	for _, b := range w.Cfg.Remotes() {
		if b.Lock == "wait" {
			box = &b
		}
	}
	if box == nil {
		w.say("boxstore needs a remote builder that waits for a lock; builders.toml has none")
		return 2
	}
	argv, why := route.StoreShape(w.Argv, route.StoreURI(*box)) // rule:runstoreshape
	if why != "" {
		w.say("%s", why)
		return 2
	}
	cs, waitStart := w.consider(*box), w.Now()
	var ws *telemetry.Span
	var held *lock
	announced := false
	for held == nil {
		for c := 1; c <= box.Slots && held == nil; c++ {
			held = try(w.slot(route.LockName(box.Pool, c, false)))
		}
		if held == nil {
			ws = w.waitSpan(ws, *box)
			if !announced {
				announced = true
				w.say("all %d box lock(s) busy (box checks and box builds share them), waiting. Holders:", box.Slots)
				for c := 1; c <= box.Slots; c++ {
					name := route.LockName(box.Pool, c, false)
					fmt.Fprintf(w.Stderr, "  %s: %s\n", name, w.holderOrUnknown(w.slot(name)))
				}
			}
			w.Sleep(10 * time.Second)
		}
	}
	w.claim(held, fmt.Sprintf("check %d in %s at %s: %s", w.Pid, w.Pwd, w.date(), strings.Join(w.Argv, " ")))
	w.Trace.End(ws)
	w.grant(*box, held, w.Now().Sub(waitStart))
	if !w.Answers(*box) && !w.wakeBox(*box) { // rule:runstoredown
		w.say("the build box does not answer, and `just box up` did not bring it back (nix store ping --store ssh-ng://buildbox failed).")
		w.decide(cs, *box, "not_answering")
		clear(held)
		return 2
	}
	w.decide(cs, *box, "taken")
	// A reservation on the box refuses this run; one on another builder
	// does not touch it, since the store flags keep the run on the box.
	rs, err := reserve.Load(w.Cfg.SlotDir)
	if err != nil {
		w.say("%v", err)
		clear(held)
		return 2
	}
	if route.IsReserved(rs, box.Name) {
		w.say("%s is reserved; nothing was built. Run it again once the reservation ends", label(*box))
		clear(held)
		return 2
	}
	w.reservations = rs
	if err := route.WriteReread(w.Cfg.SlotDir, filepath.Base(held.path), w.Start, box.Name); err != nil {
		w.say("could not record beside its lock that this run read the reservations (%v); nothing was built", err)
		clear(held)
		return 2
	}
	w.say("building in %s's own store (boxstore; nothing is asked of the desktop)", label(*box))
	env := setEnv(w.Environ, "BURL_CHECK_JOBS", "0")
	rc := w.execute(argv, env, []*os.File{held.f})
	clear(held)
	held.f.Close()
	return rc
}

// remote is a boxcheck or a boxbuild: every derivation builds on a remote
// builder, none here.
func (w *World) remote(kind string) int {
	argv := w.Argv
	if kind == "boxbuild" {
		shaped, why := route.Shape(argv)
		if why != "" {
			w.say("%s", why)
			if strings.HasPrefix(why, "a boxbuild runs only") {
				fmt.Fprintf(w.Stderr, "  Run it as a plain build instead: burl-buildslot.sh %s\n", strings.Join(argv, " "))
			}
			return 2
		}
		argv = shaped
	}
	pinned := len(w.reservations) > 0
	if pinned { // rule:runpincommand
		var why string
		if argv, why = route.PinCommand(argv, w.Probes.JustOf); why != "" {
			w.say("%s", why)
			return 2
		}
	}
	all := strings.Join(argv, " ")

	var tried []config.Builder
	var waiter *config.Builder
	for _, b := range w.Cfg.Remotes() {
		if missing(b, w.Needs) {
			w.decide(w.consider(b), b, "missing_feature")
			continue
		}
		if route.IsReserved(w.reservations, b.Name) { // rule:runreserveskip
			w.decide(w.consider(b), b, "reserved")
			continue
		}
		tried = append(tried, b)
	}
	if len(tried) == 0 {
		w.say("no remote builder carries %s", strings.Join(w.Needs, ", "))
		return 2
	}
	if last := tried[len(tried)-1]; last.Lock == "wait" {
		waiter = &last
		tried = tried[:len(tried)-1]
	}

	// The route, decided right before the lock it needs is taken (F1).
	var held *lock
	var routed *config.Builder
	for i := range tried {
		b := tried[i]
		cs := w.consider(b)
		if !w.willTake(b, waiter) {
			w.decide(cs, b, w.t.why)
			continue
		}
		v := w.budget(b)
		v.Put(cs)
		if v.Over() { // rule:budgetgate
			w.say("%s; using %s", v.Why(label(b)), waiterLabel(waiter))
			w.decide(cs, b, "over_budget")
			continue
		}
		for c := 1; c <= b.Slots && held == nil; c++ {
			held = try(w.slot(route.LockName(b.Pool, c, false)))
		}
		if held == nil { // rule:runtrynowait
			w.say("%s's %d lock(s) are busy; using %s", label(b), b.Slots, waiterLabel(waiter))
			w.decide(cs, b, "slots_busy") // rule:telslotsbusy
			continue
		}
		w.say("building on %s (nobody is logged in there)", label(b))
		w.decide(cs, b, "taken")
		w.grant(b, held, 0)
		routed = &b
		break
	}
	if held == nil && waiter == nil {
		w.say("no builder took the run, and none waits for a lock")
		return 2
	}
	var wcs, ws *telemetry.Span
	if held == nil {
		wcs = w.consider(*waiter)
	}
	// A gated waiter, the desktop with the AWS box reserved (plan 281,
	// DESK-WAIT), keeps its gate: asked (and woken) before the wait, and a
	// login refuses rather than waits. Nothing is left after it.
	gated := held == nil && waiter.Gate == "login"
	if gated && !w.willTake(*waiter, nil) { // rule:runwaitgate
		w.decide(wcs, *waiter, w.t.why)
		w.say("%s is the last builder left, and it cannot take the run now; nothing was built", label(*waiter))
		return 2
	}
	waitStart := w.Now()
	announced, overSaid := false, false
	var wv budget.Verdict
	holders := func() {
		for c := 1; c <= waiter.Slots; c++ {
			name := route.LockName(waiter.Pool, c, false)
			fmt.Fprintf(w.Stderr, "  %s: %s\n", name, w.holderOrUnknown(w.slot(name)))
		}
	}
	for tries := 0; held == nil; tries++ {
		// Asked again at each try after the first, so a login during the
		// wait ends it: the desktop is never waited on while someone is
		// logged in there.
		if gated && tries > 0 {
			if a := w.Probes.Ask(*waiter); a != "free" { // rule:runwaitlogin
				why := strings.TrimPrefix(a, "busy ")
				if a == "" {
					why = "it stopped answering"
				}
				w.say("%s became busy while this run waited for one of its locks (%s); nothing was built", label(*waiter), why)
				w.Trace.End(ws)
				w.decide(wcs, *waiter, "logged_in")
				return 2
			}
		}
		// The waiting builder over its budget waits as it does for a
		// busy slot, and is read again at each try.
		wv = w.budget(*waiter)
		for c := 1; c <= waiter.Slots && held == nil && !wv.Over(); c++ { // rule:budgetwait
			held = try(w.slot(route.LockName(waiter.Pool, c, false)))
		}
		if held == nil {
			ws = w.waitSpan(ws, *waiter)
			if waited := w.Now().Sub(waitStart); waited >= time.Duration(waiter.WaitTimeout)*time.Second { // rule:runwaittimeout
				w.say("waited %d s for one of %s's %d lock(s), its wait_timeout; nothing was built. Holders:", int(waited.Seconds()), label(*waiter), waiter.Slots)
				holders()
				wv.Put(ws)
				w.Trace.End(ws)
				w.decide(wcs, *waiter, "wait_timeout")
				return 2
			}
			if wv.Over() {
				wv.Put(ws)
				if !overSaid {
					overSaid = true
					w.say("%s, so it is over its budget; waiting, and reading it again every 10 s", wv.Why(label(*waiter)))
				}
			} else if !announced {
				announced = true
				if gated {
					w.say("all %d of %s's lock(s) busy, waiting up to %d s (wait_timeout). Holders:", waiter.Slots, label(*waiter), waiter.WaitTimeout)
				} else {
					w.say("all %d box lock(s) busy (box checks and box builds share them), waiting. Holders:", waiter.Slots)
				}
				holders()
			}
			w.Sleep(10 * time.Second)
		}
	}
	if gated {
		w.say("building on %s (nobody is logged in there)", label(*waiter))
	}
	w.claim(held, fmt.Sprintf("check %d in %s at %s: %s", w.Pid, w.Pwd, w.date(), all))
	w.Trace.End(ws)
	if routed == nil {
		wv.Put(wcs)
		w.grant(*waiter, held, w.Now().Sub(waitStart))
	}
	if routed == nil && !gated && !w.Answers(*waiter) && !w.wakeBox(*waiter) { // rule:runboxdown
		w.decide(wcs, *waiter, "not_answering")
		// The wrapper names its default answers command here even when
		// BURL_BOX_ANSWERS replaces it; kept as it is, for parity.
		w.say("the build box does not answer, and `just box up` did not bring it back (nix store ping --store ssh-ng://buildbox failed).")
		if kind == "boxbuild" {
			fmt.Fprintf(w.Stderr, "  Read its output above, or build here: burl-buildslot.sh %s\n", all)
		} else {
			fmt.Fprintf(w.Stderr, "  Read its output above, or run a local check: BURL_BUILD_KIND=check NIX_CONFIG='builders =' burl-buildslot.sh just check\n")
		}
		clear(held)
		return 2
	}
	if routed == nil {
		w.decide(wcs, *waiter, "taken")
	}
	// ROUTEPIN's fail-fast: nix may hand this run's derivations to any
	// builder in /etc/nix/machines, whatever the route says. One that is
	// silent at its bound would hang the run, so it refuses the run here.
	// A pinned run builds in its own builder's store, so no other builder
	// can be handed its derivations and none needs probing.
	own := waiter
	if routed != nil {
		own = routed
	}
	ownName := own.Name
	// Read again just before the command runs: a builder reserved while
	// this run waited for a lock or a wake must still pin it, and the run
	// must not start on the builder just reserved (burl-support2, B1).
	rs, err := reserve.Load(w.Cfg.SlotDir) // rule:runreread
	if err != nil {
		w.say("%v", err)
		clear(held)
		return 2
	}
	if why := route.Refusal(w.Cfg, rs, kind, w.Now()); why != "" {
		w.say("%s", why)
		clear(held)
		return 2
	}
	if route.IsReserved(rs, ownName) {
		w.say("%s was reserved while this run waited; nothing was built. Run it again and it goes elsewhere", label(*own))
		clear(held)
		return 2
	}
	if len(rs) > 0 && !pinned {
		var why string
		if argv, why = route.PinCommand(argv, w.Probes.JustOf); why != "" {
			w.say("%s", why)
			clear(held)
			return 2
		}
		pinned = true
	}
	w.reservations = rs
	// Beside the lock, what this reread found: `reserve` waits only for a
	// run that has read the reservations with its lock held and can still
	// reach the builder it takes (route.InFlight; plan 281,
	// RESERVESTARVE). A run that cannot say so is refused rather than run
	// unmarked, because unmarked reads as not yet reread, and a reserve
	// would then not wait for a run nix may hand its builder.
	pinnedTo := ""
	if pinned {
		pinnedTo = ownName
	}
	if err := route.WriteReread(w.Cfg.SlotDir, filepath.Base(held.path), w.Start, pinnedTo); err != nil { // rule:runmarkreread
		w.say("could not record beside its lock that this run read the reservations (%v); nothing was built", err)
		clear(held)
		return 2
	}
	if pinned {
		w.say("building in %s's own store while %s (plan 281, BOXONLY)", label(*own), w.heldLabels())
	} else if dead, slow := w.wedged(ownName); dead != nil { // rule:runfailfast
		if slow {
			w.say("%s was woken and waited for, and its build path did not work; nix would hand it some of this run's derivations half-awake (ROUTEPIN). Refused, not sent elsewhere.", dead.Name)
		} else {
			w.say("%s did not answer within %d s; nix would hand it some of this run's derivations and hang on them (ROUTEPIN). Refused rather than left to hang.", dead.Name, dead.AskTimeout)
		}
		fmt.Fprintf(w.Stderr, "  It may be wedged (a connection opens, then nothing). Try again once it answers, or build here: burl-buildslot.sh %s\n  A `nix build` can go to the box alone, counted and without asking that builder: BURL_BUILD_KIND=boxstore burl-buildslot.sh nix build <attr>\n", strings.Join(w.Argv, " "))
		clear(held)
		return 2
	}

	w.t.root.Set("burl.route.pinned", pinned)
	env := setEnv(w.Environ, "BURL_CHECK_JOBS", "0") // rule:runcheckjobs
	// The lock this run holds, so `burl-route quiet` inside the command can
	// take its pool's others (plan 281, PERF-QUIET-B').
	env = setEnv(env, "BURL_ROUTE_LOCK", held.path) // rule:runroutelock
	if kind == "boxbuild" {
		nc := lookup(env, "NIX_CONFIG")
		if nc != "" {
			nc += "\n"
		}
		env = setEnv(env, "NIX_CONFIG", nc+"max-jobs = 0") // rule:runmaxjobs
	}
	if pinned { // rule:runpinstore
		env = setEnv(env, "NIX_CONFIG", route.PinEnv(lookup(env, "NIX_CONFIG"), route.StoreURI(*own)))
	}
	stop := make(chan struct{})
	// A run on a gated builder is watched, routed there or waited for (a
	// waited-for builder has nothing after it to wake, but its lease is
	// renewed as long as the run holds the lock).
	if own.Gate == "login" { // rule:runwatch
		var fallback *config.Builder
		if routed != nil {
			fallback = waiter
		}
		go w.watch(*own, fallback, stop)
	}
	rc := w.execute(argv, env, []*os.File{held.f})
	// The lock goes as soon as the command ends, never after the watcher:
	// a wake in flight there can take wake_timeout, and the next run on
	// this builder must not wait for it. The watcher is not waited for;
	// it ends with the process, as the wrapper's is killed (burl-support,
	// F1 on S4a).
	close(stop)
	clear(held)
	held.f.Close() // rule:runrelease
	return rc
}

// willTake is one try builder's verdict, with the wrapper's messages: a
// gated builder is asked, woken if it does not answer (unless a miss is
// remembered), and taken only on "free" with a working build path; a
// gateless one only when it answers.
func (w *World) willTake(b config.Builder, waiter *config.Builder) bool {
	other := waiterLabel(waiter)
	if b.Gate != "login" {
		w.t.why = "not_answering"
		return w.Answers(b)
	}
	w.t.why = "no_answer"
	if !w.Probes.Readable(b.SSHKey) { // rule:runnokey
		w.t.why = "no_key"
		return false
	}
	noanswer := w.slot(b.NoAnswerFile)
	answer := w.Probes.Ask(b)
	// The file's age, read once: another run may remove it between reads.
	var missed int64
	if st, err := os.Stat(noanswer); err == nil {
		missed = st.ModTime().Unix()
	}
	age := w.Now().Unix() - missed
	// pathChecked says the wake's wait already tried the build path, with
	// the answer pathOK and the last line pathWhy.
	var pathChecked, pathOK bool
	var pathWhy string
	switch {
	case answer == "" && missed != 0 && age < int64(b.NoAnswerTTL): // rule:runnoanswer
		w.say("%s was suspended and did not answer a build path within %d s after a wake %d min ago (a slow wake); not woken again for %d s; using %s", label(b), b.WakeTimeout, age/60, b.NoAnswerTTL, other)
		answer = "noanswer-cached"
		w.t.why = "noanswer_cached"
	case answer == "":
		w.say("%s does not answer; sending it a Wake-on-LAN packet", label(b))
		woke := w.wakeSpan(b)
		if b.Wake == "wol" {
			if err := w.WOL(b); err != nil {
				w.say("%v", err)
			}
		}
		answer, pathOK, pathWhy = w.waitUp(b, answer)
		woke(answer == "free" && pathOK)
		pathChecked = answer == "free"
		if answer == "" || (answer == "free" && !pathOK) {
			// Nothing here clears the miss it just wrote (the free answer
			// below would), so the run leaves for the waiting builder.
			w.slowWake(b, "; using "+other)
			return false
		}
	}
	// Only a real answer clears a miss; a cached one must not (G1).
	if answer == "free" || strings.HasPrefix(answer, "busy") { // rule:runclearmiss
		_ = os.Remove(noanswer)
	}
	switch {
	case answer == "free": // rule:runlogin
		if !pathChecked {
			pathOK, pathWhy = w.Probes.Path(b) // rule:runpath
		}
		if !pathOK {
			w.t.why = "path_fails"
			w.say("%s is free but its build path fails (%s); using %s", label(b), pathWhy, other)
			return false
		}
		return true
	case strings.HasPrefix(answer, "busy"):
		w.t.why = "logged_in" // rule:telloggedin
		w.say("not using %s, someone is logged in there (%s); using %s", label(b), strings.TrimPrefix(answer, "busy "), other)
	}
	return false
}

// waitUp is the wait after a wake (plan 1352, WAKEWAIT AC 2): it asks a
// gated builder every 2 s for up to wake_timeout, and ends on `free` with a
// working build path, on a `busy` answer (someone is logged in), or on the
// deadline. It does not end on `free` alone: a desktop resuming from
// suspend answers ask before `nix store ping` works, and a run handed to it
// then fails ("free but its build path fails"). It returns the last answer,
// whether the path worked, and the path's last line of output.
func (w *World) waitUp(b config.Builder, answer string) (string, bool, string) {
	deadline := w.Now().Add(time.Duration(b.WakeTimeout) * time.Second)
	pathOK, why := false, ""
	for w.Now().Before(deadline) { // rule:runwolwait
		if answer == "free" && pathOK { // rule:runwaitpath
			break
		}
		if strings.HasPrefix(answer, "busy") {
			break
		}
		w.Sleep(2 * time.Second)
		answer = w.Probes.Ask(b)
		if answer == "free" {
			pathOK, why = w.Probes.Path(b)
		}
	}
	return answer, pathOK, why
}

// slowWake records a wake that did not end in a working build path: the
// miss file, so the next run does not wait again for noanswer_ttl, and a
// message that says what happened (WAKEWAIT AC 3), never "wedged" and never
// the ask bound. tail is what the run does next, or "".
func (w *World) slowWake(b config.Builder, tail string) {
	noanswer := w.slot(b.NoAnswerFile)
	if f, err := os.OpenFile(noanswer, os.O_WRONLY|os.O_CREATE, 0o644); err == nil {
		f.Close()
	}
	now := w.Now()
	_ = os.Chtimes(noanswer, now, now) // rule:runmiss

	w.say("%s was suspended and did not answer a build path within %d s after a wake%s", label(b), b.WakeTimeout, tail) // rule:runslowwake
}

// wakeSpill is WAKEWAIT AC 4: a gated builder nix may spill derivations to,
// whose build path was silent at its bound, is woken and waited for rather
// than refused as wedged at once, and still never left to nix half-awake.
// It reports whether the builder now has a working build path, and whether a
// wake was tried and missed (slow), for the refusal's message. Someone
// logged in there (`busy`) is the gate's refusal, not a wedge or a wake, and
// stays refused as before; so does a builder with no readable key (nothing
// can be asked of it) and one whose last wake was a miss within its TTL.
func (w *World) wakeSpill(b config.Builder) (ok, slow bool) {
	if !w.Probes.Readable(b.SSHKey) {
		return false, false
	}
	answer := w.Probes.Ask(b)
	if strings.HasPrefix(answer, "busy") { // rule:runspillbusy
		return false, false
	}
	if answer == "" {
		if st, err := os.Stat(w.slot(b.NoAnswerFile)); err == nil && w.Now().Sub(st.ModTime()) < time.Duration(b.NoAnswerTTL)*time.Second { // rule:runspillmiss
			w.say("%s was suspended and did not answer a build path within %d s after a wake %d min ago (a slow wake); not woken again for %d s", label(b), b.WakeTimeout, int(w.Now().Sub(st.ModTime()).Minutes()), b.NoAnswerTTL)
			return false, true
		}
		w.say("%s does not answer; sending it a Wake-on-LAN packet, and waiting up to %d s for its build path", label(b), b.WakeTimeout)
		if b.Wake == "wol" {
			if err := w.WOL(b); err != nil {
				w.say("%v", err)
			}
		}
	} else {
		w.say("%s answers, but its build path is silent; waiting up to %d s for it", label(b), b.WakeTimeout)
	}
	answer, up, _ := w.waitUp(b, answer)
	if answer == "free" && up {
		_ = os.Remove(w.slot(b.NoAnswerFile))
		return true, false
	}
	if strings.HasPrefix(answer, "busy") {
		return false, false
	}
	w.slowWake(b, "")
	return false, true
}

// wakeBox is the wrapper's wake_box: the boxup lock, shared by every run,
// waited for; inside it the box is asked again and woken only if it still
// does not answer, so runs that find it down together share one wake.
func (w *World) wakeBox(b config.Builder) bool { return w.wakeBoxSay(b, true) }

// wakeBoxSay is wakeBox, saying that it is waking the box only when say is
// set: the watcher's retries are quiet, because every line it writes renews
// the log's mtime and hides a stall from the watchdog (WAKEWAIT AC 6).
func (w *World) wakeBoxSay(b config.Builder, say bool) bool {
	f, err := os.OpenFile(w.slot("boxup"), os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
	if err != nil {
		w.say("%v", err)
		return false
	}
	defer f.Close()
	// Bounded, unlike the wrapper's flock: another wake holds the lock at
	// most its own wake_timeout and two asks, as S3's wake bounds it.
	bound := time.Duration(b.WakeTimeout+2*b.AskTimeout+5) * time.Second
	deadline := w.Now().Add(bound)
	for {
		if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err == nil { // rule:runboxuplock
			break
		}
		if !w.Now().Before(deadline) {
			w.say("the boxup lock was held for %v; not woken", bound)
			return false
		}
		w.Sleep(200 * time.Millisecond)
	}
	woke := func(bool) {}
	if !w.Answers(b) { // rule:runboxupask
		if say {
			w.say("the build box does not answer; waking it (just box up, from %s)", w.BoxRepo)
		}
		// The lock goes into the wake as well, as the wrapper's fd 7 does: a
		// run that ends mid-wake leaves box.sh holding it until it is done,
		// so the next run waits rather than starting a second one beside it
		// (burl-support, on S4a's F1). Every child of the wake inherits it
		// too, so one that outlives the wake (a persistent ssh master, a
		// background job) would hold boxup until it ends, and each later
		// wake would wait out its bound. box.sh starts none today; one it
		// gains must close fd 3 (`3>&-`).
		woke = w.wakeSpan(b)
		_ = w.WakeCommand(b, f) // rule:runwakekeep
	}
	_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
	ok := w.Answers(b)
	woke(ok)
	return ok
}

// wedged probes every remote builder but the run's own, at once, each at
// its ask_timeout, and returns the first still silent at its bound. A gated
// builder silent at its bound is woken and waited for first (wakeSpill);
// slow says that wake was tried and missed.
func (w *World) wedged(own string) (dead *config.Builder, slow bool) {
	var others []config.Builder
	for _, b := range w.Cfg.Remotes() {
		if b.Name != own {
			others = append(others, b)
		}
	}
	if len(others) == 0 {
		return nil, false
	}
	for i, r := range w.Probes.Spill(others) {
		if r.TimedOut { // rule:runfailfastwhich
			if others[i].Gate == "login" { // rule:runspillwake
				ok, slow := w.wakeSpill(others[i])
				if ok {
					continue
				}
				return &others[i], slow
			}
			return &others[i], false
		}
	}
	return nil, false
}

// watch is the watcher on a gated builder for as long as the command runs:
// hold at once and every watch_poll s, which also renews the builder's
// lease, and on the first answer but "free" wake the waiting builder. A
// failed wake is tried again at the next poll. It keeps holding after the
// wake until the run ends: nix still prefers the gated builder for every
// derivation it will take, and between them only the lease keeps it awake.
func (w *World) watch(b config.Builder, waiter *config.Builder, stop chan struct{}) {
	woke, failed := false, false
	for {
		select {
		case <-stop:
			return
		default:
		}
		a := w.Hold(b)
		if a != "free" && !woke && waiter != nil { // rule:runwatchwake
			why := strings.TrimPrefix(a, "busy ")
			if a == "" {
				why = label(b) + " stopped answering"
			}
			// Said once. A line at every retry would renew the run's log, and the
			// stall watchdog reads that as progress, so a desktop that stopped
			// answering while the box cannot be woken would never be seen to have
			// stalled.
			if !failed { // rule:runwatchquiet
				w.say("%s is no longer free mid-run (%s); its running builds finish there if they can, and the rest go to %s", label(b), why, label(*waiter))
			}
			if w.Answers(*waiter) || w.wakeBoxSay(*waiter, !failed) {
				woke = true // rule:runwoke
			} else {
				if !failed {
					w.say("waking %s failed; trying again every %d s, and saying nothing more until it works", label(*waiter), b.WatchPoll)
				}
				failed = true
			}
		}
		select {
		case <-stop:
			return
		case <-w.after(time.Duration(b.WatchPoll) * time.Second):
		}
	}
}

// after is a channel that fires once d has passed on the world's clock.
func (w *World) after(d time.Duration) <-chan struct{} {
	c := make(chan struct{})
	go func() {
		w.Sleep(d)
		close(c)
	}()
	return c
}

func label(b config.Builder) string {
	if b.Label != "" {
		return b.Label
	}
	return b.Name
}

func waiterLabel(waiter *config.Builder) string {
	if waiter == nil {
		return "nothing else"
	}
	return label(*waiter)
}

func missing(b config.Builder, needs []string) bool {
	for _, f := range needs {
		if !b.HasFeature(f) {
			return true
		}
	}
	return false
}

func lookup(env []string, k string) string {
	for _, e := range env {
		if v, ok := strings.CutPrefix(e, k+"="); ok {
			return v
		}
	}
	return ""
}

func setEnv(env []string, k, v string) []string {
	out := make([]string, 0, len(env)+1)
	for _, e := range env {
		if !strings.HasPrefix(e, k+"=") {
			out = append(out, e)
		}
	}
	return append(out, k+"="+v)
}

// heldLabels names what is reserved, for the pinned run's line: "the
// desktop is reserved by burl-mutation (#532)".
func (w *World) heldLabels() string {
	parts := make([]string, 0, len(w.reservations))
	for _, r := range w.reservations {
		parts = append(parts, fmt.Sprintf("%s is reserved by %s (%s)", route.BuilderLabel(w.Cfg, r.Builder), r.Owner, r.Reason))
	}
	return strings.Join(parts, "; ")
}

// budget is a builder's budget verdict (plan 281, SLOTBUDGET), its
// stat_file read only when it sets a budget.
func (w *World) budget(b config.Builder) budget.Verdict {
	var m telemetry.MachineStat
	if w.Stat != nil && budget.Budgeted(b) {
		m = w.Stat(b)
	}
	return budget.Check(b, m)
}
