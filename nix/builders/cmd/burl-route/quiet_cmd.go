package main

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/quiet"
	"burl/builders/internal/telemetry"
)

// flockLock is a lock file held with flock, as a run holds its slot.
type flockLock struct{ f *os.File }

func (l flockLock) Release() { l.f.Close() }

// quietCmd is `burl-route quiet [--wait SECONDS] -- CMD...` (plan 281,
// PERF-QUIET-B'): run CMD with the builder of this run's lock to itself,
// for as long as CMD runs. internal/quiet says how.
func quietCmd(cfg *config.Config, args []string) int {
	wait := 1800 * time.Second
	for len(args) > 0 && args[0] != "--" {
		if args[0] == "--wait" && len(args) > 1 {
			n, err := strconv.Atoi(args[1])
			if err != nil || n < 0 { // rule:quietwaitarg
				fmt.Fprintf(os.Stderr, "burl-route quiet: --wait %q is not a whole number of seconds\n", args[1])
				return 2
			}
			wait = time.Duration(n) * time.Second
			args = args[2:]
			continue
		}
		fmt.Fprintln(os.Stderr, "usage: burl-route quiet [--wait SECONDS] -- CMD...")
		return 2
	}
	if len(args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: burl-route quiet [--wait SECONDS] -- CMD...")
		return 2
	}
	argv := args[1:]
	// Caught only while the window waits: a signal then lets go of what it
	// took. While the command runs, a signal ends this process as it ends
	// the command, and the kernel lets go of the flocks with it.
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM, syscall.SIGHUP)
	var tr *telemetry.Trace
	var root *telemetry.Span
	if s := telemetry.Resolve(os.LookupEnv, telemetry.SettingsPath(os.LookupEnv)); s.Enabled {
		tr = telemetry.New(time.Now)
		root = tr.Root("burl.route.quiet")
	}
	rc := quiet.Window(cfg, os.Getenv("BURL_ROUTE_LOCK"), wait, quiet.Deps{
		Try: func(path string) quiet.Lock {
			f, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
			if err != nil {
				return nil
			}
			if syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
				f.Close()
				return nil
			}
			return flockLock{f}
		},
		// A blocking flock: the kernel hands the lock to this waiter when its
		// holder lets go, before a new run's try can have it (QUIET-HOLD).
		Wait: func(path string) quiet.Lock {
			f, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
			if err != nil {
				return nil
			}
			for {
				err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX)
				if err == nil {
					return flockLock{f}
				}
				if err != syscall.EINTR {
					f.Close()
					return nil
				}
			}
		},
		Holder: func(path string) string {
			f, err := os.Open(path)
			if err != nil {
				return ""
			}
			defer f.Close()
			sc := bufio.NewScanner(f)
			if sc.Scan() {
				return sc.Text()
			}
			return ""
		},
		Now:   time.Now,
		After: time.After,
		Stop:  stop,
		Run: func() int {
			signal.Stop(stop)
			// No watchdog of its own: the run this is inside has one.
			cmd := exec.Command(argv[0], argv[1:]...)
			cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
			return exitStatus(argv[0], cmd.Run())
		},
		Stderr: os.Stderr,
		Trace:  tr,
	})
	if tr != nil {
		tr.End(root)
		if body, err := telemetry.Encode(tr, telemetry.Resource("burl-route", telemetry.HostName())); err == nil {
			ship(body)
		}
	}
	return rc
}
