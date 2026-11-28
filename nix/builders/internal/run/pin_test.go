package run

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
	"burl/builders/internal/route"
)

// Plan 281, BOXONLY: the run does what the plan says under a reservation.

// askCounting is fakeProbes that counts the gate's asks.
type askCounting struct {
	fakeProbes
	asks *int
}

func (a askCounting) Ask(b config.Builder) string { *a.asks++; return "free" }

type ran struct {
	argv, env []string
	called    bool
}

func pinWorld(t *testing.T, kind string, argv ...string) (*World, *ran, *int, *bytes.Buffer) {
	t.Helper()
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	cfg.SlotDir = t.TempDir()
	r, asks, stderr := &ran{}, new(int), &bytes.Buffer{}
	w := &World{
		Cfg: cfg, Kind: kind, Argv: argv,
		Probes:  askCounting{asks: asks},
		Answers: func(config.Builder) bool { return true },
		Hold:    func(config.Builder) string { return "free" },
		Exec: func(a, e []string, _ []*os.File) int {
			r.argv, r.env, r.called = a, e, true
			return 0
		},
		Environ: []string{"PATH=/bin", "NIX_CONFIG=extra-experimental-features = flakes"},
		Stderr:  stderr, Now: time.Now, Sleep: func(time.Duration) {},
		Pid: os.Getpid(), Start: "1", Pwd: "/r", Proc: "/proc", BoxRepo: "/r",
	}
	return w, r, asks, stderr
}

func reserveDesk(t *testing.T, w *World, age time.Duration) {
	t.Helper()
	if err := reserve.Take(w.Cfg.SlotDir, reserve.Reservation{Builder: "desktop", Owner: "burl-mutation",
		Reason: "#532", Start: time.Now().Add(-age), MaxAge: 8 * time.Hour}); err != nil {
		t.Fatal(err)
	}
}

func envOf(env []string, k string) string {
	for _, kv := range env {
		if v, ok := strings.CutPrefix(kv, k+"="); ok {
			return v
		}
	}
	return ""
}

func TestARunUnderAReservationBuildsInTheBoxsOwnStore(t *testing.T) {
	w, r, asks, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveDesk(t, w, time.Hour)
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if *asks != 0 {
		t.Fatalf("the reserved desktop's gate was asked %d time(s)", *asks)
	}
	nc := envOf(r.env, "NIX_CONFIG")
	want := "extra-experimental-features = flakes\nmax-jobs = 0\nstore = ssh-ng://nixbuilder@buildbox?ssh-key=/home/paulscoder/.ssh/buildbox_ed25519"
	if nc != want {
		t.Fatalf("NIX_CONFIG =\n%s\nwant\n%s", nc, want)
	}
	if !strings.Contains(stderr.String(), "building in the AWS box's own store while the desktop is reserved by burl-mutation (#532)") {
		t.Fatalf("no line saying why:\n%s", stderr)
	}
}

func TestADevelopCheckRunsTheShellsJust(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxcheck", "nix", "develop", "-c", "just", "check", "backend")
	reserveDesk(t, w, time.Hour)
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d:\n%s", rc, stderr)
	}
	if got := strings.Join(r.argv, " "); got != "/nix/store/x-just/bin/just check backend" {
		t.Fatalf("argv = %q", got)
	}
}

func TestNothingReservedLeavesTheRunAsItWas(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d:\n%s", rc, stderr)
	}
	if strings.Contains(envOf(r.env, "NIX_CONFIG"), "store =") {
		t.Fatalf("pinned with nothing reserved: %q", envOf(r.env, "NIX_CONFIG"))
	}
}

func TestALocalRunRefusesUnderAReservation(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "build", "nix", "build", ".#x")
	reserveDesk(t, w, time.Hour)
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v", rc, r.called)
	}
	if !strings.Contains(stderr.String(), "burl-mutation") {
		t.Fatalf("refusal does not name the reservation:\n%s", stderr)
	}
}

func TestAnExpiredReservationRefusesABoxRunToo(t *testing.T) {
	w, r, asks, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveDesk(t, w, 9*time.Hour)
	if rc := w.Run(); rc != 2 || r.called || *asks != 0 {
		t.Fatalf("rc %d, ran %v, asks %d", rc, r.called, *asks)
	}
	if !strings.Contains(stderr.String(), "past its max age") {
		t.Fatalf("refusal lacks the reason:\n%s", stderr)
	}
}

