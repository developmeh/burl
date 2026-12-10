package config

import (
	"os"
	"strings"
	"testing"
)

func example(t *testing.T) (string, *Config) {
	t.Helper()
	data, err := os.ReadFile("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	c, err := Parse(string(data))
	if err != nil {
		t.Fatalf("the example does not parse: %v", err)
	}
	return string(data), c
}

func TestExampleHoldsTodaysThreeBuilders(t *testing.T) {
	_, c := example(t)
	var names []string
	for _, b := range c.Ordered() {
		names = append(names, b.Name+":"+b.Kind+":"+b.Lock)
	}
	if got, want := strings.Join(names, " "), "desktop:remote:wait aws:remote:wait laptop:local:"; got != want {
		t.Fatalf("builders in order = %q, want %q", got, want)
	}
	d := c.Remotes()[0]
	if d.Gate != "login" || d.Wake != "wol" || d.WakeTimeout != 120 || d.NoAnswerTTL != 600 || d.HoldSeconds != 60 || d.WatchPoll != 15 || d.NoAnswerFile != "desk-noanswer" || d.WaitTimeout != 7200 {
		t.Fatalf("desktop = %+v", d)
	}
	if a := c.Remotes()[1]; a.Slots != 3 || a.Pool != "boxcheck" || a.WaitTimeout != 7200 || a.Wake != "aws" || a.Sleep != "aws-stop" {
		t.Fatalf("aws = %+v", a)
	}
	if l := c.Local(); l == nil || l.Slots != 4 || l.CheckPool != "check" || l.CheckSlots != 1 {
		t.Fatalf("laptop = %+v", l)
	}
}

// The machines text is today's /etc/nix/machines, byte for byte, in its
// order too: the cutover (S4a) checks the live file with cmp before the
// wrapper becomes a shim. The order means nothing to nix, which ranks
// builders by speed factor, so the example lists them in the file's order.
func TestMachinesIsTodaysFile(t *testing.T) {
	_, c := example(t)
	want, err := os.ReadFile("../../testdata/etc-nix-machines")
	if err != nil {
		t.Fatal(err)
	}
	if got := c.Machines(); got != string(want) {
		t.Fatalf("machines =\n%s\nwant\n%s", got, want)
	}
}

func TestValidationRefuses(t *testing.T) {
	text, _ := example(t)
	cases := []struct{ name, from, to, want string }{
		{"unknown key", `lock = "wait"`, `lokc = "wait"`, "unknown key"},
		{"bad lock", `lock = "wait"`, `lock = "maybe"`, `lock = "maybe"`},
		{"bad gate", `gate = "login"`, `gate = "sometimes"`, `gate = "sometimes"`},
		{"bad wake", `wake = "wol"`, `wake = "magic"`, `wake = "magic"`},
		{"bad sleep", `sleep = "suspend"`, `sleep = "nap"`, `sleep = "nap"`},
		{"wol without mac", `wol_mac = "6c02e041fb95"`, `wol_mac = "6c:02"`, "wol_mac"},
		{"duplicate preference", "preference = 2", "preference = 1", "preference 1"},
		{"duplicate pool", `pool = "boxcheck"`, `pool = "deskcheck"`, "another builder's"},
		// DESK-WAIT: the box, the last remote, is the first `lock = "wait"`.
		{"last remote does not wait", `lock = "wait"`, `lock = "try"`, `builder "aws" is the last remote one tried and does not wait for a lock`},
		{"negative wait timeout", "wait_timeout = 7200", "wait_timeout = -1", "wait_timeout = -1"},
		{"speed disagrees with preference", "speed = 4", "speed = 1", "nix ranks builders by speed"},
		{"login gate without ask", "ask = [", "# ask = [", "needs an ask command"},
		{"zero slots", "slots = 3", "slots = 0", "slots must be at least 1"},
		{"spaces in host", `host = "buildbox"`, `host = "build box"`, "no spaces"},
		{"noanswer file names a lock", `noanswer_file = "desk-noanswer"`, `noanswer_file = "boxcheck1"`, "a lock file's name"},
		{"negative stall timeout", "# stall_timeout = 1200", "stall_timeout = -1", "stall_timeout = -1"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			mutated := strings.Replace(text, tc.from, tc.to, 1)
			if mutated == text {
				t.Fatalf("the case did not change the file: %q not found", tc.from)
			}
			_, err := Parse(mutated)
			if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("error = %v, want it to contain %q", err, tc.want)
			}
		})
	}
}

// A builder is one entry: a fourth builder slots in by preference with no
// code edited, and the machines text gains its line.
func TestAFourthBuilderIsOneEntry(t *testing.T) {
	text, _ := example(t)
	extra := `
[[builder]]
name = "attic"
kind = "remote"
preference = 0
host = "attic"
user = "nix"
system = "x86_64-linux"
ssh_key = "/k"
max_jobs = 4
speed = 8
pool = "atticcheck"
slots = 2
gate = "none"
answers = ["true"]
`
	c, err := Parse(text + extra)
	if err != nil {
		t.Fatal(err)
	}
	if first := c.Remotes()[0].Name; first != "attic" {
		t.Fatalf("first remote = %q, want attic", first)
	}
	if !strings.Contains(c.Machines(), "ssh-ng://nix@attic x86_64-linux /k 4 8 - - -\n") {
		t.Fatalf("machines =\n%s", c.Machines())
	}
}

