package boxd

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// Gate holds what the gate and ask read, every external command among it
// replaceable, under deskbox.sh's input names (the CLI fills it from the
// environment). Defaults are absolute paths: a box unit gets a minimal
// PATH, and nothing here may depend on one.
type Gate struct {
	Loginctl Loginctl
	// Inhibit is systemd-inhibit, as a command line.
	Inhibit string
	// NixDaemon is the daemon the gate execs when nobody is logged in.
	NixDaemon string
	// Hold is how long after the newest local login a refusal is held.
	Hold int64
	// Sleep, when set, is the command the hold runs, given the seconds;
	// unset, the hold sleeps in-process.
	Sleep string
	Now   int64
	// LeaseFile is the wrapper lease hold renews (plan 281, DESKSLEEP).
	LeaseFile string
	// Exec replaces this process with argv. Replaceable for a test.
	Exec func(argv []string) error
	// sleepFn, when set, replaces the hold's sleep. For a test.
	sleepFn func(seconds int64)
	Stdout  io.Writer
	Stderr  io.Writer
}

const inhibitWhy = "nix build for the laptop (burl deskbox)"

// Route picks the mode from an ssh forced command's SSH_ORIGINAL_COMMAND,
// as deskbox.sh does with no mode argument: `ask`, or nix-daemon's own
// `nix-daemon --stdio` (by any path), and, read-only and bare, `limits`
// (plan 281, SSHNG-LIMITS); nothing else, `limits` with an argument
// included.
func Route(sshCommand string) (string, string) {
	switch {
	case sshCommand == "ask":
		return "ask", ""
	case sshCommand == "hold": // rule:holdroute
		return "hold", ""
	case sshCommand == "limits": // rule:limitsroute
		return "limits", ""
	case sshCommand == "nix-daemon --stdio" || strings.HasSuffix(sshCommand, "/nix-daemon --stdio"): // rule:route
		return "gate", ""
	}
	shown := sshCommand
	if shown == "" {
		shown = "(an interactive login)"
	}
	return "", fmt.Sprintf("burl-deskbox: this key runs only nix-daemon --stdio, ask, hold or limits, not: %s", shown)
}

// Ask prints "free", or "busy <why>", and writes nothing: any probe may
// call it as often as it likes, burl-route plan among them.
//
// Hold (renew true) answers byte for byte as ask and, on free, also
// renews the wrapper lease that keeps the desktop awake (plan 281,
// DESKSLEEP). Only the wrapper's watcher calls it, every 15 s while it
// holds the desktop's lock. ANY CALLER THAT HOLDS PERIODICALLY KEEPS THE
// DESKTOP AWAKE, so nothing else may call it. Plain ask never renews: a
// desktop that answers free while its build path fails is asked by every
// route attempt and built on by none, and a renewing ask would keep it
// awake for good.
func (g *Gate) Ask(renew bool) int {
	if busy, why := LoggedIn(g.Loginctl); busy {
		fmt.Fprintf(g.Stdout, "busy %s\n", why)
		return 0
	}
	if renew { // rule:renew
		_ = g.renewLease()
	}
	fmt.Fprintln(g.Stdout, "free")
	return 0
}

// renewLease writes the time beside the lease and renames it over, so
// idle never reads half a number. A failed write changes nothing about
// the answer.
func (g *Gate) renewLease() error {
	tmp := fmt.Sprintf("%s.tmp.%d", g.LeaseFile, os.Getpid())
	if err := os.MkdirAll(filepath.Dir(g.LeaseFile), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(tmp, []byte(fmt.Sprintf("%d\n", g.Now)), 0o644); err != nil {
		os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, g.LeaseFile); err != nil {
		os.Remove(tmp)
		return err
	}
	return nil
}

// RunGate is the forced command on the builder's key. While someone is
// logged in it refuses (exit 1), first holding the refusal until Hold
// seconds after the newest login: the laptop wakes the AWS box when it
// sees the login, about 30 s from stopped, and a refusal before that box
// answers would fail the derivation outright. Held, the connection runs
// nothing here, and nix then takes the refusal to the AWS box. A login
// time that cannot be read is not held.
//
// While nobody is logged in it becomes nix-daemon, under two block
// inhibitors, sleep and then idle, one inside the other: nothing may
// suspend the machine under a running build. Not one inhibitor for
// sleep:idle, which logind refuses from an ssh session though it allows
// each alone (measured on the desktop, systemd 255, 2026-11-16). A refused
// inhibitor fails the connection, so a build never runs unprotected.
func (g *Gate) RunGate() int {
	if busy, why := LoggedIn(g.Loginctl); busy { // rule:gatebusy
		if since, ok := SecondsSinceLogin(g.Loginctl, g.Now); ok && since < g.Hold { // rule:gatehold
			fmt.Fprintf(g.Stderr, "burl-deskbox: someone logged in at the desktop %d s ago; holding the refusal %d s so the AWS box can wake\n", since, g.Hold-since)
			g.sleep(g.Hold - since) // rule:holdlen
		}
		fmt.Fprintf(g.Stderr, "burl-deskbox: refusing a build, someone is logged in at the desktop (%s)\n", why) // rule:stderr
		return 1
	}
	inhibit := strings.Fields(g.Inhibit)
	argv := append([]string{}, inhibit...)
	argv = append(argv, "--what=sleep", "--mode=block", "--who=burl", "--why="+inhibitWhy) // rule:inhibit
	argv = append(argv, inhibit...)
	argv = append(argv, "--what=idle", "--mode=block", "--who=burl", "--why="+inhibitWhy)
	argv = append(argv, strings.Fields(g.NixDaemon)...)
	argv = append(argv, "--stdio")
	if err := g.Exec(argv); err != nil {
		// As bash's `exec` of a missing command: exit 127. The message is
		// ours, not bash's "exec: ...: not found"; nix reads either as a
		// refused builder, so it fails closed the same way.
		fmt.Fprintf(g.Stderr, "burl-deskbox: %v\n", err)
		if errors.Is(err, exec.ErrNotFound) || errors.Is(err, os.ErrNotExist) {
			return 127 // rule:exec127
		}
		return 126
	}
	return 0
}

func (g *Gate) sleep(seconds int64) {
	if g.sleepFn != nil {
		g.sleepFn(seconds)
		return
	}
	if g.Sleep == "" {
		time.Sleep(time.Duration(seconds) * time.Second)
		return
	}
	argv := append(strings.Fields(g.Sleep), fmt.Sprint(seconds))
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Stdout, cmd.Stderr = g.Stdout, g.Stderr
	_ = cmd.Run()
}

// Exec replaces the process with argv, keeping stdio: the ssh channel is
// nix-daemon's from here on.
func Exec(argv []string) error {
	path, err := exec.LookPath(argv[0])
	if err != nil {
		return err
	}
	return syscall.Exec(path, argv, os.Environ())
}
