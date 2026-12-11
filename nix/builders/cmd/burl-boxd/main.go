// burl-boxd is the box side of plan 1352: what a builder runs. Slice S2
// ports nix/deskbox/deskbox.sh's gate, ask, hold and stat modes and
// nix/buildbox/stat.sh; slice S3 adds deskbox.sh's idle. The bash scripts
// stay in charge on the desktop and the box until the cutover (S4).
//
//	burl-boxd idle          one idle tick on the desktop: after IDLE_MINUTES
//	                        idle ticks, sleep by SLEEP_METHOD (suspend,
//	                        poweroff or none)
//	burl-boxd gate          the builder key's forced command: refuse while
//	                        someone is logged in (holding the refusal up
//	                        to HOLD_SECONDS after the login), else become
//	                        nix-daemon under two block inhibitors
//	burl-boxd ask           prints free, or busy <why>, and writes nothing
//	burl-boxd hold          answers as ask and, on free, renews the wrapper
//	                        lease; only the wrapper's watcher calls it
//	burl-boxd limits        prints "max-jobs N cores M", the daemon's own,
//	                        read from the system nix.conf; writes nothing
//	burl-boxd stat          stat.sh's object, one line
//	burl-boxd stat --login  the same, plus "login":"free"|"busy"
//	burl-boxd               as an ssh forced command: SSH_ORIGINAL_COMMAND
//	                        picks ask, hold, limits or gate; anything else is refused
//
// Inputs, under deskbox.sh's and stat.sh's names, each replaceable for
// the parity harness, and each defaulting to an absolute path or to a
// native reading, since a box unit gets a minimal PATH:
// LOGINCTL, NIX_DAEMON, NIX, INHIBIT, HOLD_SECONDS, SLEEP, DESK_NOW, LEASE_FILE,
// IDLE_STATE, IDLE_MINUTES, BUILDS_DIR, INHIBIT_LIST, LEASE_SECONDS,
// SLEEP_METHOD, SUSPEND, POWEROFF,
// LOADAVG, MEMINFO, STORE, PS, KWIKE_SOCKET, NVIDIA_SMI, and STAT_CMD, a command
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

func intFromEnvChecked(name string, def int) int {
	n := envInt(name, int64(def))

	// Bound check before narrowing conversion from int64 to int.
	if strconv.IntSize == 32 {
		if n < -(1<<31) || n > (1<<31)-1 {
			return def
		}
	} else {
		if n < -(1<<63) || n > (1<<63)-1 {
			return def
		}
	}

	return int(n)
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
	case "limits":
		l := &boxd.Limits{Nix: env("NIX", boxd.SystemNix(boxd.Executable)), Run: boxd.RunEnv, Stdout: os.Stdout, Stderr: os.Stderr}
		os.Exit(l.Print())
	case "stat":
		os.Exit(stat(lc, len(os.Args) > 2 && os.Args[2] == "--login"))
	case "idle":
		d := &boxd.Idle{
			Loginctl:    lc,
			State:       env("IDLE_STATE", "/var/lib/burl-deskbox/idle-ticks"),
			Limit:       int(envInt("IDLE_MINUTES", 30)),
			Builds:      env("BUILDS_DIR", "/nix/var/nix/builds"),
			InhibitList: env("INHIBIT_LIST", "/usr/bin/systemd-inhibit --list --no-legend --no-pager"),
			LeaseFile:   g.LeaseFile,
			LeaseSecs:   envInt("LEASE_SECONDS", 300),
			Now:         g.Now,
			SleepMethod: env("SLEEP_METHOD", "suspend"),
			Suspend:     env("SUSPEND", "/usr/bin/systemctl suspend"),
			Poweroff:    env("POWEROFF", "/usr/bin/systemctl poweroff"),
			Stdout:      os.Stdout,
		}
		os.Exit(d.Run())
	case "idle-poweroff":
		b := &boxd.BoxIdle{
			Limit:         int(envInt("BUILDBOX_IDLE_MINUTES", 30)),
			State:         env("IDLE_STATE", "/run/buildbox-idle/last-busy"),
			Builds:        env("BUILDS_DIR", "/nix/var/nix/builds"),
			Uptime:        env("UPTIME", "/proc/uptime"),
			Now:           os.Getenv("BOX_NOW"),
			BusyDirs:      os.Getenv("BUSY_DIRS"),
			BusySSH:       os.Getenv("BUSY_SSH"),
			BusyDirsFinal: os.Getenv("BUSY_DIRS_FINAL"),
			BusySSHFinal:  os.Getenv("BUSY_SSH_FINAL"),
			SSHPort:       intFromEnvChecked("SSH_PORT", 22),
			Poweroff:      env("POWEROFF", "/run/current-system/sw/bin/systemctl poweroff"),
			SSHDStop:      env("SSHD_STOP", "/run/current-system/sw/bin/systemctl stop sshd.service"),
			SSHDStart:     env("SSHD_START", "/run/current-system/sw/bin/systemctl start sshd.service"),
			KwikeSocket:   env("KWIKE_SOCKET", "/var/lib/kwike/.kwike/daemon.sock"),
			KwikePost:     os.Getenv("KWIKE_POST"),
			Stdout:        os.Stdout,
		}
		os.Exit(b.Run())
	case "established":
		// The native count idle-poweroff reads ssh sessions with, for one
		// port: boxd-parity.sh compares it with the real `ss` here.
		port := 22
		if len(os.Args) > 2 {
			if n, err := strconv.Atoi(os.Args[2]); err == nil {
				port = n
			}
		}
		fmt.Println(boxd.EstablishedOnPort("", port))
	default:
		fmt.Fprintln(os.Stderr, "usage: burl-boxd gate|ask|hold|limits|idle|idle-poweroff|stat [--login] (or as an ssh forced command)")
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
			SMI: os.Getenv("NVIDIA_SMI"), Stderr: os.Stderr,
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
