// Package config reads builders.toml: the one file that lists every nix
// builder burl's build wrapper may route work to (plan 1352). A person
// adds a builder by adding one [[builder]] entry. No script changes.
//
// The file is read strictly. An unknown key is an error rather than a
// silently ignored typo, since a misspelt `lock` or `gate` would change
// where builds go without saying so.
package config

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	"github.com/BurntSushi/toml"
)

// Config is the whole file.
type Config struct {
	// SlotDir holds the lock files every wrapper shares. The burl mod's
	// fleet board reads the same folder (claude-mod/hooks/slots.ts).
	SlotDir  string    `toml:"slot_dir"`
	Builders []Builder `toml:"builder"`
	// StallTimeout is `burl-route run`'s watchdog, in seconds: the
	// longest a run's logs may go unwritten before it is killed and its
	// slot freed (plan 281, STALL WATCHDOG). Unset is 1200 (20 min); 0
	// turns the watchdog off. BURL_STALL_TIMEOUT overrides it for one run.
	StallTimeout *int `toml:"stall_timeout"`
}

// Stall is the watchdog's timeout in seconds, 1200 when the file says
// nothing.
func (c *Config) Stall() int {
	if c.StallTimeout == nil {
		return 1200
	}
	return *c.StallTimeout
}

// Builder is one [[builder]] entry.
type Builder struct {
	Name string `toml:"name"`
	// Label is how the wrapper's messages name the builder ("the
	// desktop"); empty, they use Name.
	Label string `toml:"label"`
	// Kind is "remote" (a nix remote builder reached over ssh-ng) or
	// "local" (this machine, with its own slot and check pools).
	Kind string `toml:"kind"`
	// Preference orders the builders: lower is tried first.
	Preference int `toml:"preference"`
	// Features are burl's own routing features, such as
	// burl-render-exact (the builder draws every golden byte for byte,
	// ui/spec/render/golden.renderer). They are not nix features.
	Features []string `toml:"features"`

	// The /etc/nix/machines fields, remote builders only.
	Host        string   `toml:"host"`
	User        string   `toml:"user"`
	System      string   `toml:"system"`
	SSHKey      string   `toml:"ssh_key"`
	MaxJobs     int      `toml:"max_jobs"`
	Speed       int      `toml:"speed"`
	NixFeatures []string `toml:"nix_features"`

	// Pool names the lock files, <slot_dir>/<pool><n> for n in 1..Slots.
	Pool  string `toml:"pool"`
	Slots int    `toml:"slots"`
	// Lock is "try" (take a free lock or move on to the next builder,
	// never wait) or "wait" (wait for a lock). The last remote builder
	// waits, and every one that waits comes after every one that tries.
	// A run waits only on the last builder left to it: one that waits is
	// tried as "try" while a later one is unreserved and carries the run's
	// needs (plan 281, DESK-WAIT: with the AWS box reserved, the desktop).
	Lock string `toml:"lock"`
	// WaitTimeout bounds that wait, in seconds (default 7200): a run that
	// has not had one of the builder's locks by then is refused, naming
	// the time it waited, so a builder wedged by a stuck holder does not
	// park every run behind it for good.
	WaitTimeout int `toml:"wait_timeout"`

	// Gate is "login" (ask the builder whether someone is logged in at
	// it, and use it only when it answers "free") or "none".
	Gate string `toml:"gate"`
	// Ask is the command whose first line of output is the gate's
	// answer: "free", or "busy <reason>".
	Ask []string `toml:"ask"`
	// Hold is the gate's renewing ask, which a run's watcher sends while
	// the run holds one of the builder's locks: it answers as Ask does and,
	// on "free", renews the builder's lease, which keeps it from sleeping
	// (plan 281, DESKSLEEP). Empty, the watcher sends Ask and renews
	// nothing.
	Hold       []string `toml:"hold"`
	AskTimeout int      `toml:"ask_timeout"`
	// Path is the command that proves the build path itself works: an
	// ssh-ng store connection through the system ssh config, the one
	// the nix daemon takes.
	Path []string `toml:"path"`
	// Answers is the command that succeeds when a gateless builder is up.
	Answers []string `toml:"answers"`

	// Wake is "wol", "aws" or "none"; Sleep is "suspend", "aws-stop"
	// or "none". S1 only reports them: nothing here wakes or sleeps.
	// "aws-stop" names the AWS box's sleep kind, its idle power-off, which
	// has terminated the box, disk and all, since 2026-11-21 (main.tf); the
	// name is kept because nothing branches on it.
	Wake        string   `toml:"wake"`
	WakeTimeout int      `toml:"wake_timeout"`
	WakeCommand []string `toml:"wake_command"`
	WOLMAC      string   `toml:"wol_mac"`
	WOLAddress  string   `toml:"wol_address"`
	Sleep       string   `toml:"sleep"`
	// NoAnswerFile, in slot_dir, remembers a wake that went unanswered
	// so the next run does not wait again for NoAnswerTTL seconds.
	NoAnswerFile string `toml:"noanswer_file"`
	NoAnswerTTL  int    `toml:"noanswer_ttl"`
	// HoldSeconds is how long the builder's gate holds a refusal after
	// a login, so the next derivation lands elsewhere instead of failing.
	HoldSeconds int `toml:"hold_seconds"`
	// WatchPoll is how often, in seconds, a run on this builder asks it
	// again, waking the waiting builder at the first answer but "free".
	WatchPoll int `toml:"watch_poll"`

	// A remote builder's last buildbox.stat, as the fleet pane's kwike
	// reader keeps it (stat.json): its memory and load for burl-route's
	// spans (ADR-0068 §2), read without asking the machine. Optional.
	StatFile string `toml:"stat_file"`

	// The builder's memory and load budget (plan 281, SLOTBUDGET), read
	// off stat_file just before a run takes one of its slots: a fresh
	// reading under MemFloorGiB once MemPerBuildGiB is taken from it, or
	// a load1 over LoadCeiling, passes the builder over as over_budget
	// (internal/budget). Each is optional; 0 is unset. Slots stays the
	// hard ceiling.
	MemFloorGiB    float64 `toml:"mem_floor_gib"`
	MemPerBuildGiB float64 `toml:"mem_per_build_gib"`
	LoadCeiling    float64 `toml:"load_ceiling"`

	// The local builder's check pool (one whole `just check` at a time).
	CheckPool  string `toml:"check_pool"`
	CheckSlots int    `toml:"check_slots"`
}

