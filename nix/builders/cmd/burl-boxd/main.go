// burl-boxd is the box side of plan 1352: what a builder runs. Slice S2
// ports nix/deskbox/deskbox.sh's gate, ask, hold and stat modes and
// nix/buildbox/stat.sh. The bash scripts stay in charge on the desktop and
// the box until the cutover (S4); idle and sleep are slice S3.
//
//	burl-boxd gate          the builder key's forced command: refuse while
//	                        someone is logged in (holding the refusal up
//	                        to HOLD_SECONDS after the login), else become
//	                        nix-daemon under two block inhibitors
//	burl-boxd ask           prints free, or busy <why>, and writes nothing
//	burl-boxd hold          answers as ask and, on free, renews the wrapper
//	                        lease; only the wrapper's watcher calls it
//	burl-boxd stat          stat.sh's object, one line
//	burl-boxd stat --login  the same, plus "login":"free"|"busy"
//	burl-boxd               as an ssh forced command: SSH_ORIGINAL_COMMAND
//	                        picks ask, hold or gate; anything else is refused
//
// Inputs, under deskbox.sh's and stat.sh's names, each replaceable for
// the parity harness, and each defaulting to an absolute path or to a
// native reading, since a box unit gets a minimal PATH:
// LOGINCTL, NIX_DAEMON, INHIBIT, HOLD_SECONDS, SLEEP, DESK_NOW, LEASE_FILE,
// LOADAVG, MEMINFO, STORE, PS, KWIKE_SOCKET, and STAT_CMD, a command
// whose output replaces the native object for `stat --login`, as
// deskbox.sh's STAT_SH does.
package main

import (
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"

	"burl/builders/internal/boxd"
)

func env(name, def string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return def
}

func envInt(name string, def int64) int64 {
	if v := os.Getenv(name); v != "" {
		if n, err := strconv.ParseInt(v, 10, 64); err == nil {
			return n
		}
	}
	return def
}

func main() {
	lc := boxd.Command(env("LOGINCTL", "/usr/bin/loginctl"))
	g := &boxd.Gate{
		Loginctl:  lc,
		Inhibit:   env("INHIBIT", "/usr/bin/systemd-inhibit"),
		NixDaemon: env("NIX_DAEMON", "/nix/var/nix/profiles/default/bin/nix-daemon"),
		Hold:      envInt("HOLD_SECONDS", 60),
		Sleep:     os.Getenv("SLEEP"),
		Now:       envInt("DESK_NOW", time.Now().Unix()),
		LeaseFile: env("LEASE_FILE", "/home/samuraipanzer/.local/state/burl-deskbox/lease"),
		Exec:      boxd.Exec,
		Stdout:    os.Stdout,
		Stderr:    os.Stderr,
	}
	mode := ""
	if len(os.Args) > 1 {
		mode = os.Args[1]
	}
	if mode == "" {
		var why string
		if mode, why = boxd.Route(os.Getenv("SSH_ORIGINAL_COMMAND")); mode == "" {
			fmt.Fprintln(os.Stderr, why)
			os.Exit(2)
		}
	}
	switch mode {
	case "gate":
		os.Exit(g.RunGate())
	case "ask":
		os.Exit(g.Ask(false)) // rule:askpure
	case "hold":
		os.Exit(g.Ask(true))
	case "stat":
		os.Exit(stat(lc, len(os.Args) > 2 && os.Args[2] == "--login"))
	case "idle":
		fmt.Fprintln(os.Stderr, "burl-boxd: idle is plan 1352's slice S3; nix/deskbox/deskbox.sh idle is in charge")
		os.Exit(2)
	default:
		fmt.Fprintln(os.Stderr, "usage: burl-boxd gate|ask|hold|stat [--login] (or as an ssh forced command)")
		os.Exit(2)
	}
}

func stat(lc boxd.Loginctl, login bool) int {
	var obj string
	if cmdline := os.Getenv("STAT_CMD"); cmdline != "" {
		argv := strings.Fields(cmdline)
		out, err := exec.Command(argv[0], argv[1:]...).Output()
		if err != nil {
			return 1
		}
		obj = strings.TrimRight(string(out), "\n")
		if !strings.HasPrefix(obj, "{") || !strings.HasSuffix(obj, "}") { // rule:object
			fmt.Fprintf(os.Stderr, "burl-deskbox: stat.sh printed no object: %s\n", obj)
			return 1
		}
	} else {
		var err error
		obj, err = boxd.Stat(boxd.StatInputs{
			LoadAvg: os.Getenv("LOADAVG"), MemInfo: os.Getenv("MEMINFO"), Store: os.Getenv("STORE"),
			PS: os.Getenv("PS"), Socket: os.Getenv("KWIKE_SOCKET"),
		})
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
	}
	if login {
		state := "free"
		if busy, _ := boxd.LoggedIn(lc); busy { // rule:statlogin
			state = "busy"
		}
		obj = strings.TrimSuffix(obj, "}") + `,"login":"` + state + `"}`
	}
	fmt.Println(obj)
	return 0
}
