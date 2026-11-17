// Package wake wakes one builder on request: `burl-route wake <builder>`
// (plan 1352, slice S3, AC 6). It is the wrapper's wake, rule for rule,
// ~/.claude/burl-buildslot.sh's desktop arm and its wake_box, driven by
// builders.toml. Nothing calls it yet: the wrapper keeps its own wake
// until the cutover (S4), so in S3 it runs by hand and under
// wake-parity.sh only.
//
// Every wait is bounded (AC 7b, ROUTEPIN): an ask and an answers check at
// the builder's ask_timeout, the wait for a woken builder and an aws
// wake_command at its wake_timeout, and the boxup lock at the same. The
// wrapper's own box_answers has no bound, and a box that holds ssh open
// without answering hangs it.
package wake

import (
	"bytes"
	"context"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"burl/builders/internal/config"
)

// Waker holds one wake's inputs, each replaceable for a test.
type Waker struct {
	Cfg *config.Config
	B   config.Builder
	// Ask is a gated builder's ask, its first line or "".
	Ask func(config.Builder) string
	// Answers reports whether a gateless builder is up.
	Answers func(config.Builder) bool
	// Send sends the Wake-on-LAN packet.
	Send   func(mac, addr string) error
	Run    func(argv []string, timeout int) error
	Now    func() time.Time
	Sleep  func(time.Duration)
	Stdout io.Writer
	Stderr io.Writer
}

// Wake is one wake. It exits 0 when the builder answered (for a gated
// builder, any answer, free or busy, which it prints) and 2 when it did
// not, or could not be woken.
func (w *Waker) Wake() int {
	switch w.B.Wake {
	case "wol":
		return w.wol()
	case "aws":
		return w.aws()
	}
	fmt.Fprintf(w.Stderr, "burl-route: %s has no wake method\n", w.B.Name)
	return 2
}

// answer is a gated builder's ask, or "up" for a gateless one that answers.
func (w *Waker) answer() string {
	if w.B.Gate == "login" {
		return w.Ask(w.B)
	}
	if w.Answers(w.B) {
		return "up"
	}
	return ""
}

// wol is the wrapper's desktop arm: ask; on no answer, a remembered miss
// younger than noanswer_ttl stops it; else one packet, then an ask every
// 2 s for up to wake_timeout; no answer touches the no-answer file, and
// only a real answer clears it.
func (w *Waker) wol() int {
	b := w.B
	noanswer := filepath.Join(w.Cfg.SlotDir, b.NoAnswerFile)
	answer := w.answer()
	// The file's age, read once: another run may remove it between reads.
	var age int64
	st, err := os.Stat(noanswer)
	missed := err == nil
	if missed {
		age = w.Now().Unix() - st.ModTime().Unix()
	}
	switch {
	case answer == "" && missed && age < int64(b.NoAnswerTTL): // rule:wakecached
		fmt.Fprintf(w.Stderr, "burl-route: %s did not answer a wake %d min ago; not woken again for %d s\n", b.Name, age/60, b.NoAnswerTTL)
		return 2
	case answer == "":
		fmt.Fprintf(w.Stderr, "burl-route: %s does not answer; sending it a Wake-on-LAN packet\n", b.Name)
		if err := w.Send(b.WOLMAC, b.WOLAddress); err != nil {
			fmt.Fprintf(w.Stderr, "burl-route: the Wake-on-LAN packet: %v\n", err)
		}
		deadline := w.Now().Add(time.Duration(b.WakeTimeout) * time.Second) // rule:wakebound
		for answer == "" && w.Now().Before(deadline) {                      // rule:wakepoll
			w.Sleep(2 * time.Second)
			answer = w.answer()
		}
		if answer == "" {
			now := w.Now()
			if f, err := os.OpenFile(noanswer, os.O_WRONLY|os.O_CREATE, 0o644); err == nil {
				f.Close()
			}
			_ = os.Chtimes(noanswer, now, now) // rule:wakemiss
			fmt.Fprintf(w.Stderr, "burl-route: %s did not answer within %d s of a Wake-on-LAN packet\n", b.Name, b.WakeTimeout)
			return 2
		}
	}
	// Only a real answer clears a miss; a cached one must not (G1).
	if answer == "free" || answer == "up" || strings.HasPrefix(answer, "busy") { // rule:wakeclear
		_ = os.Remove(noanswer)
	}
	fmt.Fprintf(w.Stdout, "answer: %s\n", answer)
	return 0
}

