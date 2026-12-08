// burl-route is the laptop side of plan 1352: it reads builders.toml and
// decides where a build wrapper run would go. In slice S1 it is
// read-only. It reports what it would do and does none of it.
//
//	burl-route plan <BURL_BUILD_KIND> <cmd...>
//	    Where ~/.claude/burl-buildslot.sh would send this run, and why,
//	    one keyed line per fact. Exits 2 where the wrapper would refuse,
//	    and 0 where it would run the command. It asks the builders (the
//	    gate's ask, the build path, the box's answer) and reads the lock
//	    files' holders off /proc/locks. It never takes a lock, builds,
//	    wakes or sleeps anything.
//	    After the route, it probes every other remote builder nix may
//	    spill the run onto, each bounded at its ask_timeout, in spill:
//	    lines (ROUTEPIN).
//	burl-route wake <builder>
//	    Wakes one builder as the wrapper would: Wake-on-LAN and a bounded
//	    wait for an answer, or the aws wake_command under the shared boxup
//	    lock. Exits 0 when it answers, 2 when it does not. Nothing calls
//	    it until the cutover (S4); the wrapper keeps its own wake.
//	burl-route run <cmd...>
//	    Does what ~/.claude/burl-buildslot.sh does, rule for rule (S4a):
//	    takes the locks, decides the route, wakes what must be woken, runs
//	    the command and passes its exit status through. The kind is
//	    BURL_BUILD_KIND. The wrapper becomes `exec burl-route run "$@"`.
//	    It kills a run whose logs go unwritten for stall_timeout (20 min),
//	    process group and all, and exits 124 (internal/stall).
//	    BURL_BUILD_KIND=boxstore runs `nix build ...` on the box alone:
//	    a box slot, a wake if the box is down, no ask of any other
//	    builder, and `--eval-store auto --store <the box>` appended
//	    (plan 1352, BOXSTORE).
//	burl-route export
//	    Posts one OTLP/JSON trace from stdin, once, to the collector burl-ui's
//	    tracing settings name (ADR-0044 §4), and exits. A traced run starts
//	    it detached as it ends (ADR-0068); nothing else needs to.
//	burl-route machines
//	    The /etc/nix/machines text for the remote builders, to paste.
//	burl-route validate
//	    Reads the file and says whether it is valid.
//
// The file is $BURL_BUILDERS, or ~/.config/burl/builders.toml.
//
// The wrapper's own environment variables override the file, so that a
// run reads the same under either tool until the cutover (slice S4):
// BURL_SLOT_DIR, BURL_BUILD_SLOTS, BURL_CHECK_SLOTS, BURL_BOX_CHECK_SLOTS,
// BURL_DESK_CHECK_SLOTS, BURL_DESK_KEY, BURL_DESK_ASK, BURL_DESK_PATH,
// BURL_DESK_HOLD, BURL_BOX_ANSWERS, BURL_DESK_ASK_TIMEOUT, BURL_DESK_WAKE_TIMEOUT,
// BURL_DESK_NOANSWER_TTL, BURL_DESK_POLL, BURL_DESK_WOL (a command run in
// place of the native Wake-on-LAN packet) and BURL_BOX_UP (the aws
// wake_command). BURL_STALL_TIMEOUT is the stall watchdog's timeout for
// one run, in seconds (0 is off). The DESK names apply to the
// first gated builder, the BOX names to the builder that waits. BURL_NEEDS
// lists routing features a builder must carry, such as burl-render-exact.
package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/route"
	"burl/builders/internal/run"
	"burl/builders/internal/stall"
	"burl/builders/internal/telemetry"
	"burl/builders/internal/wake"
)

