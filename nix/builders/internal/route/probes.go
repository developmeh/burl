package route

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/telemetry"
)

// Live backs Probes with the real world, read-only. Each command is the
// builder's own from builders.toml, run with stdin from /dev/null and cut
// off at the builder's ask_timeout, the whole command and not only its
// connect.
type Live struct {
	Now func() time.Time
	// Proc is /proc, replaceable for a test.
	Proc string
}

func run(argv []string, timeout int, combined bool) (string, error) {
	if len(argv) == 0 {
		return "", fmt.Errorf("no command")
	}
	// timeout 0 is no deadline: the wrapper's own box ping has none.
	ctx, cancel := context.Background(), context.CancelFunc(func() {})
	if timeout > 0 {
		ctx, cancel = context.WithTimeout(ctx, time.Duration(timeout)*time.Second)
	}
	defer cancel()
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	var out bytes.Buffer
	cmd.Stdout = &out
	if combined {
		cmd.Stderr = &out
	}
	// A child that keeps the pipe open after the kill must not hold us.
	cmd.WaitDelay = time.Second
	err := cmd.Run()
	return out.String(), err
}

// Spill runs every builder's probe at once, each under its own bound.
func (Live) Spill(bs []config.Builder) []SpillResult {
	out := make([]SpillResult, len(bs))
	var wg sync.WaitGroup
	for i, b := range bs {
		wg.Add(1)
		go func() {
			defer wg.Done()
			out[i] = SpillProbe(b)
		}()
	}
	wg.Wait()
	return out
}

// SpillProbe is one builder's: its path command, or its answers command
// when it has none, cut off at its ask_timeout. Unlike Answers it is
// always bounded: a builder that holds a connection open without
// answering (TCP open, ssh silent at the banner) is the case it is for.
func SpillProbe(b config.Builder) SpillResult {
	argv := b.Path
	if len(argv) == 0 {
		argv = b.Answers
	}
	start := time.Now()
	out, err := run(argv, b.AskTimeout, true)
	lines := strings.Split(strings.TrimRight(out, "\n"), "\n")
	r := SpillResult{OK: err == nil, Last: lines[len(lines)-1]}
	if err != nil && time.Since(start) >= time.Duration(b.AskTimeout)*time.Second {
		r.TimedOut = true
	}
	return r
}

func (Live) Readable(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	f.Close()
	return true
}

func (Live) Ask(b config.Builder) string {
	out, _ := run(b.Ask, b.AskTimeout, false)
	line, _, _ := strings.Cut(out, "\n")
	return line
}

func (Live) Path(b config.Builder) (bool, string) {
	out, err := run(b.Path, b.AskTimeout, true)
	lines := strings.Split(strings.TrimRight(out, "\n"), "\n")
	return err == nil, lines[len(lines)-1]
}

// Answers has no deadline, as the wrapper's box_answers has none: a
// box that is booting, or mid idle-stop, can take longer than an ask
// timeout to answer, and the wrapper then sees it answer and wakes
// nothing (burl-support, G1).
func (Live) Answers(b config.Builder) bool {
	_, err := run(b.Answers, 0, true)
	return err == nil
}

func (l Live) Age(path string) (int64, bool) {
	st, err := os.Stat(path)
	if err != nil {
		return 0, false
	}
	now := time.Now
	if l.Now != nil {
		now = l.Now
	}
	return now().Unix() - st.ModTime().Unix(), true
}

