package route

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"burl/builders/internal/reserve"
)

// Plan 281, BOXONLY: one test per arm of the reservation rules.

var now = time.Date(2026, 11, 19, 3, 0, 0, 0, time.UTC)

func deskReserved(age time.Duration) []reserve.Reservation {
	return []reserve.Reservation{{Builder: "desktop", Owner: "burl-mutation", Reason: "#532",
		Start: now.Add(-age), MaxAge: 8 * time.Hour}}
}

func decideUnder(t *testing.T, f *fake, rs []reserve.Reservation, kind string, argv ...string) *Plan {
	t.Helper()
	return Decide(cfg(t), Request{Kind: kind, Argv: argv, Reservations: rs, Now: now}, f)
}

func all(p *Plan) string { return strings.Join(p.Lines, "\n") }

func called(f *fake, what string) bool {
	for _, c := range f.calls {
		if c == what {
			return true
		}
	}
	return false
}

func TestReservedDesktopIsNotUsedAndTheRunPinsTheBoxStore(t *testing.T) {
	f := free()
	p := decideUnder(t, f, deskReserved(time.Hour), "boxbuild", "nix", "build", ".#burl-backend")
	if p.Exit != 0 {
		t.Fatalf("refused:\n%s", all(p))
	}
	if r := line(p, "route"); !strings.HasPrefix(r, "aws ") {
		t.Fatalf("route = %q, want aws\n%s", r, all(p))
	}
	if called(f, "ask") || called(f, "path") {
		t.Fatalf("the reserved desktop was asked: %v", f.calls)
	}
	if !strings.Contains(all(p), "desktop: reserved; not used") {
		t.Fatalf("no reason for skipping the desktop:\n%s", all(p))
	}
	if pin := line(p, "pin"); pin != "on aws: NIX_CONFIG+=store = ssh-ng://nixbuilder@buildbox?ssh-key=/home/paulscoder/.ssh/buildbox_ed25519" {
		t.Fatalf("pin = %q", pin)
	}
	if len(f.spilled) != 0 {
		t.Fatalf("a pinned run probed spill targets %v; it builds in one store", f.spilled)
	}
	if s := line(p, "spill"); !strings.HasPrefix(s, "none: pinned") {
		t.Fatalf("spill = %q", s)
	}
}

func TestNoReservationKeepsTheSpillOver(t *testing.T) {
	f := free()
	p := decideUnder(t, f, nil, "boxbuild", "nix", "build", ".#x")
	if line(p, "pin") != "" || len(f.spilled) == 0 {
		t.Fatalf("pinned or skipped spill with nothing reserved (ROUTEPIN keeps spill-over):\n%s", all(p))
	}
}

func TestADevelopCheckRunsAsTheShellsJustUnderAReservation(t *testing.T) {
	f := free()
	f.just = "/nix/store/abc-just-1.57.0/bin/just"
	p := decideUnder(t, f, deskReserved(time.Hour), "boxcheck", "nix", "develop", "-c", "just", "check", "backend")
	if c := line(p, "command"); c != "/nix/store/abc-just-1.57.0/bin/just check backend" {
		t.Fatalf("command = %q", c)
	}
}

func TestADevelopCheckRefusesWhenTheShellsJustIsNotHere(t *testing.T) {
	f := free()
	f.justWhy = "the devshell's just is not on this machine"
	p := decideUnder(t, f, deskReserved(time.Hour), "boxcheck", "nix", "develop", "-c", "just", "check")
	if p.Exit != 2 || !strings.Contains(all(p), "is not on this machine") {
		t.Fatalf("not refused:\n%s", all(p))
	}
	if called(f, "ask") {
		t.Fatal("asked a builder after the command was refused")
	}
}

func TestAPinnedDevelopRefusesExtraFlags(t *testing.T) {
	f := free()
	f.just = "/j"
	p := decideUnder(t, f, deskReserved(time.Hour), "boxcheck", "nix", "develop", "--impure", "-c", "just", "check")
	if p.Exit != 2 || !strings.Contains(all(p), "--impure") {
		t.Fatalf("not refused naming the flag:\n%s", all(p))
	}
}

func TestAPinnedBoxcheckRefusesACommandWithNoBoxShape(t *testing.T) {
	p := decideUnder(t, free(), deskReserved(time.Hour), "boxcheck", "nix", "develop", "-c", "just", "spec", "backend")
	if p.Exit != 2 {
		t.Fatalf("a pinned run accepted a command that would run here:\n%s", all(p))
	}
}

func TestALocalRunRefusesNamingTheReservation(t *testing.T) {
	for _, kind := range []string{"", "build", "check"} {
		p := decideUnder(t, free(), deskReserved(time.Hour), kind, "nix", "build", ".#x")
		if p.Exit != 2 {
			t.Fatalf("kind %q ran under a reservation:\n%s", kind, all(p))
		}
		for _, want := range []string{"the desktop", "burl-mutation", "#532", "BURL_BUILD_KIND=boxbuild"} {
			if !strings.Contains(all(p), want) {
				t.Errorf("kind %q: refusal lacks %q:\n%s", kind, want, all(p))
			}
		}
	}
}

