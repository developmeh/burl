// Package stall is `burl-route run`'s watchdog (plan 281, STALL
// WATCHDOG): a command whose logs stop changing for a whole timeout is
// killed, process group and all, so the slot it holds goes to the next
// waiter instead of being held by a dead check for hours. On 2026-11-19
// dead checks held box and desk slots for about 8 hours in total, each
// one stuck on a builder that had gone away.
//
// What counts as a log write, and why it is not just the run's output:
// `just check > LOG` writes LOG only at its start and its end. In
// between, the whole `nix flake check` goes to an inner log it names in
// LOG with a line `logs  ->  /tmp/.../burl-flake-check-XXXX.log`. A
// watchdog on LOG alone would kill every healthy check. So the activity
// is the newest modification time among the run's stdout and stderr,
// when they are regular files, and every file a `logs -> PATH` line in
// them names.
//
// It never pipes the command's output, so a command sees the same
// stdout and stderr it would without the watchdog. A run with neither
// stdout nor stderr on a regular file (a terminal, a pipe) has nothing
// to watch and runs as it always did, unwatched, after one line saying
// so.
package stall

import (
	"bufio"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// Exit is the status of a run the watchdog killed, as timeout(1)'s.
const Exit = 124

// Default is the timeout when the config and the environment say
// nothing: the longest silent phase a healthy run is allowed. 20 min is
// longer than any phase measured (a large `copying path` that writes
// nothing while it copies, a release compile).
const Default = 20 * time.Minute

// named finds a `logs -> PATH` line.
var named = regexp.MustCompile(`^\s*logs\s+->\s+(\S+)\s*$`)

// Watch is one run's watchdog.
type Watch struct {
	// Timeout is the longest the logs may go unwritten; 0 turns the
	// watchdog off.
	Timeout time.Duration
	// Poll is how often the logs are looked at; 0 is a quarter of the
	// timeout, at most 30 s.
	Poll time.Duration
	// Grace is the wait between SIGTERM and SIGKILL; 0 is 10 s.
	Grace time.Duration
	// Out and Err are the run's own stdout and stderr, whose targets
	// are watched when they are regular files.
	Out, Err *os.File
	// Report is where the watchdog's own lines go: the run's stderr.
	Report io.Writer
	// Now is the clock.
	Now func() time.Time
}

// source is one watched file: its target, read through /proc so a file
// given by descriptor is read by its own name.
type source struct {
	path   string
	output bool  // the run's own stdout or stderr, scanned for names
	offset int64 // how far a scan has read
	carry  string
}

// Run runs cmd, which must not have been started. stalled says the
// watchdog killed it; otherwise err is cmd.Wait's (or cmd.Start's).
func (w Watch) Run(cmd *exec.Cmd) (stalled bool, err error) {
	// One line says whether the watchdog armed, and why not, so a log that
	// goes silent shows whether it ever started (plan 1352, WAKEWAIT AC 6).
	if w.Timeout <= 0 {
		fmt.Fprintln(w.Report, "burl-buildslot: stall watchdog off: stall_timeout is 0")
		return false, cmd.Run()
	}
	var sources []*source
	var seen []os.FileInfo
	for _, f := range []*os.File{w.Out, w.Err} {
		if f == nil {
			continue
		}
		st, err := f.Stat()
		if err != nil || !st.Mode().IsRegular() {
			continue
		}
		dup := false
		for _, s := range seen {
			dup = dup || os.SameFile(s, st) // stdout and stderr on one file are one file // rule:stalldedupe
		}
		if dup {
			continue
		}
		seen = append(seen, st)
		sources = append(sources, &source{path: fmt.Sprintf("/proc/self/fd/%d", f.Fd()), output: true})
	}
	if len(sources) == 0 {
		fmt.Fprintln(w.Report, "burl-buildslot: stall watchdog off: no log file to watch (stdout and stderr are not files)")
		return false, cmd.Run()
	}
	fmt.Fprintf(w.Report, "burl-buildslot: stall watchdog on: %d s, watching %d file(s)\n", int(w.Timeout.Seconds()), len(sources)) // rule:stallbeat
	if w.Poll <= 0 {
		w.Poll = min(w.Timeout/4, 30*time.Second)
	}
	if w.Grace <= 0 {
		w.Grace = 10 * time.Second
	}
	if w.Now == nil {
		w.Now = time.Now
	}

	// Its own process group, so the kill reaches everything the command
	// started. Signals sent to burl-route are passed on to that group,
	// so a Ctrl-C or a `kill -TERM -<burl-route's group>` still reaches
	// the command, as it did when the two shared a group.
	if cmd.SysProcAttr == nil {
		cmd.SysProcAttr = &syscall.SysProcAttr{}
	}
	cmd.SysProcAttr.Setpgid = true
	started := w.Now()
	if err := cmd.Start(); err != nil {
		return false, err
	}
	group := cmd.Process.Pid
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	sigs := make(chan os.Signal, 4)
	signal.Notify(sigs, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	defer signal.Stop(sigs)

	tick := time.NewTicker(w.Poll)
	defer tick.Stop()
	for {
		select {
		case err := <-done:
			return false, err
		case s := <-sigs:
			_ = syscall.Kill(-group, s.(syscall.Signal))
		case <-tick.C:
			last, newest := w.scan(&sources, started)
			now := w.Now()
			if now.Sub(last) >= w.Timeout { // rule:stall
				fmt.Fprintf(w.Report, "burl-buildslot: STALLED: no log write since %s (%d min), last line: %s\n",
					last.Format("15:04"), int(now.Sub(last).Minutes()), lastLine(newest))
				fmt.Fprintf(w.Report, "burl-buildslot: killing process group %d and freeing the slot\n", group)
				// Not done when the leader is: a signal reaches the rest of
				// the group in its own time, and until the last member is
				// gone it may still hold the slot's lock. So wait, bounded,
				// for the whole group, and only then return.
				reaped := false
				gone := func(within time.Duration) bool {
					deadline := time.Now().Add(within)
					for {
						if !reaped {
							select {
							case <-done:
								reaped = true
							default:
							}
						}
						if reaped && !liveIn("/proc", group) {
							return true
						}
						if time.Now().After(deadline) {
							return false
						}
						time.Sleep(20 * time.Millisecond)
					}
				}
				signalGroup(group, syscall.SIGTERM)
				if !gone(w.Grace) {
					signalGroup(group, syscall.SIGKILL)
					gone(w.Grace)
				}
				if !reaped {
					<-done
				}
				return true, nil
			}
		}
	}
}

// signalGroup signals every process in the group, not only its leader.
func signalGroup(group int, sig syscall.Signal) {
	_ = syscall.Kill(-group, sig) // rule:stallgroup
}

// liveIn is whether any process in the group still runs, read off
// proc's stat files. A zombie, dead and waiting for its parent to reap
// it, holds no file and does not count.
func liveIn(proc string, group int) bool {
	entries, err := os.ReadDir(proc)
	if err != nil {
		return false
	}
	for _, e := range entries {
		if e.Name()[0] < '0' || e.Name()[0] > '9' {
			continue
		}
		raw, err := os.ReadFile(proc + "/" + e.Name() + "/stat")
		if err != nil {
			continue
		}
		s := string(raw)
		i := strings.LastIndexByte(s, ')')
		if i < 0 {
			continue
		}
		// After the command's name: state, ppid, pgrp, ...
		f := strings.Fields(s[i+1:])
		if len(f) < 3 || f[0] == "Z" || f[0] == "X" {
			continue
		}
		if pg, err := strconv.Atoi(f[2]); err == nil && pg == group {
			return true
		}
	}
	return false
}

// scan reads what the run's own outputs gained since the last scan for
// `logs -> PATH` lines, adding each named file, and returns the newest
// write among them all (never before the run started) and the path of
// the file that wrote it.
func (w Watch) scan(sources *[]*source, started time.Time) (time.Time, string) {
	for _, s := range *sources {
		if !s.output {
			continue
		}
		for _, p := range s.names() {
			if !has(*sources, p) {
				*sources = append(*sources, &source{path: p})
			}
		}
	}
	newest, newestAt := (*sources)[0].path, time.Time{}
	for _, s := range *sources {
		if st, err := os.Stat(s.path); err == nil && st.ModTime().After(newestAt) {
			newest, newestAt = s.path, st.ModTime()
		}
	}
	if newestAt.After(started) {
		return newestAt, newest
	}
	return started, newest
}

func has(sources []*source, path string) bool {
	for _, s := range sources {
		if s.path == path {
			return true
		}
	}
	return false
}

// names returns the paths named by `logs -> PATH` lines written since
// the last call. A line still being written is carried to the next one.
func (s *source) names() []string {
	f, err := os.Open(s.path)
	if err != nil {
		return nil
	}
	defer f.Close()
	if _, err := f.Seek(s.offset, io.SeekStart); err != nil {
		return nil
	}
	data, _ := io.ReadAll(io.LimitReader(f, 1<<20))
	s.offset += int64(len(data))
	text := s.carry + string(data)
	lines := strings.Split(text, "\n")
	s.carry = lines[len(lines)-1]
	var out []string
	for _, l := range lines[:len(lines)-1] {
		if m := named.FindStringSubmatch(l); m != nil {
			out = append(out, m[1])
		}
	}
	return out
}

// lastLine is the last non-blank line of the file, from its last 4 KiB,
// cut to 200 characters, so the STALLED line says where it stopped.
func lastLine(path string) string {
	f, err := os.Open(path)
	if err != nil {
		return "(unreadable)"
	}
	defer f.Close()
	if st, err := f.Stat(); err == nil && st.Size() > 4096 {
		_, _ = f.Seek(st.Size()-4096, io.SeekStart)
	}
	line := ""
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 8192), 8192)
	for sc.Scan() {
		if t := strings.TrimSpace(sc.Text()); t != "" {
			line = t
		}
	}
	if line == "" {
		return "(none)"
	}
	if len(line) > 200 {
		line = line[:200] + "..."
	}
	return line
}
