package route

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
)

// The pin (plan 281, BOXONLY). While any builder is reserved, a box run
// builds in the routed builder's own store instead of handing derivations
// to the laptop's daemon, which would spread them over /etc/nix/machines
// and so onto the reserved builder; a local run, which nix spills the same
// way, refuses. Without a reservation nothing here applies, and the
// spill-over stays (ROUTEPIN, as Paul ruled).

// StoreURI is a remote builder's store, as `--store` and `store =` take it.
// It carries the builder's key, so it works without a Host entry in the
// ssh config (measured: the box form built only on the box, 2026-11-19).
func StoreURI(b config.Builder) string {
	uri := fmt.Sprintf("ssh-ng://%s@%s", b.User, b.Host)
	if b.SSHKey != "" {
		uri += "?ssh-key=" + b.SSHKey
	}
	return uri
}

// BuilderLabel is how messages name a builder: its label, or its name.
func BuilderLabel(cfg *config.Config, name string) string {
	for _, b := range cfg.Builders {
		if b.Name == name {
			if b.Label != "" {
				return b.Label
			}
			return b.Name
		}
	}
	return reserve.Quote(name) + " (unknown builder)"
}

// Refusal is why a run of this kind cannot start under these
// reservations, or "". A reservation that is past its max age, or whose
// file cannot be read, refuses every run: a session that died holding it
// has left a question only a person can answer, so it is never silently
// ignored. An active one refuses a local run.
func Refusal(cfg *config.Config, rs []reserve.Reservation, kind string, now time.Time) string {
	for _, r := range rs {
		desc := r.Describe(BuilderLabel(cfg, r.Builder), now)
		release := "burl-route release " + reserve.Quote(r.Builder)
		switch {
		case r.Problem != "" && r.Builder == "":
			return desc // its Problem carries the rm
		case r.Problem != "": // rule:reserveproblem
			return desc + ". Read it, then release it: " + release
		case r.Future(now): // rule:reservefuture
			return desc + "; it starts in the future, so it would never expire. Release it (" + release + "), then reserve it again"
		case r.Expired(now): // rule:reserveexpired
			return desc + "; it is past its max age, so nothing builds until its owner says whether the run is done. Release it (" + release + "), then reserve it again if the run goes on"
		}
	}
	if kind == "boxcheck" || kind == "boxbuild" || kind == "boxstore" || len(rs) == 0 { // rule:reservelocal
		return ""
	}
	return rs[0].Describe(BuilderLabel(cfg, rs[0].Builder), now) +
		". A run here would let nix hand derivations to it. Run it on the box instead: BURL_BUILD_KIND=boxbuild (a nix build) or boxcheck (a check)"
}

// IsReserved reports whether a builder is reserved.
func IsReserved(rs []reserve.Reservation, name string) bool {
	for _, r := range rs {
		if r.Builder == name {
			return true
		}
	}
	return false
}

// PinCommand is the command a pinned run executes, or a refusal. Under the
// pin every nix call the command makes uses the remote store, through
// NIX_CONFIG. `nix build`, `nix flake check` and `just check` run as
// given. `nix develop [ref] -c just check ...` cannot: nix develop
// refuses a remote store ("is not a local store so it does not support
// command execution", measured), and realising its shell here could hand
// that build to the reserved builder. So it runs as the devshell's own
// `just`, which justOf finds for the flake ref and refuses when that `just`
// is not already on this machine: nothing builds here to get it. The
// shell's own variables are link paths for compiling here, which a check
// built on the box does not read.
func PinCommand(argv []string, justOf func(ref string) (string, string)) ([]string, string) {
	if _, why := Shape(argv); why != "" {
		return nil, "under a reservation " + strings.TrimPrefix(why, "a boxbuild ")
	}
	if !(argv[0] == "nix" && argv[1] == "develop") {
		return evalHere(argv), ""
	}
	ref, at := ".", 0
	for i := 2; i < len(argv); i++ {
		a := argv[i]
		if a == "-c" || a == "--command" {
			at = i
			break
		}
		switch {
		case a == "--max-jobs" && i+1 < len(argv):
			i++ // Shape's own flag; the box decides its jobs
		case strings.HasPrefix(a, "-"):
			return nil, fmt.Sprintf("under a reservation `nix develop` runs as the devshell's just, which cannot carry nix develop's %s; drop it", a)
		case ref != ".":
			return nil, "under a reservation `nix develop` takes one flake ref at most"
		default:
			ref = a
		}
	}
	just, why := justOf(ref) // rule:pinjust
	if why != "" {
		return nil, why
	}
	return append([]string{just}, argv[at+2:]...), ""
}

// PinEnv is NIX_CONFIG with the routed builder's store added.
func PinEnv(nixConfig, store string) string {
	if nixConfig != "" {
		nixConfig += "\n"
	}
	return nixConfig + "store = " + store
}

// RereadDir holds, for each lock, what its holder found when it read the
// reservations again with the lock held (plan 281, RESERVESTARVE): one
// line, `start=<the holder line's start> unpinned` or
// `... pinned=<builder>`. A directory, and a hidden one, so InFlight and
// the slots view, which list lock files, never take it for a lock.
const RereadDir = ".reread"

