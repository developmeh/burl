package boxd

import (
	"bytes"
	"errors"
	"strings"
	"testing"
)

// fakeNix answers `nix ... config show <name>` from a map, and records
// every argv and environment it was given.
type fakeNix struct {
	vals  map[string]string
	fail  map[string]error
	calls [][]string
	envs  [][]string
}

func (f *fakeNix) run(argv, env []string) (string, error) {
	f.calls = append(f.calls, argv)
	f.envs = append(f.envs, env)
	name := argv[len(argv)-1]
	if err := f.fail[name]; err != nil {
		return "error: could not find setting '" + name + "'\n", err
	}
	return f.vals[name] + "\n", nil
}

func TestLimitsPrintsMaxJobsAndCores(t *testing.T) {
	f := &fakeNix{vals: map[string]string{"max-jobs": "8", "cores": "0"}}
	var out, errb bytes.Buffer
	l := &Limits{Nix: "/nix/var/nix/profiles/default/bin/nix", Run: f.run, Stdout: &out, Stderr: &errb}
	if rc := l.Print(); rc != 0 {
		t.Fatalf("rc = %d, stderr %q", rc, errb.String())
	}
	if got := out.String(); got != "max-jobs 8 cores 0\n" {
		t.Fatalf("stdout = %q", got)
	}
	for i, argv := range f.calls {
		if argv[0] != "/nix/var/nix/profiles/default/bin/nix" {
			t.Errorf("call %d ran %q, not the system nix", i, argv[0])
		}
		if strings.Join(argv[1:len(argv)-1], " ") != "--extra-experimental-features nix-command config show" {
			t.Errorf("call %d = %q", i, argv)
		}
	}
}

// The daemon reads /etc/nix/nix.conf, never this user's own config nor
// an NIX_CONFIG in the ssh session, so the read must not either.
func TestLimitsReadsOnlyTheSystemConfig(t *testing.T) {
	f := &fakeNix{vals: map[string]string{"max-jobs": "8", "cores": "0"}}
	l := &Limits{Nix: "/n", Run: f.run, Stdout: &bytes.Buffer{}, Stderr: &bytes.Buffer{}}
	l.Print()
	if len(f.envs) != 2 {
		t.Fatalf("%d nix calls, want 2", len(f.envs))
	}
	for i, env := range f.envs {
		if strings.Join(env, " ") != "NIX_USER_CONF_FILES=/dev/null" {
			t.Errorf("call %d env = %q, want only NIX_USER_CONF_FILES=/dev/null", i, env)
		}
	}
}

func TestLimitsRefusesWhatIsNotANumber(t *testing.T) {
	for name, c := range map[string]*fakeNix{
		"a failed read":       {vals: map[string]string{"cores": "0"}, fail: map[string]error{"max-jobs": errors.New("exit status 1")}},
		"an empty answer":     {vals: map[string]string{"max-jobs": "", "cores": "0"}},
		"a word":              {vals: map[string]string{"max-jobs": "auto", "cores": "0"}},
		"two lines":           {vals: map[string]string{"max-jobs": "8\nwarning: x", "cores": "0"}},
		"a failed cores read": {vals: map[string]string{"max-jobs": "8"}, fail: map[string]error{"cores": errors.New("exit status 1")}},
	} {
		var out, errb bytes.Buffer
		l := &Limits{Nix: "/n", Run: c.run, Stdout: &out, Stderr: &errb}
		if rc := l.Print(); rc != 1 {
			t.Errorf("%s: rc = %d, want 1", name, rc)
		}
		if out.Len() != 0 {
			t.Errorf("%s: printed %q; a half answer must print nothing", name, out.String())
		}
		if !strings.Contains(errb.String(), "burl-deskbox: limits:") {
			t.Errorf("%s: stderr = %q", name, errb.String())
		}
	}
}

func TestSystemNixIsTheFirstThatExists(t *testing.T) {
	have := map[string]bool{"/run/current-system/sw/bin/nix": true}
	if got := SystemNix(func(p string) bool { return have[p] }); got != "/run/current-system/sw/bin/nix" {
		t.Errorf("on NixOS: %q", got)
	}
	have["/nix/var/nix/profiles/default/bin/nix"] = true
	if got := SystemNix(func(p string) bool { return have[p] }); got != "/nix/var/nix/profiles/default/bin/nix" {
		t.Errorf("with the default profile: %q", got)
	}
}