func TestAnExpiredReservationRefusesEveryRun(t *testing.T) {
	for _, kind := range []string{"build", "boxbuild", "boxcheck"} {
		f := free()
		p := decideUnder(t, f, deskReserved(9*time.Hour), kind, "nix", "build", ".#x")
		if p.Exit != 2 || !strings.Contains(all(p), "past its max age") || !strings.Contains(all(p), "burl-route release 'desktop'") {
			t.Fatalf("kind %q under an expired reservation:\n%s", kind, all(p))
		}
		if len(f.calls) != 0 {
			t.Fatalf("kind %q asked builders before refusing: %v", kind, f.calls)
		}
	}
}

func TestAnUnreadableReservationRefusesEveryRun(t *testing.T) {
	rs := []reserve.Reservation{{Builder: "desktop", Problem: "no start time"}}
	p := decideUnder(t, free(), rs, "boxbuild", "nix", "build", ".#x")
	if p.Exit != 2 || !strings.Contains(all(p), "cannot be read (no start time;") {
		t.Fatalf("not refused:\n%s", all(p))
	}
}

func TestAReservedBoxLeavesTheDesktopAndPinsIt(t *testing.T) {
	rs := []reserve.Reservation{{Builder: "aws", Owner: "o", Reason: "r", Start: now, MaxAge: time.Hour}}
	p := decideUnder(t, free(), rs, "boxbuild", "nix", "build", ".#x")
	if !strings.HasPrefix(line(p, "route"), "desktop ") || line(p, "pin") != "on desktop: NIX_CONFIG+=store = ssh-ng://samuraipanzer@deskbox?ssh-key=/home/paulscoder/.ssh/deskbox_builder_ed25519" {
		t.Fatalf("with the box reserved:\n%s", all(p))
	}
}

// burl-support2's BOXONLY pass.

func TestAReservationStartingInTheFutureRefuses(t *testing.T) {
	rs := []reserve.Reservation{{Builder: "desktop", Owner: "o", Reason: "r", Start: now.Add(2 * time.Hour), MaxAge: time.Hour, Path: "/s/reserved-desktop"}}
	p := decideUnder(t, free(), rs, "boxbuild", "nix", "build", ".#x")
	if p.Exit != 2 || !strings.Contains(all(p), "starts in the future") {
		t.Fatalf("a future reservation did not refuse:\n%s", all(p))
	}
}

func TestEveryRefusalNamesTheFileAndQuotesTheName(t *testing.T) {
	for _, r := range []reserve.Reservation{
		{Builder: "desk top", Owner: "o", Reason: "r", Start: now.Add(-9 * time.Hour), MaxAge: time.Hour, Path: "/s/reserved-desk top"},
		{Builder: "desk top", Problem: "no max age", Path: "/s/reserved-desk top"},
	} {
		why := Refusal(cfg(t), []reserve.Reservation{r}, "build", now)
		for _, want := range []string{"/s/reserved-desk top", "burl-route release 'desk top'", "'desk top' (unknown builder)"} {
			if !strings.Contains(why, want) {
				t.Errorf("refusal %q lacks %q", why, want)
			}
		}
	}
}

func TestAnEmptyNameRefusesWithAnRmHint(t *testing.T) {
	r := reserve.Reservation{Builder: "", Problem: "it names no builder; remove it: rm '/s/reserved-'", Path: "/s/reserved-"}
	why := Refusal(cfg(t), []reserve.Reservation{r}, "boxbuild", now)
	if !strings.Contains(why, "rm '/s/reserved-'") || strings.Contains(why, "burl-route release") {
		t.Fatalf("refusal = %q", why)
	}
}

func TestTheJustEvalTurnsImportFromDerivationOff(t *testing.T) {
	got := strings.Join(JustEval(".#x"), " ")
	if !strings.Contains(got, "--option allow-import-from-derivation false") {
		t.Fatalf("JustEval = %q", got)
	}
}

func TestInFlightListsHeldLocksOnly(t *testing.T) {
	dir := t.TempDir()
	for name, body := range map[string]string{
		"boxcheck1":        "check 41 in /r at D: just check\n",
		"slot2":            "",
		"deskcheck1":       "check 42 in /q at D: nix build\n",
		"reserved-desktop": "owner: x\n",
	} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	held := func(p string) bool {
		b := filepath.Base(p)
		return b == "boxcheck1" || b == "slot2" || b == "reserved-desktop"
	}
	got := InFlight(dir, held)
	want := []string{"boxcheck1: check 41 in /r at D: just check", "slot2: (no holder line)"}
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Fatalf("InFlight = %q, want %q", got, want)
	}
}
