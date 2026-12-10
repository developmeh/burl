package wake

import (
	"bytes"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"burl/builders/internal/config"
)

func cfg(t *testing.T) *config.Config {
	t.Helper()
	c, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	c.SlotDir = t.TempDir()
	return c
}

func builder(c *config.Config, name string) config.Builder {
	for _, b := range c.Remotes() {
		if b.Name == name {
			return b
		}
	}
	panic(name)
}

// world is a fake clock and fake builders. answers lists the asks'
// answers in order; once it runs out, the last one repeats.
type world struct {
	now     time.Time
	answers []string
	asks    int
	sent    int
	runs    int
	up      bool
	upAfter bool // the wake command brings it up
}

func (w *world) waker(c *config.Config, name string) (*Waker, *bytes.Buffer) {
	var out bytes.Buffer
	ask := func(config.Builder) string {
		w.asks++
		if len(w.answers) == 0 {
			return ""
		}
		a := w.answers[0]
		if len(w.answers) > 1 {
			w.answers = w.answers[1:]
		}
		return a
	}
	return &Waker{
		Cfg: c, B: builder(c, name), Ask: ask,
		Answers: func(config.Builder) bool { return w.up },
		Send:    func(string, string) error { w.sent++; return nil },
		Run: func([]string, int) error {
			w.runs++
			w.up = w.upAfter
			return nil
		},
		Now:    func() time.Time { return w.now },
		Sleep:  func(d time.Duration) { w.now = w.now.Add(d) },
		Stdout: &out, Stderr: io.Discard,
	}, &out
}

func TestPacket(t *testing.T) {
	p, err := Packet("6c02e041fb95")
	if err != nil {
		t.Fatal(err)
	}
	want := "ffffffffffff" + strings.Repeat("6c02e041fb95", 16)
	if hex.EncodeToString(p) != want || len(p) != 102 {
		t.Fatalf("%x", p)
	}
	if _, err := Packet("6c02e041fb9"); err == nil {
		t.Fatal("a short MAC was accepted")
	}
}

// The packet is a broadcast: Linux refuses a send to a broadcast address
// from a socket without SO_BROADCAST (EACCES). Loopback's 127.255.255.255
// is one wherever the kernel lists it; a raw socket, which Go has not
// set the flag on, shows whether this host refuses it, and then SendWOL
// must not be refused.
func TestSendWOLBroadcasts(t *testing.T) {
	fd, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	perr := syscall.Sendto(fd, []byte("x"), 0, &syscall.SockaddrInet4{Port: 9, Addr: [4]byte{127, 255, 255, 255}})
	syscall.Close(fd)
	if !errors.Is(perr, syscall.EACCES) {
		t.Skipf("a plain send to 127.255.255.255 is not refused here (%v), so this host cannot tell", perr)
	}
	if err := SendWOL("6c02e041fb95", "127.255.255.255:9"); err != nil {
		t.Fatalf("a plain send was refused (%v), and so was SendWOL's: %v", perr, err)
	}
}

// The packet goes out as one datagram: received here on loopback.
func TestSendWOL(t *testing.T) {
	l, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	if err := SendWOL("6c02e041fb95", l.LocalAddr().String()); err != nil {
		t.Fatal(err)
	}
	_ = l.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 1024)
	n, _, err := l.ReadFrom(buf)
	want, _ := Packet("6c02e041fb95")
	if err != nil || !bytes.Equal(buf[:n], want) {
		t.Fatalf("got %x (%v)", buf[:n], err)
	}
}

func TestWOLThenFree(t *testing.T) {
	c := cfg(t)
	w := &world{now: time.Unix(1e9, 0), answers: []string{"", "", "free"}}
	wk, out := w.waker(c, "desktop")
	if rc := wk.Wake(); rc != 0 || w.sent != 1 || out.String() != "answer: free\n" {
		t.Fatalf("rc %d sent %d out %q", rc, w.sent, out)
	}
}

func TestWOLNoAnswerIsRememberedThenCached(t *testing.T) {
	c := cfg(t)
	w := &world{now: time.Unix(1e9, 0)}
	wk, _ := w.waker(c, "desktop")
	start := w.now
	if rc := wk.Wake(); rc != 2 || w.sent != 1 {
		t.Fatalf("rc %d sent %d", rc, w.sent)
	}
	if waited := w.now.Sub(start); waited < 120*time.Second || waited > 122*time.Second {
		t.Fatalf("waited %v, want wake_timeout (120 s)", waited)
	}
	miss := filepath.Join(c.SlotDir, "desk-noanswer")
	st, err := os.Stat(miss)
	if err != nil || !st.ModTime().Equal(w.now) {
		t.Fatalf("no miss remembered at the end of the wait: %v", err)
	}
	// A second wake inside the TTL sends nothing and keeps the file.
	w.now = w.now.Add(100 * time.Second)
	if rc := wk.Wake(); rc != 2 || w.sent != 1 {
		t.Fatalf("cached: rc %d sent %d", rc, w.sent)
	}
	if _, err := os.Stat(miss); err != nil {
		t.Fatal("a cached miss removed the file")
	}
	// Past the TTL it is woken again.
	w.now = w.now.Add(600 * time.Second)
	if wk.Wake(); w.sent != 2 {
		t.Fatalf("expired: sent %d", w.sent)
	}
}

