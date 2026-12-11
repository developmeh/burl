package main

import (
	"bytes"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestNativeInt(t *testing.T) {
	cases := []struct {
		v    string
		bits int
		want int
		ok   bool
	}{
		{"30", 64, 30, true},
		{"-5", 64, -5, true},
		{"2147483647", 32, 2147483647, true},
		{"-2147483648", 32, -2147483648, true},
		// One past each end of a 32-bit int is refused, not wrapped.
		{"2147483648", 32, 0, false},
		{"-2147483649", 32, 0, false},
		{"4294967326", 32, 0, false}, // 2^32 + 30 would wrap to 30
		{"9223372036854775808", 64, 0, false},
		{"abc", 64, 0, false},
		{"", 64, 0, false},
	}
	for _, c := range cases {
		got, ok := nativeInt(c.v, c.bits)
		if got != c.want || ok != c.ok {
			t.Errorf("nativeInt(%q, %d) = %d, %v; want %d, %v", c.v, c.bits, got, ok, c.want, c.ok)
		}
	}
}

func TestEnvNativeInt(t *testing.T) {
	t.Setenv("BOXD_TEST_INT", "")
	if got := envNativeInt("BOXD_TEST_INT", 30); got != 30 {
		t.Errorf("unset: got %d, want the default 30", got)
	}
	t.Setenv("BOXD_TEST_INT", "45")
	if got := envNativeInt("BOXD_TEST_INT", 30); got != 45 {
		t.Errorf("set: got %d, want 45", got)
	}
	t.Setenv("BOXD_TEST_INT", "forty")
	if got := envNativeInt("BOXD_TEST_INT", 30); got != 30 {
		t.Errorf("unparsable: got %d, want the default 30", got)
	}
	t.Setenv("BOXD_TEST_INT", "99999999999999999999")
	if got := envNativeInt("BOXD_TEST_INT", 30); got != 30 {
		t.Errorf("past int64: got %d, want the default 30", got)
	}
}

func TestPortFrom(t *testing.T) {
	ok := []struct {
		v    string
		want int
	}{
		{"", 22}, {"1", 1}, {"22", 22}, {"2222", 2222}, {"65535", 65535}, {"junk", 22},
	}
	for _, c := range ok {
		got, err := portFrom("SSH_PORT", c.v, 22)
		if err != nil || got != c.want {
			t.Errorf("portFrom(%q) = %d, %v; want %d, nil", c.v, got, err, c.want)
		}
	}
	for _, v := range []string{"0", "-1", "65536", "70000", "2147483648", "99999999999999999999"} {
		got, err := portFrom("SSH_PORT", v, 22)
		if err == nil {
			t.Errorf("portFrom(%q) = %d, nil; want an error", v, got)
			continue
		}
		if !strings.Contains(err.Error(), "SSH_PORT="+v) || !strings.Contains(err.Error(), "1-65535") {
			t.Errorf("portFrom(%q) error %q should name the variable, the value and the range", v, err)
		}
	}
}

func TestEnvPort(t *testing.T) {
	t.Setenv("BOXD_TEST_PORT", "70000")
	if _, err := envPort("BOXD_TEST_PORT", 22); err == nil {
		t.Error("70000 in the environment was accepted")
	}
	t.Setenv("BOXD_TEST_PORT", "2200")
	if got, err := envPort("BOXD_TEST_PORT", 22); err != nil || got != 2200 {
		t.Errorf("2200: got %d, %v", got, err)
	}
}

// TestMain lets a test run main() in a child process: the child is this
// test binary re-executed with BOXD_RUN_MAIN set.
func TestMain(m *testing.M) {
	if os.Getenv("BOXD_RUN_MAIN") == "1" {
		main()
		return
	}
	os.Exit(m.Run())
}

// A port outside 1-65535 in the environment stops idle-poweroff before it
// reads anything or powers anything off, with exit 2 and a message naming
// the variable. Every command the mode could run is pointed at a harmless
// stand-in, so a regression that lets the run proceed cannot touch the host.
func TestIdlePoweroffRefusesABadPort(t *testing.T) {
	for _, port := range []string{"0", "70000"} {
		dir := t.TempDir()
		cmd := exec.Command(os.Args[0], "idle-poweroff")
		cmd.Env = append(os.Environ(),
			"BOXD_RUN_MAIN=1", "SSH_PORT="+port,
			"IDLE_STATE="+filepath.Join(dir, "last-busy"), "BUILDS_DIR="+dir,
			"POWEROFF=/bin/true", "SSHD_STOP=/bin/true", "SSHD_START=/bin/true",
			"KWIKE_SOCKET="+filepath.Join(dir, "none.sock"))
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		err := cmd.Run()
		var ee *exec.ExitError
		if !errors.As(err, &ee) || ee.ExitCode() != 2 {
			t.Errorf("SSH_PORT=%s: err = %v, want exit 2", port, err)
		}
		if want := "SSH_PORT=" + port + " is not a port (1-65535)"; !strings.Contains(stderr.String(), want) {
			t.Errorf("SSH_PORT=%s: stderr %q lacks %q", port, stderr.String(), want)
		}
	}
}