// HasFeature reports whether the builder carries a feature a run can need:
// one of burl's own routing features, or a nix system feature from
// nix_features (gpu, say; plan 281, ROUTEEXPR), which nix itself routes by
// but the slot locks and reservations know nothing of.
func (b Builder) HasFeature(f string) bool {
	for _, x := range append(append([]string(nil), b.Features...), b.NixFeatures...) { // rule:nixfeature
		if x == f {
			return true
		}
	}
	return false
}

// DefaultPath is where the file lives unless BURL_BUILDERS names another.
func DefaultPath() string {
	if p := os.Getenv("BURL_BUILDERS"); p != "" {
		return p
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".config", "burl", "builders.toml")
}

// Load reads, defaults and validates one file.
func Load(path string) (*Config, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return Parse(string(data))
}

// Parse decodes text, refusing unknown keys, then fills defaults and
// validates.
func Parse(text string) (*Config, error) {
	var c Config
	md, err := toml.Decode(text, &c)
	if err != nil {
		return nil, err
	}
	if und := md.Undecoded(); len(und) > 0 { // rule:strict
		keys := make([]string, len(und))
		for i, k := range und {
			keys[i] = k.String()
		}
		return nil, fmt.Errorf("unknown key(s): %s", strings.Join(keys, ", "))
	}
	c.defaults()
	if err := c.Validate(); err != nil {
		return nil, err
	}
	return &c, nil
}

func (c *Config) defaults() {
	for i := range c.Builders {
		b := &c.Builders[i]
		if b.Kind == "remote" {
			if b.Lock == "" {
				b.Lock = "try"
			}
			if b.Gate == "" {
				b.Gate = "none"
			}
			if b.Wake == "" {
				b.Wake = "none"
			}
			if b.Sleep == "" {
				b.Sleep = "none"
			}
			if b.AskTimeout == 0 {
				b.AskTimeout = 10
			}
			if b.WakeTimeout == 0 {
				b.WakeTimeout = 120
			}
			if b.NoAnswerTTL == 0 {
				b.NoAnswerTTL = 600
			}
			if b.WatchPoll == 0 {
				b.WatchPoll = 15
			}
			if b.WaitTimeout == 0 {
				b.WaitTimeout = 7200
			}
			if b.NoAnswerFile == "" {
				b.NoAnswerFile = b.Name + "-noanswer"
			}
		}
	}
}