// The stall watchdog's timeout: unset is 20 minutes, a value is taken as
// given, and 0, which turns the watchdog off, is not read as unset.
func TestStallTimeout(t *testing.T) {
	text, c := example(t)
	if got := c.Stall(); got != 1200 {
		t.Fatalf("unset: Stall() = %d, want 1200", got)
	}
	for _, tc := range []struct {
		line string
		want int
	}{{"stall_timeout = 3600", 3600}, {"stall_timeout = 0", 0}} {
		set, err := Parse(strings.Replace(text, "# stall_timeout = 1200", tc.line, 1))
		if err != nil {
			t.Fatal(err)
		}
		if got := set.Stall(); got != tc.want {
			t.Fatalf("%s: Stall() = %d, want %d", tc.line, got, tc.want)
		}
	}
}

// Plan 281, ROUTEEXPR: the desktop advertises `gpu`, the box does not, and
// a need for a nix feature is met by nix_features as by features.
func TestTheDesktopCarriesGpuAndTheBoxDoesNot(t *testing.T) {
	c, err := Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	for _, b := range c.Builders {
		switch b.Name {
		case "desktop":
			if !b.HasFeature("gpu") || !b.HasFeature("burl-render-exact") {
				t.Errorf("desktop: gpu %v render %v", b.HasFeature("gpu"), b.HasFeature("burl-render-exact"))
			}
		case "aws", "laptop":
			if b.HasFeature("gpu") {
				t.Errorf("%s has gpu", b.Name)
			}
		}
	}
}

// Plan 281, SLOTBUDGET: the desktop's starting budget is in the example as
// comments, and uncommented it reads as given. A budget needs a stat_file
// to read and takes no negative number.
func TestBudget(t *testing.T) {
	text, c := example(t)
	for _, b := range c.Builders {
		if b.MemFloorGiB != 0 || b.MemPerBuildGiB != 0 || b.LoadCeiling != 0 {
			t.Fatalf("%s has a budget in the example; it is only commented there", b.Name)
		}
	}
	on := text
	for _, k := range []string{"mem_floor_gib = 8", "mem_per_build_gib = 4", "load_ceiling = 24"} {
		if !strings.Contains(on, "# "+k+"\n") {
			t.Fatalf("the example lacks %q", "# "+k)
		}
		on = strings.Replace(on, "# "+k+"\n", k+"\n", 1)
	}
	set, err := Parse(on)
	if err != nil {
		t.Fatal(err)
	}
	d := set.Remotes()[0]
	if d.Name != "desktop" || d.MemFloorGiB != 8 || d.MemPerBuildGiB != 4 || d.LoadCeiling != 24 {
		t.Fatalf("desktop budget = %v %v %v", d.MemFloorGiB, d.MemPerBuildGiB, d.LoadCeiling)
	}
	for _, tc := range []struct{ name, from, to, want string }{
		{"on the local builder", "check_slots = 1\n", "check_slots = 1\nload_ceiling = 24\n", "a remote builder's budget"},
		{"no stat_file", "stat_file = \"/home/paulscoder/.cache/claude-buildbox-watch/stream/stat.json\"\n", "load_ceiling = 24\n", "needs a stat_file"},
		{"negative floor", "# mem_floor_gib = 8\n", "mem_floor_gib = -1\n", "mem_floor_gib = -1"},
		{"negative per build", "# mem_per_build_gib = 4\n", "mem_per_build_gib = -4\n", "mem_per_build_gib = -4"},
		{"negative load", "# load_ceiling = 24\n", "load_ceiling = -2\n", "load_ceiling = -2"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			mutated := strings.Replace(text, tc.from, tc.to, 1)
			if mutated == text {
				t.Fatalf("%q not found", tc.from)
			}
			if _, err := Parse(mutated); err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("error = %v, want %q", err, tc.want)
			}
		})
	}
}

// DESK-WAIT: several builders may wait, but every one that waits comes
// after every one that tries: a waiter is tried as a try builder while a
// later one is left, and a try builder after it would never be reached by
// a wait. Here the desktop waits, the box tries, and a third builder, the
// last, waits.
func TestAWaiterBeforeATryBuilderIsRefused(t *testing.T) {
	text, _ := example(t)
	text = strings.Replace(text, `lock = "wait"`, `lock = "try"`, 1) // the box
	extra := `
[[builder]]
name = "attic"
kind = "remote"
preference = 9
host = "attic"
user = "nix"
system = "x86_64-linux"
ssh_key = "/k"
max_jobs = 4
speed = 1
pool = "atticcheck"
slots = 2
lock = "wait"
gate = "none"
answers = ["true"]
`
	_, err := Parse(text + extra)
	if err == nil || !strings.Contains(err.Error(), `builder "desktop" waits for a lock, but "aws", tried after it, does not`) {
		t.Fatalf("error = %v", err)
	}
}