// aws is the wrapper's wake_box: take the boxup lock, the one every
// wrapper shares; inside it, ask again, and run wake_command only if the
// box still does not answer, so runs that find it down together share one
// wake; then ask once more.
func (w *Waker) aws() int {
	b := w.B
	f, err := os.OpenFile(filepath.Join(w.Cfg.SlotDir, "boxup"), os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
	if err != nil {
		fmt.Fprintf(w.Stderr, "burl-route: %v\n", err)
		return 2
	}
	defer f.Close()
	// Another wake holds it at most its own wake_timeout and two asks.
	bound := time.Duration(b.WakeTimeout+2*b.AskTimeout+5) * time.Second
	deadline := w.Now().Add(bound)
	for {
		if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err == nil { // rule:boxuplock
			break
		}
		if !w.Now().Before(deadline) {
			fmt.Fprintf(w.Stderr, "burl-route: the boxup lock was held for %v; not woken\n", bound)
			return 2
		}
		w.Sleep(200 * time.Millisecond)
	}
	if !w.Answers(b) { // rule:boxupask
		fmt.Fprintf(w.Stderr, "burl-route: %s does not answer; waking it (%s)\n", b.Name, strings.Join(b.WakeCommand, " "))
		if err := w.Run(b.WakeCommand, b.WakeTimeout); err != nil {
			fmt.Fprintf(w.Stderr, "burl-route: the wake: %v\n", err)
		}
	}
	_ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
	if !w.Answers(b) {
		fmt.Fprintf(w.Stderr, "burl-route: %s does not answer after the wake\n", b.Name)
		return 2
	}
	fmt.Fprintln(w.Stdout, "answer: up")
	return 0
}

// Packet is the magic packet: six 0xff bytes, then the MAC sixteen times.
func Packet(mac string) ([]byte, error) {
	hw, err := hex.DecodeString(mac)
	if err != nil || len(hw) != 6 {
		return nil, fmt.Errorf("wol_mac %q is not 12 hex digits", mac)
	}
	pkt := bytes.Repeat([]byte{0xff}, 6)
	for range 16 { // rule:packet
		pkt = append(pkt, hw...)
	}
	return pkt, nil
}

// SendWOL sends the packet as one UDP datagram to addr (host:port), as
// socat's `UDP-DATAGRAM:<addr>,broadcast` does. Go sets SO_BROADCAST on
// every datagram socket it opens, so a broadcast address is allowed with
// no setsockopt here; TestSendWOLBroadcasts holds that.
func SendWOL(mac, addr string) error {
	pkt, err := Packet(mac)
	if err != nil {
		return err
	}
	conn, err := net.DialTimeout("udp4", addr, 5*time.Second)
	if err != nil {
		return err
	}
	defer conn.Close()
	_, err = conn.Write(pkt)
	return err
}

// RunBounded runs a command with its output on stderr, killed at timeout
// seconds (0 is no bound). The command runs in a process group of its own,
// and the timeout kills the whole group: a wake_command is `nix develop
// ... -c bash box.sh up`, and killing only nix would leave box.sh running
// after the boxup lock is released, so the next waker would start a second
// one beside it.
func RunBounded(argv []string, timeout int) error { return runBounded(argv, timeout, os.Stderr) }

// RunBoundedKeep is RunBounded with files left open in the command, as a
// shell's open fds are: burl-route run hands a wake_command the boxup
// lock, so a wake that outlives the run still holds it until it ends.
func RunBoundedKeep(argv []string, timeout int, keep []*os.File) error {
	return runBoundedKeep(argv, timeout, os.Stderr, keep)
}

// RunQuiet is RunBounded with the output thrown away: an answers check.
func RunQuiet(argv []string, timeout int) error { return runBounded(argv, timeout, nil) }

func runBounded(argv []string, timeout int, out io.Writer) error {
	return runBoundedKeep(argv, timeout, out, nil)
}

func runBoundedKeep(argv []string, timeout int, out io.Writer, keep []*os.File) error {
	if len(argv) == 0 {
		return fmt.Errorf("no command")
	}
	ctx, cancel := context.Background(), context.CancelFunc(func() {})
	if timeout > 0 {
		ctx, cancel = context.WithTimeout(ctx, time.Duration(timeout)*time.Second)
	}
	defer cancel()
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	cmd.ExtraFiles = keep
	cmd.Stdout, cmd.Stderr = out, out
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) // rule:wakepgid
	}
	cmd.WaitDelay = time.Second
	return cmd.Run()
}
