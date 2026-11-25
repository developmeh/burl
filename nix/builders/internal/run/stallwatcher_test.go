package run

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/stall"
)

// Plan 1352, WAKEWAIT AC 6, a shape the plan had not tried. The stall
// watchdog reads the run's log for a write; the desktop watcher writes to
// that same log. A desktop that stops answering mid-run, while the AWS box
// cannot be woken either, made the watcher say "waking ... failed; trying
// again" at every poll, and each line renewed the log's mtime, so a run with
// nothing else to say was never seen to be silent.
//
// The command is a `sleep`, which prints nothing, in the real stall.Watch,
// writing to the same file the world's watcher does.
func TestAWatcherThatKeepsFailingDoesNotHideAStall(t *testing.T) {
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	for i := range cfg.Builders {
		if cfg.Builders[i].Gate == "login" {
			cfg.Builders[i].WatchPoll = 1
		}
	}
	log, err := os.Create(filepath.Join(t.TempDir(), "run.log"))
	if err != nil {
		t.Fatal(err)
	}
	defer log.Close()
	w := &World{
		Cfg: cfg, Kind: "boxcheck", Argv: []string{"just", "check"},
		Probes:  fakeProbes{},
		Answers: func(config.Builder) bool { return false },
		// The desktop was free at the start and then stops answering; the
		// box cannot be woken.
		Hold:        func(config.Builder) string { return "" },
		WakeCommand: func(config.Builder, *os.File) error { return os.ErrDeadlineExceeded },
		Exec: func([]string, []string, []*os.File) int {
			cmd := exec.Command("sleep", "30")
			wd := stall.Watch{Timeout: 3 * time.Second, Poll: 500 * time.Millisecond, Grace: time.Second, Out: log, Err: log, Report: log}
			cmd.Stdout, cmd.Stderr = log, log
			if stalled, _ := wd.Run(cmd); stalled {
				return stall.Exit
			}
			return 0
		},
		Stderr: log, Now: time.Now, Sleep: time.Sleep,
		Pid: os.Getpid(), Start: "1", Pwd: "/r", Proc: "/proc", BoxRepo: "/r",
	}
	start := time.Now()
	rc := w.Run()
	took := time.Since(start)
	text, _ := os.ReadFile(log.Name())
	if rc != stall.Exit || took > 12*time.Second {
		t.Fatalf("rc %d after %v, want %d within 12 s (the log kept being written):\n%s", rc, took, stall.Exit, text)
	}
	if n := strings.Count(string(text), "\nburl-buildslot: waking the AWS box failed"); n > 1 {
		t.Fatalf("the failed wake was announced %d times:\n%s", n, text)
	}
}