// WriteReread records a run's reread beside its lock, by rename, so a
// reader never sees half a line.
func WriteReread(slotDir, lock, start string, pinnedTo string) error {
	dir := filepath.Join(slotDir, RereadDir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	state := "unpinned"
	if pinnedTo != "" {
		state = "pinned=" + pinnedTo
	}
	tmp, err := os.CreateTemp(dir, "."+lock+".*")
	if err != nil {
		return err
	}
	_, err = fmt.Fprintf(tmp, "start=%s %s\n", start, state)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(tmp.Name())
		return err
	}
	return os.Rename(tmp.Name(), filepath.Join(dir, lock))
}

// startOf is a holder line's start: the token after its last " start=",
// as run's holderOf and the slots view read it.
func startOf(holder string) string {
	i := strings.LastIndex(holder, " start=")
	if i < 0 {
		return ""
	}
	s, _, _ := strings.Cut(holder[i+len(" start="):], " ")
	return s
}

// InFlight lists the runs that can still reach builder after it has been
// reserved: each `lock: holder line`. Since the reservation was taken
// first, every run that has not yet read the reservations again with its
// lock held (internal/run, rule:runreread) will, and is pinned away or
// refuses there; so a held lock counts only when RereadDir says its
// holder has read them, and found itself unpinned, when nix may hand its
// derivations to any builder, or pinned to builder's own store
// (RESERVESTARVE). A lock whose RereadDir line names another start is a
// later run's, or an earlier one's, and counts as not yet reread.
// Counting every held lock instead, as the first version did, waited on
// runs pinned elsewhere, and a busy fleet could run out the wait on them.
func InFlight(slotDir, builder string, held func(path string) bool) []string {
	entries, err := os.ReadDir(slotDir)
	if err != nil {
		return nil
	}
	var out []string
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, reserve.Prefix) || e.IsDir() {
			continue
		}
		path := filepath.Join(slotDir, name)
		if !held(path) { // rule:inflightheld
			continue
		}
		line, _ := os.ReadFile(path)
		holder := strings.TrimSpace(string(line))
		if i := strings.LastIndex(holder, "\n"); i >= 0 {
			holder = holder[i+1:]
		}
		start := startOf(holder)
		mark, _ := os.ReadFile(filepath.Join(slotDir, RereadDir, name))
		got, state, _ := strings.Cut(strings.TrimSpace(string(mark)), " ")
		if start == "" || got != "start="+start { // rule:inflightreread
			continue
		}
		if to, pinned := strings.CutPrefix(state, "pinned="); pinned && to != builder { // rule:inflightpinned
			continue
		}
		out = append(out, name+": "+holder)
	}
	return out
}

// Drain waits for the runs that were in flight when a builder was
// reserved (plan 281, RESERVESTARVE). `reserve` takes the reservation
// first, so every run that starts after it is pinned or refused, and only
// then waits for these, the ones that started unpinned. Before, it
// refused while any run was in flight and was asked again, and in a busy
// fleet a moment with none never came: two hours of retries for plan
// 1509's desk sample were refused at every try.
//
// at is InFlight's answer just after the reservation was taken; current
// asks it again. A run is one `lock: holder line`, and a holder line ends
// in its run's start time, so a lock a later run took counts as a new
// run, never as one still waiting. Drain returns the runs of at still in
// flight at the deadline, or nil once none is. report is called with the
// runs still waited on, at the start and each time that list changes.
func Drain(at []string, current func() []string, deadline time.Time, now func() time.Time, sleep func(time.Duration), poll time.Duration, report func([]string)) []string {
	waiting := at
	reported := ""
	for {
		live := map[string]bool{}
		for _, r := range current() {
			live[r] = true
		}
		var still []string
		for _, r := range waiting {
			if live[r] { // rule:drainsame
				still = append(still, r)
			}
		}
		waiting = still
		if len(waiting) == 0 {
			return nil
		}
		if key := strings.Join(waiting, "\n"); key != reported {
			report(waiting)
			reported = key
		}
		if !now().Before(deadline) { // rule:draindeadline
			return waiting
		}
		sleep(poll)
	}
}

// evalHere makes a pinned `nix build` evaluate in this machine's store and
// copy what it needs to the pinned one. Under `store = ssh-ng://...` alone
// nix evaluates in the remote store too, where this machine's <nixpkgs>
// and every path the expression imported are not valid: a function-call
// --expr failed with "path .../user-environment is not valid" (plan 281,
// ROUTEEXPR, measured 2026-11-27). A flake check and a just check name
// their own evaluation, so only a `nix build` is given the flag, and a
// caller's own --eval-store stays.
func evalHere(argv []string) []string {
	if len(argv) < 2 || argv[0] != "nix" || argv[1] != "build" {
		return argv
	}
	for _, a := range argv {
		if a == "--eval-store" || strings.HasPrefix(a, "--eval-store=") {
			return argv
		}
	}
	return append(append([]string(nil), argv...), "--eval-store", "auto") // rule:evalstore
}
