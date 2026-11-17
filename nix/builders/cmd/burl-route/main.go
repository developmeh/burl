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
// BURL_BOX_ANSWERS, BURL_DESK_ASK_TIMEOUT, BURL_DESK_WAKE_TIMEOUT,
// BURL_DESK_NOANSWER_TTL, BURL_DESK_POLL, BURL_DESK_WOL (a command run in
// place of the native Wake-on-LAN packet) and BURL_BOX_UP (the aws
// wake_command). The DESK names apply to the
// first gated builder, the BOX names to the builder that waits. BURL_NEEDS
// lists routing features a builder must carry, such as burl-render-exact.
package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/wake"
)

func usage() {
	fmt.Fprintln(os.Stderr, "usage: burl-route plan <BURL_BUILD_KIND> <cmd...> | burl-route wake <builder> | burl-route machines | burl-route validate")
	os.Exit(64)
}

func main() {
	if len(os.Args) < 2 {
		usage()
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
		req := route.Request{Kind: os.Args[2], Argv: os.Args[3:], Needs: strings.FieldsFunc(os.Getenv("BURL_NEEDS"), func(r rune) bool { return r == ',' || r == ' ' })}
		p := route.Decide(cfg, req, route.Live{})
		for _, l := range p.Lines {
			fmt.Println(l)
		}
		os.Exit(p.Exit)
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
		case b.Kind == "remote" && b.Lock == "wait":
			box = b
		case b.Kind == "remote" && b.Gate == "login" && (desk == nil || b.Preference < desk.Preference):
			desk = b
		}
	}
	if desk != nil {
		if v := os.Getenv("BURL_DESK_KEY"); v != "" {
			desk.SSHKey = v
		}
		cmd("BURL_DESK_ASK", &desk.Ask)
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