var (
	nameRe = regexp.MustCompile(`^[a-z][a-z0-9-]*$`)
	macRe  = regexp.MustCompile(`^[0-9a-f]{12}$`)
)

func oneOf(field, v string, allowed ...string) error {
	for _, a := range allowed {
		if v == a {
			return nil
		}
	}
	return fmt.Errorf("%s = %q, want one of %s", field, v, strings.Join(allowed, ", "))
}

// Validate checks every rule a builders file must meet. Each error names
// the builder and the field.
func (c *Config) Validate() error {
	if c.SlotDir == "" {
		return fmt.Errorf("slot_dir is required")
	}
	if c.StallTimeout != nil && *c.StallTimeout < 0 {
		return fmt.Errorf("stall_timeout = %d, want 0 (off) or more seconds", *c.StallTimeout)
	}
	if len(c.Builders) == 0 {
		return fmt.Errorf("no [[builder]] entries")
	}
	names, pools, prefs := map[string]bool{}, map[string]bool{}, map[int]string{}
	locals := 0
	for _, b := range c.Builders {
		e := func(format string, a ...any) error {
			return fmt.Errorf("builder %q: %s", b.Name, fmt.Sprintf(format, a...))
		}
		if !nameRe.MatchString(b.Name) {
			return fmt.Errorf("builder name %q: want lower-case letters, digits and dashes", b.Name)
		}
		if names[b.Name] {
			return e("name used twice")
		}
		names[b.Name] = true
		if other, ok := prefs[b.Preference]; ok {
			return e("preference %d is also %q's", b.Preference, other)
		}
		prefs[b.Preference] = b.Name
		if err := oneOf("kind", b.Kind, "remote", "local"); err != nil {
			return e("%v", err)
		}
		if b.Pool == "" || !nameRe.MatchString(b.Pool) {
			return e("pool %q: want lower-case letters, digits and dashes", b.Pool)
		}
		if pools[b.Pool] {
			return e("pool %q is another builder's", b.Pool)
		}
		pools[b.Pool] = true
		if b.Slots < 1 {
			return e("slots must be at least 1")
		}
		for _, f := range []struct {
			key string
			v   float64
		}{{"mem_floor_gib", b.MemFloorGiB}, {"mem_per_build_gib", b.MemPerBuildGiB}, {"load_ceiling", b.LoadCeiling}} {
			if f.v < 0 {
				return e("%s = %g, want 0 (unset) or more", f.key, f.v)
			}
			if f.v > 0 && b.Kind == "local" {
				return e("%s is a remote builder's budget; a local build is held by its slots alone", f.key)
			}
			if f.v > 0 && b.StatFile == "" {
				return e("%s needs a stat_file to read the machine's memory and load from", f.key)
			}
		}
		if b.Kind == "local" {
			locals++
			if b.CheckPool == "" || pools[b.CheckPool] {
				return e("a local builder needs its own check_pool")
			}
			pools[b.CheckPool] = true
			if b.CheckSlots < 1 {
				return e("check_slots must be at least 1")
			}
			continue
		}
		for field, v := range map[string]string{"host": b.Host, "user": b.User, "system": b.System, "ssh_key": b.SSHKey} {
			if v == "" || strings.ContainsAny(v, " \t") {
				return e("%s is required, with no spaces", field)
			}
		}
		if b.MaxJobs < 1 || b.Speed < 1 {
			return e("max_jobs and speed must be at least 1")
		}
		for _, f := range b.NixFeatures {
			if f == "" || strings.ContainsAny(f, " ,\t") {
				return e("nix_features entry %q", f)
			}
		}
		if err := oneOf("lock", b.Lock, "try", "wait"); err != nil {
			return e("%v", err)
		}
		if b.Kind == "remote" && b.WaitTimeout < 0 {
			return e("wait_timeout = %d, want more than 0 seconds", b.WaitTimeout)
		}
		if err := oneOf("gate", b.Gate, "login", "none"); err != nil {
			return e("%v", err)
		}
		if b.Gate == "login" && len(b.Ask) == 0 {
			return e("gate = \"login\" needs an ask command")
		}
		if b.Gate == "none" && len(b.Answers) == 0 {
			return e("gate = \"none\" needs an answers command, to tell whether it is up")
		}
		if err := oneOf("wake", b.Wake, "wol", "aws", "none"); err != nil {
			return e("%v", err)
		}
		if b.Wake == "wol" && (!macRe.MatchString(b.WOLMAC) || b.WOLAddress == "") {
			return e("wake = \"wol\" needs wol_mac (12 lower-case hex digits) and wol_address")
		}
		if b.Wake == "aws" && len(b.WakeCommand) == 0 {
			return e("wake = \"aws\" needs a wake_command")
		}
		if err := oneOf("sleep", b.Sleep, "suspend", "aws-stop", "none"); err != nil {
			return e("%v", err)
		}
	}
	// A no-answer file shares slot_dir with the locks. One that named a lock
	// would read that lock's mtime as a remembered miss (burl-support, G4).
	locks := map[string]bool{}
	for _, b := range c.Builders {
		for n := 1; n <= b.Slots; n++ {
			locks[fmt.Sprintf("%s%d", b.Pool, n)] = true
		}
		for n := 1; n <= b.CheckSlots; n++ {
			locks[b.CheckPool] = true
			locks[fmt.Sprintf("%s%d", b.CheckPool, n)] = true
		}
	}
	for _, b := range c.Builders {
		if b.Kind != "remote" {
			continue
		}
		if locks[b.NoAnswerFile] || strings.ContainsAny(b.NoAnswerFile, "/ \t") {
			return fmt.Errorf("builder %q: noanswer_file %q is a lock file's name, or not a plain file name", b.Name, b.NoAnswerFile)
		}
	}
	if locals > 1 {
		return fmt.Errorf("%d local builders; at most one", locals)
	}
	remotes := c.Remotes()
	if len(remotes) > 0 {
		if last := remotes[len(remotes)-1]; last.Lock != "wait" { // rule:lastwaits
			return fmt.Errorf("builder %q is the last remote one tried and does not wait for a lock; it must, so a run has a builder to wait on", last.Name)
		}
		for i, b := range remotes {
			for _, a := range remotes[i+1:] {
				if b.Lock == "wait" && a.Lock != "wait" { // rule:waitsafter
					return fmt.Errorf("builder %q waits for a lock, but %q, tried after it, does not; every builder that waits comes after every one that tries", b.Name, a.Name)
				}
			}
		}
		// nix picks a builder by speedFactor, not by our preference, so
		// the two must agree or nix would send derivations to a builder
		// the router ranks lower (arm E2 of plan 281's DESKBOX).
		for i := 1; i < len(remotes); i++ {
			if remotes[i-1].Speed <= remotes[i].Speed { // rule:speed
				return fmt.Errorf("builder %q is preferred to %q but its speed (%d) is not higher (%d); nix ranks builders by speed", remotes[i-1].Name, remotes[i].Name, remotes[i-1].Speed, remotes[i].Speed)
			}
		}
	}
	return nil
}