// burl-support2's B1: a reservation taken while the run waits is read
// again just before the command runs. Taken here at the desktop's ask,
// after the run's first read.
type reservingOnAsk struct {
	fakeProbes
	dir, builder string
}

func (r reservingOnAsk) Ask(config.Builder) string {
	_ = reserve.Take(r.dir, reserve.Reservation{Builder: r.builder, Owner: "late", Reason: "taken mid-run", Start: time.Now(), MaxAge: time.Hour})
	return "free"
}

func TestABuilderReservedWhileTheRunWaitedIsNotBuiltOn(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	w.Probes = reservingOnAsk{dir: w.Cfg.SlotDir, builder: "desktop"}
	if rc := w.Run(); rc != 2 || r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if !strings.Contains(stderr.String(), "was reserved while this run waited") {
		t.Fatalf("no reason:\n%s", stderr)
	}
}

func TestAReservationTakenWhileTheRunWaitedPinsIt(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	w.Probes = reservingOnAsk{dir: w.Cfg.SlotDir, builder: "aws"}
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if nc := envOf(r.env, "NIX_CONFIG"); !strings.HasSuffix(nc, "store = ssh-ng://samuraipanzer@deskbox?ssh-key=/home/paulscoder/.ssh/deskbox_builder_ed25519") {
		t.Fatalf("not pinned to the desktop's store: %q", nc)
	}
}

// RESERVESTARVE: a run records beside its lock what its reread found, so a
// reserve waits only for the runs that can still reach its builder.
func TestARunRecordsItsRereadBesideItsLock(t *testing.T) {
	marks := func(w *World) []string {
		entries, _ := os.ReadDir(filepath.Join(w.Cfg.SlotDir, route.RereadDir))
		var out []string
		for _, e := range entries {
			b, _ := os.ReadFile(filepath.Join(w.Cfg.SlotDir, route.RereadDir, e.Name()))
			out = append(out, e.Name()+" "+strings.TrimSpace(string(b)))
		}
		return out
	}
	w, _, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d:\n%s", rc, stderr)
	}
	if got := marks(w); len(got) != 1 || !strings.HasSuffix(got[0], " start=1 unpinned") {
		t.Fatalf("nothing reserved: marks %q, want one `start=1 unpinned`", got)
	}
	w, _, _, stderr = pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveDesk(t, w, time.Hour)
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d:\n%s", rc, stderr)
	}
	if got := marks(w); len(got) != 1 || !strings.HasSuffix(got[0], " start=1 pinned=aws") {
		t.Fatalf("desktop reserved: marks %q, want one `start=1 pinned=aws`", got)
	}
}

// Plan 281, ROUTEEXPR: through the whole run, under a reservation, an
// expression and a bare derivation take a desk lock and run pinned, with
// nix told to evaluate here and to realise the derivation.

func TestAPinnedExpressionAndBareDerivationRunThroughTheLocksAndTheCommandIsShaped(t *testing.T) {
	const d = "/nix/store/ids81nxz1fq593v39k3n8n1051skjpgr-x.drv"
	for _, tc := range []struct {
		argv []string
		want string
	}{
		{[]string{"nix", "build", "--impure", "--expr", "(import ./x.nix) {}"}, "nix build --impure --expr (import ./x.nix) {} --max-jobs 0 --eval-store auto"},
		{[]string{"nix", "build", d}, "nix build " + d + "^* --max-jobs 0 --eval-store auto"},
	} {
		w, r, _, stderr := pinWorld(t, "boxbuild", tc.argv...)
		if err := reserve.Take(w.Cfg.SlotDir, reserve.Reservation{Builder: "aws", Owner: "o", Reason: "r", Start: time.Now(), MaxAge: time.Hour}); err != nil {
			t.Fatal(err)
		}
		if rc := w.Run(); rc != 0 || !r.called {
			t.Fatalf("%v: rc %d:\n%s", tc.argv, rc, stderr)
		}
		if got := strings.Join(r.argv, " "); got != tc.want {
			t.Errorf("argv = %q, want %q", got, tc.want)
		}
		if !strings.HasSuffix(envOf(r.env, "NIX_CONFIG"), "store = ssh-ng://samuraipanzer@deskbox?ssh-key=/home/paulscoder/.ssh/deskbox_builder_ed25519") {
			t.Errorf("not pinned to the desktop: %q", envOf(r.env, "NIX_CONFIG"))
		}
		if !strings.Contains(stderr.String(), "building on the desktop") {
			t.Errorf("no desktop slot taken:\n%s", stderr)
		}
	}
}
