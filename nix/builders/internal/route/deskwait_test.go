package route

import (
	"strings"
	"testing"
	"time"

	"burl/builders/internal/reserve"
)

// Plan 281, DESK-WAIT: with the AWS box reserved, the desktop is the last
// builder left, and a run waits for one of its locks instead of being
// refused. A login at the desktop still refuses: it is never waited on
// (Paul: "when I am logged in don't use it").

func boxReserved() []reserve.Reservation {
	return []reserve.Reservation{{Builder: "aws", Owner: "paul-box-off", Reason: "off by default",
		Start: now.Add(-time.Hour), MaxAge: 8760 * time.Hour}}
}

func deskBusy() *fake {
	f := free()
	f.held = map[string]bool{"deskcheck1": true}
	return f
}

func TestAReservedBoxLeavesABusyDesktopToWaitFor(t *testing.T) {
	p := decideUnder(t, deskBusy(), boxReserved(), "boxbuild", "nix", "build", ".#x")
	if p.Exit != 0 {
		t.Fatalf("refused:\n%s", all(p))
	}
	if r := line(p, "route"); r != "desktop pool=deskcheck lock=wait" {
		t.Fatalf("route = %q\n%s", r, all(p))
	}
	if !strings.Contains(all(p), "desktop: all 1 lock(s) busy; the wrapper would wait for one, up to 7200 s (wait_timeout)") {
		t.Fatalf("the wait and its bound are not said:\n%s", all(p))
	}
	if !strings.HasPrefix(line(p, "pin"), "on desktop: ") {
		t.Fatalf("not pinned to the desktop:\n%s", all(p))
	}
	if !strings.HasPrefix(line(p, "watch"), "desktop, at once") {
		t.Fatalf("a run on the desktop is not watched:\n%s", all(p))
	}
}

func TestALoggedInDesktopIsNeverWaitedFor(t *testing.T) {
	f := deskBusy()
	f.ask = "busy session 3"
	p := decideUnder(t, f, boxReserved(), "boxbuild", "nix", "build", ".#x")
	if p.Exit != 2 || strings.Contains(all(p), "lock=wait") {
		t.Fatalf("a logged-in desktop was waited on:\n%s", all(p))
	}
	if !strings.Contains(all(p), "desktop: someone is logged in there (session 3)") {
		t.Fatalf("no reason:\n%s", all(p))
	}
}

func TestAFreeDesktopWithAFreeLockIsTakenAtOnce(t *testing.T) {
	p := decideUnder(t, free(), boxReserved(), "boxbuild", "nix", "build", ".#x")
	if p.Exit != 0 || line(p, "route") != "desktop pool=deskcheck lock=deskcheck1" {
		t.Fatalf("route = %q\n%s", line(p, "route"), all(p))
	}
}

func TestAnAsleepDesktopIsWokenAndThenWaitedFor(t *testing.T) {
	f := deskBusy()
	f.ask = ""
	p := decideUnder(t, f, boxReserved(), "boxbuild", "nix", "build", ".#x")
	if p.Exit != 0 || line(p, "route") != "wake desktop" {
		t.Fatalf("route = %q\n%s", line(p, "route"), all(p))
	}
	if w := line(p, "if-woken-free"); !strings.Contains(w, "desktop pool=deskcheck, waiting up to 7200 s for one of its 1 lock(s)") {
		t.Fatalf("if-woken-free = %q\n%s", w, all(p))
	}
	if n := line(p, "if-no-answer"); !strings.HasPrefix(n, "refused") {
		t.Fatalf("if-no-answer = %q\n%s", n, all(p))
	}
}

// With the box up, a desktop marked "wait" is tried as before: a free
// lock or move on, never waited for.
func TestWithTheBoxUpABusyDesktopIsStillPassedOver(t *testing.T) {
	p := decideUnder(t, deskBusy(), nil, "boxbuild", "nix", "build", ".#x")
	if p.Exit != 0 || !strings.HasPrefix(line(p, "route"), "aws ") {
		t.Fatalf("route = %q\n%s", line(p, "route"), all(p))
	}
	if !strings.Contains(all(p), "desktop: its 1 lock(s) are busy; never waited for") {
		t.Fatalf("the desktop was not passed over as a try builder:\n%s", all(p))
	}
}

func TestAGpuNeedWaitsForABusyDesktop(t *testing.T) {
	p := Decide(cfg(t), Request{Kind: "boxbuild", Argv: []string{"nix", "build", ".#x"}, Needs: []string{"gpu"}}, deskBusy())
	if p.Exit != 0 || line(p, "route") != "desktop pool=deskcheck lock=wait" {
		t.Fatalf("route = %q\n%s", line(p, "route"), all(p))
	}
}

// The example config waits on both: the desktop, tried first, and the box.
func TestTheExampleWaitsOnTheDesktopThenTheBox(t *testing.T) {
	c := cfg(t)
	var names []string
	for _, b := range c.Remotes() {
		names = append(names, b.Name+"="+b.Lock)
	}
	if strings.Join(names, " ") != "desktop=wait aws=wait" {
		t.Fatalf("the example's remotes are %v; this file assumes the desktop, then the box, both waiting", names)
	}
}
