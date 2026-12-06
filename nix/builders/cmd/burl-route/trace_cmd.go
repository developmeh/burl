package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/run"
	"burl/builders/internal/telemetry"
)

// exportTimeout bounds the one POST a run's export makes. Nobody waits on
// it: the run has already returned (ADR-0068 §5).
const exportTimeout = 5 * time.Second

// pipeLimit is the most a run writes to its export's stdin. A Linux pipe
// holds 64 KiB, so a write under that never blocks the run; a bigger
// trace is dropped rather than waited on.
const pipeLimit = 60 << 10

// traced turns a run's spans on when ADR-0044 §4's settings say tracing is
// on, and leaves the World untouched otherwise.
func traced(w *run.World) {
	s := telemetry.Resolve(os.LookupEnv, telemetry.SettingsPath(os.LookupEnv))
	if !s.Enabled { // rule:teloff
		return
	}
	w.Trace = telemetry.New(time.Now)
	w.Machine = func(b config.Builder) telemetry.MachineStat {
		if b.Kind == "local" {
			return telemetry.ReadLocal("/proc")
		}
		return telemetry.ReadStatFile(b.StatFile, time.Now())
	}
	w.SlotsHeld = func(paths []string) int { return telemetry.HeldCount("/proc/locks", paths) }
	w.MaxRSS = func() int64 {
		var ru syscall.Rusage
		if syscall.Getrusage(syscall.RUSAGE_CHILDREN, &ru) != nil {
			return -1
		}
		return ru.Maxrss // KiB on Linux
	}
	w.Ship = func(tr *telemetry.Trace) {
		body, err := telemetry.Encode(tr, telemetry.Resource("burl-route", telemetry.HostName()))
		if err == nil {
			ship(body)
		}
	}
}

// ship starts `burl-route export` in its own session, hands it the body on
// stdin, and returns without waiting for it. Its own session puts it out
// of reach of a stall watchdog that kills the run's process group, and its
// stdout and stderr are /dev/null, so nothing it does reaches the run's
// log.
func ship(body []byte) {
	if len(body) > pipeLimit {
		return
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	cmd := exec.Command(exe, "export")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	in, err := cmd.StdinPipe()
	if err != nil {
		return
	}
	if cmd.Start() != nil {
		return
	}
	_, _ = in.Write(body)
	_ = in.Close()
	_ = cmd.Process.Release()
}

// exportStdin is `burl-route export`: one OTLP/JSON body from stdin,
// posted once. A failure is written to the cache folder's
// burl-route/last-export-error, and a success removes that file, so a
// collector that has stopped taking spans can be found without a log
// (ADR-0044 §7).
func exportStdin() int {
	body, err := io.ReadAll(io.LimitReader(os.Stdin, 1<<20))
	if err != nil || len(body) == 0 {
		return 1
	}
	s := telemetry.Resolve(os.LookupEnv, telemetry.SettingsPath(os.LookupEnv))
	if !s.Enabled {
		return 0
	}
	marker := ""
	if dir, err := os.UserCacheDir(); err == nil {
		marker = filepath.Join(dir, "burl-route", "last-export-error")
	}
	if err := telemetry.Post(s, body, exportTimeout); err != nil {
		if marker != "" {
			_ = os.MkdirAll(filepath.Dir(marker), 0o755)
			_ = os.WriteFile(marker, []byte(fmt.Sprintf("%s %s: %v\n", time.Now().UTC().Format(time.RFC3339), s.Endpoint, err)), 0o644)
		}
		return 1
	}
	if marker != "" {
		_ = os.Remove(marker)
	}
	return 0
}
