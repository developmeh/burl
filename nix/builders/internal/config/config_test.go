package config

import (
	"os"
	"sort"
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
	if got, want := strings.Join(names, " "), "desktop:remote:try aws:remote:wait laptop:local:"; got != want {
		t.Fatalf("builders in order = %q, want %q", got, want)
	}
	d := c.Remotes()[0]
	if d.Gate != "login" || d.Wake != "wol" || d.WakeTimeout != 30 || d.NoAnswerTTL != 600 || d.HoldSeconds != 60 || d.WatchPoll != 15 || d.NoAnswerFile != "desk-noanswer" {
		t.Fatalf("desktop = %+v", d)
	}
	if a := c.Remotes()[1]; a.Slots != 3 || a.Pool != "boxcheck" || a.Wake != "aws" || a.Sleep != "aws-stop" {
		t.Fatalf("aws = %+v", a)
	}
	if l := c.Local(); l == nil || l.Slots != 4 || l.CheckPool != "check" || l.CheckSlots != 1 {
		t.Fatalf("laptop = %+v", l)
	}
}

// The machines text is today's /etc/nix/machines, line for line (the
// file's order is not significant to nix: it ranks by speed factor).
func TestMachinesIsTodaysFile(t *testing.T) {
	_, c := example(t)
	want, err := os.ReadFile("../../testdata/etc-nix-machines")
	if err != nil {
		t.Fatal(err)
	}
	sorted := func(s string) string {
		l := strings.Split(strings.TrimRight(s, "\n"), "\n")
		sort.Strings(l)
		return strings.Join(l, "\n")
	}
	if got := c.Machines(); sorted(got) != sorted(string(want)) {
		t.Fatalf("machines =\n%s\nwant\n%s", got, want)
	}
}

func TestValidationRefuses(t *testing.T) {
	text, _ := example(t)
	cases := []struct{ name, from, to, want string }{
		{"unknown key", `lock = "try"`, `lokc = "try"`, "unknown key"},
		{"bad lock", `lock = "try"`, `lock = "maybe"`, `lock = "maybe"`},
		{"bad gate", `gate = "login"`, `gate = "sometimes"`, `gate = "sometimes"`},
		{"bad wake", `wake = "wol"`, `wake = "magic"`, `wake = "magic"`},
		{"bad sleep", `sleep = "suspend"`, `sleep = "nap"`, `sleep = "nap"`},
		{"wol without mac", `wol_mac = "6c02e041fb95"`, `wol_mac = "6c:02"`, "wol_mac"},
		{"duplicate preference", "preference = 2", "preference = 1", "preference 1"},
		{"duplicate pool", `pool = "boxcheck"`, `pool = "deskcheck"`, "another builder's"},
		{"two waiters", `lock = "try"`, `lock = "wait"`, "exactly one"},
		{"no waiter", `lock = "wait"`, `lock = "try"`, "exactly one"},
		{"waiter not last", "preference = 1\n", "preference = 9\n", "not the last"},
		{"speed disagrees with preference", "speed = 4", "speed = 1", "nix ranks builders by speed"},
		{"login gate without ask", "ask = [", "# ask = [", "needs an ask command"},
		{"zero slots", "slots = 3", "slots = 0", "slots must be at least 1"},
		{"spaces in host", `host = "buildbox"`, `host = "build box"`, "no spaces"},
		{"noanswer file names a lock", `noanswer_file = "desk-noanswer"`, `noanswer_file = "boxcheck1"`, "a lock file's name"},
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