func TestOnlyARealAnswerClearsAMiss(t *testing.T) {
	c := cfg(t)
	miss := filepath.Join(c.SlotDir, "desk-noanswer")
	for _, a := range []string{"free", "busy session 3", "maybe"} {
		os.WriteFile(miss, nil, 0o644)
		w := &world{now: time.Now(), answers: []string{a}}
		wk, _ := w.waker(c, "desktop")
		if rc := wk.Wake(); rc != 0 || w.sent != 0 {
			t.Fatalf("%q: rc %d sent %d", a, rc, w.sent)
		}
		_, err := os.Stat(miss)
		if cleared := err != nil; cleared != (a != "maybe") {
			t.Fatalf("%q: cleared=%v", a, cleared)
		}
	}
}

func TestAWSWakesOnlyWhenDown(t *testing.T) {
	c := cfg(t)
	w := &world{now: time.Now(), up: true}
	wk, _ := w.waker(c, "aws")
	if rc := wk.Wake(); rc != 0 || w.runs != 0 {
		t.Fatalf("up: rc %d runs %d", rc, w.runs)
	}
	w = &world{now: time.Now(), upAfter: true}
	wk, _ = w.waker(c, "aws")
	if rc := wk.Wake(); rc != 0 || w.runs != 1 {
		t.Fatalf("down: rc %d runs %d", rc, w.runs)
	}
	w = &world{now: time.Now()}
	wk, _ = w.waker(c, "aws")
	if rc := wk.Wake(); rc != 2 || w.runs != 1 {
		t.Fatalf("a failed box up: rc %d runs %d", rc, w.runs)
	}
}

// Two wakes at once share one wake_command: the second takes the boxup
// lock after the first and finds the box up.
func TestAWSConcurrentWakesShareOne(t *testing.T) {
	c := cfg(t)
	var mu sync.Mutex
	up, runs := false, 0
	mk := func() *Waker {
		return &Waker{
			Cfg: c, B: builder(c, "aws"),
			Answers: func(config.Builder) bool { mu.Lock(); defer mu.Unlock(); return up },
			Run: func([]string, int) error {
				time.Sleep(300 * time.Millisecond)
				mu.Lock()
				runs++
				up = true
				mu.Unlock()
				return nil
			},
			Now: time.Now, Sleep: time.Sleep, Stdout: io.Discard, Stderr: io.Discard,
		}
	}
	var wg sync.WaitGroup
	rcs := make([]int, 2)
	for i := range rcs {
		wg.Add(1)
		go func() { defer wg.Done(); rcs[i] = mk().Wake() }()
	}
	wg.Wait()
	if runs != 1 || rcs[0] != 0 || rcs[1] != 0 {
		t.Fatalf("runs %d rcs %v", runs, rcs)
	}
}

// A builder with no wake method is never woken.
func TestNoWakeMethod(t *testing.T) {
	c := cfg(t)
	w := &world{now: time.Now()}
	wk, _ := w.waker(c, "desktop")
	wk.B.Wake = "none"
	if rc := wk.Wake(); rc != 2 || w.sent != 0 || w.asks != 0 {
		t.Fatalf("rc %d", rc)
	}
}

// RunBounded's bound holds against a child that keeps the pipe open.
func TestRunBoundedIsBounded(t *testing.T) {
	start := time.Now()
	if err := RunQuiet([]string{"sh", "-c", "sleep 30 & wait"}, 1); err == nil {
		t.Fatal("a hung command succeeded")
	}
	if el := time.Since(start); el > 4*time.Second {
		t.Fatalf("took %v", el)
	}
}

// The timeout kills the command's whole process group, not only its first
// process: a grandchild (box.sh under nix develop) must not outlive it.
func TestRunBoundedKillsTheGroup(t *testing.T) {
	pidfile := filepath.Join(t.TempDir(), "pid")
	if err := RunQuiet([]string{"sh", "-c", "sleep 30 & echo $! >" + pidfile + "; wait"}, 1); err == nil {
		t.Fatal("a hung command succeeded")
	}
	raw, err := os.ReadFile(pidfile)
	if err != nil {
		t.Fatal(err)
	}
	pid, err := strconv.Atoi(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	for end := time.Now().Add(3 * time.Second); time.Now().Before(end); time.Sleep(50 * time.Millisecond) {
		if syscall.Kill(pid, 0) != nil {
			return
		}
	}
	_ = syscall.Kill(pid, syscall.SIGKILL)
	t.Fatalf("the grandchild %d outlived the timeout", pid)
}