func usage() {
	fmt.Fprintln(os.Stderr, "usage: burl-route plan <BURL_BUILD_KIND> <cmd...> | burl-route run <cmd...> | burl-route wake <builder> | burl-route machines | burl-route validate\n"+
		"       burl-route reserve [--force] [--wait <duration>] <builder> <owner> <max-age> <reason...> | burl-route release <builder> | burl-route reservations\n"+
		"       burl-route quiet [--wait <seconds>] -- <cmd...>   (inside a run: the run's builder to itself while <cmd> runs)")
	os.Exit(64)
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	// The detached exporter a traced run starts (ADR-0068 §5). Before the
	// builders file is read: the export needs nothing from it.
	if os.Args[1] == "export" {
		os.Exit(exportStdin())
	}
	path := config.DefaultPath()
	cfg, err := config.Load(path)
	if err != nil {
		fmt.Fprintf(os.Stderr, "burl-route: %s: %v\n", path, err)
		os.Exit(78)
	}
	switch os.Args[1] {
	case "validate":
		fmt.Printf("%s: valid, %d builder(s)\n", path, len(cfg.Builders))
	case "machines":
		fmt.Print(cfg.Machines())
	case "plan":
		if len(os.Args) < 3 {
			usage()
		}
		if err := applyEnv(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		rs, err := reserve.Load(cfg.SlotDir)
		if err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		req := route.Request{Kind: os.Args[2], Argv: os.Args[3:], Needs: strings.FieldsFunc(os.Getenv("BURL_NEEDS"), func(r rune) bool { return r == ',' || r == ' ' }),
			Reservations: rs, Now: time.Now()}
		p := route.Decide(cfg, req, route.Live{})
		for _, l := range p.Lines {
			fmt.Println(l)
		}
		os.Exit(p.Exit)
	case "run":
		if len(os.Args) < 3 {
			usage()
		}
		if err := applyEnv(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		os.Exit(runOne(cfg, os.Args[2:]))
	case "reserve", "release", "reservations":
		if err := applyEnv(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		os.Exit(reservation(cfg, os.Args[1], os.Args[2:], time.Now()))
	case "quiet":
		if err := applyEnv(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		os.Exit(quietCmd(cfg, os.Args[2:]))
	case "wake":
		if len(os.Args) != 3 {
			usage()
		}
		if err := applyEnv(cfg); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			os.Exit(78)
		}
		os.Exit(wakeOne(cfg, os.Args[2]))
	default:
		usage()
	}
}

func wakeOne(cfg *config.Config, name string) int {
	var b *config.Builder
	for _, r := range cfg.Remotes() {
		if r.Name == name {
			b = &r
		}
	}
	if b == nil {
		fmt.Fprintf(os.Stderr, "burl-route: no remote builder %q\n", name)
		return 2
	}
	w := &wake.Waker{
		Cfg: cfg, B: *b,
		Ask: route.Live{}.Ask,
		// Bounded, unlike the plan's Answers (AC 7b).
		Answers: func(b config.Builder) bool { return wake.RunQuiet(b.Answers, b.AskTimeout) == nil },
		Send:    wake.SendWOL,
		Run:     wake.RunBounded,
		Now:     time.Now,
		Sleep:   time.Sleep,
		Stdout:  os.Stdout,
		Stderr:  os.Stderr,
	}
	// The wrapper's BURL_DESK_WOL: a command in place of the packet.
	if v := os.Getenv("BURL_DESK_WOL"); v != "" {
		w.Send = func(string, string) error { return wake.RunBounded(strings.Fields(v), b.WakeTimeout) }
	}
	return w.Wake()
}

// runOne is `burl-route run` against the real world.
func runOne(cfg *config.Config, argv []string) int {
	pwd, _ := os.Getwd()
	boxRepo := os.Getenv("BURL_BOX_REPO")
	if boxRepo == "" {
		boxRepo = "/home/paulscoder/repos/burl"
	}
	live := route.Live{}
	w := &run.World{
		Cfg: cfg, Kind: os.Getenv("BURL_BUILD_KIND"), Argv: argv,
		Needs:  strings.FieldsFunc(os.Getenv("BURL_NEEDS"), func(r rune) bool { return r == ',' || r == ' ' }),
		Probes: live,
		// Bounded, unlike the wrapper's box_answers (ROUTEPIN).
		Answers: func(b config.Builder) bool { return wake.RunQuiet(b.Answers, b.AskTimeout) == nil },
		Hold: func(b config.Builder) string {
			if len(b.Hold) == 0 {
				return live.Ask(b)
			}
			h := b
			h.Ask = b.Hold
			return live.Ask(h)
		},
		WOL: func(b config.Builder) error {
			// The wrapper's BURL_DESK_WOL: a command in place of the packet.
			if v := os.Getenv("BURL_DESK_WOL"); v != "" {
				return wake.RunBounded(strings.Fields(v), b.WakeTimeout)
			}
			return wake.SendWOL(b.WOLMAC, b.WOLAddress)
		},
		WakeCommand: func(b config.Builder, lock *os.File) error {
			return wake.RunBoundedKeep(b.WakeCommand, b.WakeTimeout, []*os.File{lock})
		},
		Exec: func(argv, env []string, keep []*os.File) int {
			return execute(argv, env, keep, time.Duration(cfg.Stall())*time.Second)
		},
		// The budget's reading (plan 281, SLOTBUDGET), traced or not.
		Stat:    func(b config.Builder) telemetry.MachineStat { return telemetry.ReadStatFile(b.StatFile, time.Now()) },
		Environ: os.Environ(),
		Stderr:  os.Stderr,
		Now:     time.Now,
		Sleep:   time.Sleep,
		Pid:     os.Getpid(),
		Start:   run.StartOf("/proc", os.Getpid()),
		Pwd:     pwd,
		Proc:    "/proc",
		BoxRepo: boxRepo,
	}
	traced(w)
	return w.Run()
}

// execute runs the command in the foreground with the lock files open in
// it, as the wrapper's held fds are: a run killed while its command goes
// on leaves the lock held by the command, and the holder line says so.
// The status is a shell's: the exit code, 128 plus a killing signal, 127
// for a command not found and 126 for one that cannot run.
//
// The stall watchdog (internal/stall) watches it: a run whose logs go
// unwritten for `stallAfter` is killed, process group and all, and exits
// stall.Exit (124) with a STALLED line, so its slot goes to the next
// waiter.
func execute(argv, env []string, keep []*os.File, stallAfter time.Duration) int {
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	cmd.Env = env
	cmd.ExtraFiles = keep
	w := stall.Watch{Timeout: stallAfter, Out: os.Stdout, Err: os.Stderr, Report: os.Stderr}
	stalled, err := w.Run(cmd)
	if stalled {
		return stall.Exit
	}
	return exitStatus(argv[0], err)
}

// exitStatus is a finished command's status as a shell gives it: the exit
// code, 128 plus a killing signal, 127 for a command not found.
func exitStatus(name string, err error) int {
	var ee *exec.ExitError
	switch {
	case err == nil:
		return 0
	case errors.As(err, &ee):
		if st, ok := ee.Sys().(syscall.WaitStatus); ok && st.Signaled() {
			return 128 + int(st.Signal())
		}
		return ee.ExitCode()
	case errors.Is(err, exec.ErrNotFound) || errors.Is(err, os.ErrNotExist):
		fmt.Fprintf(os.Stderr, "burl-buildslot: %s: command not found\n", name)
		return 127
	default:
		fmt.Fprintf(os.Stderr, "burl-buildslot: %s: %v\n", name, err)
		return 126
	}
}

// applyEnv lays the wrapper's variables over the file, then re-validates.
// A command variable is split on whitespace, as the wrapper's unquoted
// expansion splits it.
func applyEnv(cfg *config.Config) error {
	num := func(name string, dst *int) error {
		// Set but empty is the default, as the wrapper's ${VAR:-n} reads it.
		v := os.Getenv(name)
		if v == "" {
			return nil
		}
		n, err := strconv.Atoi(v)
		if err != nil {
			return fmt.Errorf("%s=%q is not a number", name, v)
		}
		*dst = n
		return nil
	}
	cmd := func(name string, dst *[]string) {
		if v, ok := os.LookupEnv(name); ok && v != "" {
			*dst = strings.Fields(v)
		}
	}
	if v := os.Getenv("BURL_SLOT_DIR"); v != "" {
		cfg.SlotDir = v
	}
	// The stall watchdog for one run, in seconds; 0 turns it off.
	if v := os.Getenv("BURL_STALL_TIMEOUT"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil {
			return fmt.Errorf("BURL_STALL_TIMEOUT=%q is not a number of seconds", v)
		}
		cfg.StallTimeout = &n
	}
	var desk, box *config.Builder
	for i := range cfg.Builders {
		b := &cfg.Builders[i]
		switch {
		case b.Kind == "local":
			if err := num("BURL_BUILD_SLOTS", &b.Slots); err != nil {
				return err
			}
			if err := num("BURL_CHECK_SLOTS", &b.CheckSlots); err != nil {
				return err
			}
		// By role: the desktop is the gated remote, the box the waiter
		// with no login gate. The desktop may wait too (plan 281,
		// DESK-WAIT), so "the remote that waits" alone is not the box.
		case b.Kind == "remote" && b.Gate == "login" && (desk == nil || b.Preference < desk.Preference):
			desk = b
		case b.Kind == "remote" && b.Lock == "wait" && b.Gate != "login": // rule:envbox
			box = b
		}
	}
	if desk != nil {
		if v := os.Getenv("BURL_DESK_KEY"); v != "" {
			desk.SSHKey = v
		}
		cmd("BURL_DESK_ASK", &desk.Ask)
		cmd("BURL_DESK_HOLD", &desk.Hold)
		cmd("BURL_DESK_PATH", &desk.Path)
		for name, dst := range map[string]*int{"BURL_DESK_CHECK_SLOTS": &desk.Slots, "BURL_DESK_ASK_TIMEOUT": &desk.AskTimeout, "BURL_DESK_WAKE_TIMEOUT": &desk.WakeTimeout, "BURL_DESK_NOANSWER_TTL": &desk.NoAnswerTTL, "BURL_DESK_POLL": &desk.WatchPoll} {
			if err := num(name, dst); err != nil {
				return err
			}
		}
	}
	if box != nil {
		cmd("BURL_BOX_ANSWERS", &box.Answers)
		cmd("BURL_BOX_UP", &box.WakeCommand)
		if err := num("BURL_BOX_CHECK_SLOTS", &box.Slots); err != nil {
			return err
		}
	}
	return cfg.Validate()
}

// reservation is `burl-route reserve`, `release` and `reservations` (plan
// 281, BOXONLY): a builder held for one run's exclusive use. While one is
// held, every box run builds in its routed builder's own store and every
// local run refuses, so nothing nix schedules can reach it.
//
//	burl-route reserve desktop burl-mutation 8h "#532 mutation run"
//	burl-route release desktop
//	burl-route reservations
func reservation(cfg *config.Config, verb string, args []string, now time.Time) int {
	switch verb {
	case "reservations":
		rs, err := reserve.Load(cfg.SlotDir)
		if err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			return 2
		}
		if len(rs) == 0 {
			fmt.Println("no builder is reserved")
		}
		for _, r := range rs {
			state := "held"
			if r.Problem != "" {
				state = "unreadable"
			} else if r.Future(now) {
				state = "STARTS IN THE FUTURE; every run refuses until it is released"
			} else if r.Expired(now) {
				state = "PAST ITS MAX AGE; every run refuses until it is released"
			}
			fmt.Printf("%s: %s [%s]\n", reserve.Quote(r.Builder), r.Describe(route.BuilderLabel(cfg, r.Builder), now), state)
		}
		return 0
	case "release":
		if len(args) != 1 {
			usage()
		}
		if err := reserve.Release(cfg.SlotDir, args[0]); err != nil {
			fmt.Fprintf(os.Stderr, "burl-route: %v\n", err)
			return 2
		}
		fmt.Printf("%s released\n", reserve.Quote(args[0]))
		return 0
	}
	force, wait := false, time.Duration(-1)
	for len(args) > 0 && strings.HasPrefix(args[0], "--") {
		switch {
		case args[0] == "--force":
			force, args = true, args[1:]
		case args[0] == "--wait" && len(args) > 1:
			d, err := time.ParseDuration(args[1])
			if err != nil || d < 0 {
				fmt.Fprintf(os.Stderr, "burl-route: --wait %q is not a duration such as 30m\n", args[1])
				return 2
			}
			wait, args = d, args[2:]
		default:
			usage()
		}
	}
	if len(args) < 4 {
		usage()
	}
	builder, owner, ageText, reason := args[0], args[1], args[2], strings.Join(args[3:], " ")
	found := false
	for _, b := range cfg.Remotes() {
		found = found || b.Name == builder
	}
	if !found {
		fmt.Fprintf(os.Stderr, "burl-route: no remote builder %s\n", reserve.Quote(builder))
		return 2
	}
	age, err := time.ParseDuration(ageText)
	if err != nil || age <= 0 {
		fmt.Fprintf(os.Stderr, "burl-route: max age %q is not a duration such as 8h\n", ageText)
		return 2
	}
	if wait < 0 {
		wait = defaultWait(age)
	} else if why := waitRefusal(wait, age, force); why != "" {
		fmt.Fprintf(os.Stderr, "burl-route: %s\n", why)
		return 2
	}
	// Caught from before the reservation is taken, so no signal this
	// process can catch leaves it behind: SIGPIPE too, because the wait
	// writes to stderr, and a reader that went away would otherwise kill
	// the process before it released (burl-support2 on 0f5fe895).
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM, syscall.SIGHUP, syscall.SIGPIPE)
	defer signal.Stop(stop)
	r := reserve.Reservation{Builder: builder, Owner: owner, Reason: reason, Start: now, MaxAge: age, Path: reserve.Path(cfg.SlotDir, builder)}
	return takeAndDrain(cfg, r, force, wait, drainDeps{
		stop:     stop,
		inFlight: func() []string { return route.InFlight(cfg.SlotDir, builder, route.Live{}.Held) },
		now:      time.Now,
		after:    time.After,
		stdout:   os.Stdout,
		stderr:   os.Stderr,
	})
}