// Held reports whether any process holds a flock on the file, read off
// /proc/<pid>/fdinfo, whose "lock:" lines name the locks owned through
// that open file. It never opens the lock file, so it neither creates
// one nor contends for it, even for an instant: a wrapper's `flock -n`
// at that moment would read the lock as busy and go elsewhere.
//
// Not /proc/locks. The wrapper locks through flock(1), whose pid is the
// one recorded and has exited by the time anyone reads it; a kernel may
// then leave the lock out of /proc/locks altogether (measured on the
// desktop builder's sandbox, 2026-11-16: a held lock, an empty
// /proc/locks). fdinfo is read through the holder's own fd, which stays
// open for as long as the lock is held. Only processes whose /proc entries
// this user can read are seen, which covers every wrapper.
//
// A holder must also name the lock by the same path, in the same mount
// namespace: an fd's link text is its path as the holder's namespace
// sees it. A holder that reached the slot dir through another bind
// mount, or from inside a sandbox, would not match, and the lock would
// read as free. Every holder today is a wrapper beside burl-route, using
// the same slot dir (burl-support's residual on S1, 2026-11-17).
func (l Live) Held(path string) bool {
	var want syscall.Stat_t
	if err := syscall.Stat(path, &want); err != nil {
		return false
	}
	// The fds are matched by their link text and fdinfo's ino: line, never
	// by stat-ing the target: a stat follows the fd to its file, and an fd
	// on a hung FUSE or NFS mount would block it, and the whole plan with
	// it (burl-support, F2). The lock file's own path is resolved once.
	resolved, err := filepath.EvalSymlinks(path)
	if err != nil {
		return false
	}
	if abs, err := filepath.Abs(resolved); err == nil {
		resolved = abs
	}
	inoLine := fmt.Sprintf("ino:\t%d", want.Ino)
	proc := l.Proc
	if proc == "" {
		proc = "/proc"
	}
	pids, _ := os.ReadDir(proc)
	for _, p := range pids {
		if p.Name()[0] < '0' || p.Name()[0] > '9' {
			continue
		}
		fds, err := os.ReadDir(filepath.Join(proc, p.Name(), "fd"))
		if err != nil {
			continue
		}
		for _, fd := range fds {
			if target, err := os.Readlink(filepath.Join(proc, p.Name(), "fd", fd.Name())); err != nil || target != resolved {
				continue
			}
			info, err := os.ReadFile(filepath.Join(proc, p.Name(), "fdinfo", fd.Name()))
			if err != nil {
				continue
			}
			if !strings.Contains(string(info), inoLine+"\n") {
				continue
			}
			for _, line := range strings.Split(string(info), "\n") {
				if strings.HasPrefix(line, "lock:") && strings.Contains(line, "FLOCK") && !strings.Contains(line, "->") {
					return true
				}
			}
		}
	}
	return false
}

// JustOf finds the `just` a flake ref's default devshell carries, and
// refuses when it is not already on this machine (plan 281, BOXONLY). It
// evaluates and never builds: under a reservation nothing may be realised
// here, since the laptop's daemon could hand that build to the reserved
// builder.
func (Live) JustOf(ref string) (string, string) {
	system := map[string]string{"amd64": "x86_64", "arm64": "aarch64"}[runtime.GOARCH] + "-" + runtime.GOOS
	attr := fmt.Sprintf("%s#devShells.%s.default.nativeBuildInputs", ref, system)
	out, err := run(JustEval(attr), 120, false)
	path := strings.TrimSpace(out)
	if err != nil || path == "" || strings.Contains(path, " ") {
		return "", fmt.Sprintf("under a reservation a check runs as the devshell's own just, and %s carries no single just (%v)", attr, err)
	}
	just := filepath.Join(path, "bin", "just")
	if _, err := os.Stat(just); err != nil {
		return "", fmt.Sprintf("under a reservation a check runs as the devshell's own just, and %s is not on this machine; nothing is built here while a builder is reserved. Realise it once the reservation ends (nix develop %s -c true)", path, ref)
	}
	return just, ""
}

// JustEval is JustOf's command. Import-from-derivation is off: an IFD
// would build here, on the daemon a reservation keeps every build away
// from (burl-support2, B3; no IFD in flake.nix today, by grep).
func JustEval(attr string) []string {
	return []string{"nix", "eval", "--option", "allow-import-from-derivation", "false", // rule:justnoifd
		"--raw", attr, "--apply",
		`xs: toString (map (p: p.outPath) (builtins.filter (p: (p.pname or "") == "just") xs))`}
}

// Stat reads the builder's stat_file, as burl-route run's budget does.
func (l Live) Stat(b config.Builder) telemetry.MachineStat {
	now := time.Now
	if l.Now != nil {
		now = l.Now
	}
	return telemetry.ReadStatFile(b.StatFile, now())
}
