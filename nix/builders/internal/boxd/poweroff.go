package boxd

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// BoxIdle is the AWS build box's idle auto-down, nix/buildbox/idle.sh
// (plan 281, BUILDBOX), ported in plan 1352's slice S3. A systemd timer on
// the box runs it every minute. Once the box has had no build and no ssh
// session for Limit minutes, it powers itself off. The launch template
// (main.tf, since 2026-11-21) makes that power-off terminate the instance,
// its disk, store and host key with it, and a wake makes a new box, in
// about 80-100 s.
//
// Busy is a directory in the builds dir or an established ssh connection.
// A busy box records the time. One idle for the whole window stops sshd, so
// nothing new can connect, and checks both once more: busy, it starts sshd
// again and keeps the box; idle, it posts buildbox.stopping to kwike and
// powers off. Stopping sshd leaves open sessions, and builds riding on
// them, alive.
//
// The clock is the box's uptime, not the wall clock, so a clock step cannot
// cut the window short; the last-busy time lives in /run, which every boot
// clears, so a box just started counts as busy and gets the whole window.
//
// Every input is idle.sh's, under its name. What idle.sh reads with `ss`,
// `find` and `curl` is read natively here: a box unit gets a minimal PATH.
// Undecided is idle-poweroff's exit status when it reached no decision:
// not 0 (checked) and not 1 (acted, and the power-off failed).
const Undecided = 3

type BoxIdle struct {
	Limit  int    // BUILDBOX_IDLE_MINUTES
	State  string // IDLE_STATE
	Builds string // BUILDS_DIR
	Uptime string // UPTIME
	// Now is BOX_NOW; "" reads Uptime.
	Now string
	// BusyDirs, BusySSH and the Final pair replace the readings when set.
	BusyDirs, BusySSH, BusyDirsFinal, BusySSHFinal string
	SSHPort                                        int // SSH_PORT, 22
	Proc                                           string
	Poweroff, SSHDStop, SSHDStart                  string
	KwikeSocket                                    string
	// KwikePost, when set, is run with the event on stdin in place of the
	// HTTP post (idle.sh's KWIKE_POST).
	KwikePost string
	Stdout    io.Writer
}

// Run is one tick. Its messages and exit codes are idle.sh's, and they
// say what the tick did, which the box's idle unit reads (plan 1352,
// S4c): 0, the box was checked (kept, or powered off); 1, it was idle and
// the power-off (or the sshd stop before it) failed, which must not be
// tried twice in one tick; Undecided, no decision was reached, and the
// unit runs the embedded idle.sh instead. A crash (Go exits 2) reads as
// undecided too.
func (b *BoxIdle) Run() int {
	now, err := b.now()
	if err != nil {
		fmt.Fprintf(os.Stderr, "buildbox-idle: cannot read the uptime file %s, so no decision\n", b.Uptime)
		return Undecided // rule:boxundecided
	}
	dirs := b.reading(b.BusyDirs, b.buildDirs)
	sessions := b.reading(b.BusySSH, b.sshSessions)
	_ = os.MkdirAll(filepath.Dir(b.State), 0o755)
	st, serr := os.Stat(b.State)
	if dirs > 0 || sessions > 0 || serr != nil || st.Size() == 0 { // rule:boxbusy
		b.write(now)
		return 0
	}
	raw, _ := os.ReadFile(b.State)
	last, _ := strconv.ParseInt(strings.TrimSpace(string(raw)), 10, 64)
	idle := now - last
	if idle < int64(b.Limit)*60 { // rule:boxwindow
		return 0
	}
	// The final check, with sshd stopped so that nothing new arrives
	// between it and the power-off. Anything that ends this early starts
	// sshd again.
	if !run(b.SSHDStop) {
		return 1
	}
	dirs = b.reading(b.BusyDirsFinal, b.buildDirs)
	sessions = b.reading(b.BusySSHFinal, b.sshSessions)
	if dirs > 0 || sessions > 0 { // rule:boxfinal
		b.write(now)
		fmt.Fprintf(b.Stdout, "buildbox-idle: idle %d s, but busy at the final check (%d build dirs, %d ssh sessions); kept\n", idle, dirs, sessions)
		run(b.SSHDStart)
		return 0
	}
	fmt.Fprintf(b.Stdout, "buildbox-idle: no build and no ssh session for %d s (limit %d min); powering off\n", idle, b.Limit)
	// Say so over kwike first: the laptop's stream gets buildbox.stopping
	// before the power-off ends it, so a reader knows the box went down on
	// purpose. Bounded at 5 s, and a failed post never stops the power-off.
	event := fmt.Sprintf(`{"type":"buildbox.stopping","payload":{"idle_s":%d,"limit_minutes":%d,"uptime_s":%d}}`, idle, b.Limit, now)
	if !b.post(event) { // rule:boxpost
		fmt.Fprintln(b.Stdout, "buildbox-idle: could not post buildbox.stopping to kwike; powering off anyway")
	}
	// A power-off that fails leaves the box up, and it must not be left up
	// with sshd stopped, where nothing could reach it.
	if !run(b.Poweroff) {
		run(b.SSHDStart) // rule:boxrestart
		fmt.Fprintln(b.Stdout, "buildbox-idle: the power-off failed; sshd started again")
		return 1
	}
	return 0
}