// Ordered is every builder, most preferred first.
func (c *Config) Ordered() []Builder {
	out := append([]Builder(nil), c.Builders...)
	sort.SliceStable(out, func(i, j int) bool { return out[i].Preference < out[j].Preference }) // rule:preference
	return out
}

// Remotes is the remote builders, most preferred first.
func (c *Config) Remotes() []Builder {
	var out []Builder
	for _, b := range c.Ordered() {
		if b.Kind == "remote" {
			out = append(out, b)
		}
	}
	return out
}

// Local is the local builder, or nil.
func (c *Config) Local() *Builder {
	for _, b := range c.Builders {
		if b.Kind == "local" {
			b := b
			return &b
		}
	}
	return nil
}

// Machines is the /etc/nix/machines text for the remote builders, one
// line each in file order: the store URI, system, key, max jobs, speed
// factor, supported features, mandatory features and host key. The tool
// prints it for a person to paste; it never writes a root file.
func (c *Config) Machines() string {
	var sb strings.Builder
	for _, b := range c.Builders {
		if b.Kind != "remote" {
			continue
		}
		feats := "-"
		if len(b.NixFeatures) > 0 {
			feats = strings.Join(b.NixFeatures, ",")
		}
		fmt.Fprintf(&sb, "ssh-ng://%s@%s %s %s %d %d %s - -\n", b.User, b.Host, b.System, b.SSHKey, b.MaxJobs, b.Speed, feats) // rule:machines
	}
	return sb.String()
}