func (b *BoxIdle) write(now int64) {
	_ = os.WriteFile(b.State, []byte(fmt.Sprintf("%d\n", now)), 0o644)
}

// now is BOX_NOW, or the uptime file's first field, whole seconds.
func (b *BoxIdle) now() (int64, error) {
	s := b.Now
	if s == "" {
		raw, err := os.ReadFile(b.Uptime)
		if err != nil {
			return 0, err
		}
		f := strings.Fields(string(raw))
		if len(f) == 0 {
			return 0, fmt.Errorf("buildbox-idle: an empty uptime file")
		}
		s, _, _ = strings.Cut(f[0], ".") // rule:uptime
	}
	return strconv.ParseInt(s, 10, 64)
}

// reading is a count from its replacement when set, or else from probe.
func (b *BoxIdle) reading(override string, probe func() int) int {
	if override != "" {
		n, _ := strconv.Atoi(override)
		return n
	}
	return probe()
}

// buildDirs counts entries in the builds dir; a missing dir is 0 builds.
func (b *BoxIdle) buildDirs() int {
	ents, err := os.ReadDir(b.Builds)
	if err != nil {
		return 0
	}
	return len(ents)
}

func (b *BoxIdle) sshSessions() int {
	return EstablishedOnPort(b.Proc, b.SSHPort)
}

// EstablishedOnPort counts established TCP sockets whose local port is
// port, over IPv4 and IPv6, as `ss -Htn state established '( sport =
// :22 )'` does: /proc/net/tcp and tcp6, state 01, the local address's port
// in hex. A table that cannot be read counts none.
func EstablishedOnPort(proc string, port int) int {
	if proc == "" {
		proc = "/proc"
	}
	want := fmt.Sprintf(":%04X", port)
	n := 0
	for _, table := range []string{"net/tcp", "net/tcp6"} {
		f, err := os.Open(filepath.Join(proc, table))
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		sc.Scan() // the header
		for sc.Scan() {
			fields := strings.Fields(sc.Text())
			if len(fields) > 3 && fields[3] == "01" && strings.HasSuffix(fields[1], want) { // rule:established
				n++
			}
		}
		f.Close()
	}
	return n
}

// post sends the event to kwike's POST /events over its unix socket, or,
// when KwikePost is set, runs that command with the event on stdin.
func (b *BoxIdle) post(event string) bool {
	if b.KwikePost != "" {
		argv := strings.Fields(b.KwikePost)
		cmd := exec.Command(argv[0], argv[1:]...)
		cmd.Stdin = strings.NewReader(event)
		cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
		return cmd.Run() == nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	client := &http.Client{Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, "unix", b.KwikeSocket)
		},
	}}
	req, err := http.NewRequestWithContext(ctx, "POST", "http://localhost/events", bytes.NewReader([]byte(event)))
	if err != nil {
		return false
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return false
	}
	resp.Body.Close()
	return resp.StatusCode < 400 // curl -f: an HTTP error is a failure
}
