package run

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"burl/builders/internal/config"
)

// Plan 1352, BOXSTORE: BURL_BUILD_KIND=boxstore is the counted form of the
// hand-typed `nix build --eval-store auto --store ssh-ng://<box> <attr>`
// that ROUTEPIN's refusal sends a lane to. It takes a box pool slot, wakes
// the box if it is down, never asks the desktop, and passes the store
// flags itself.

const boxStore = "ssh-ng://nixbuilder@buildbox?ssh-key=/home/paulscoder/.ssh/buildbox_ed25519"

func TestBoxstoreTakesASlotAndPassesTheStoreFlags(t *testing.T) {
	w, r, asks, stderr := pinWorld(t, "boxstore", "nix", "build", ".#x")
	var held string
	w.Exec = func(a, e []string, _ []*os.File) int {
		r.argv, r.env, r.called = a, e, true
		files, _ := filepath.Glob(filepath.Join(w.Cfg.SlotDir, "boxcheck*"))
		for _, f := range files {
			b, _ := os.ReadFile(f)
			held += string(b)
		}
		return 0
	}
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if !strings.Contains(held, "nix build .#x") {
		t.Fatalf("no box pool slot held the run while it ran; the slot files read %q", held)
	}
	if *asks != 0 {
		t.Fatalf("the desktop's gate was asked %d time(s)", *asks)
	}
	want := "nix build .#x --eval-store auto --store " + boxStore
	if got := strings.Join(r.argv, " "); got != want {
		t.Fatalf("argv = %q\nwant   %q", got, want)
	}
	if nc := envOf(r.env, "NIX_CONFIG"); strings.Contains(nc, "store =") {
		t.Fatalf("the store is in NIX_CONFIG as well: %q", nc)
	}
}

func TestBoxstoreWakesADownBox(t *testing.T) {
	w, r, asks, stderr := pinWorld(t, "boxstore", "nix", "build", ".#x")
	wakes := 0
	w.Answers = func(config.Builder) bool { return wakes > 0 }
	w.WakeCommand = func(config.Builder, *os.File) error { wakes++; return nil }
	if rc := w.Run(); rc != 0 || !r.called || wakes != 1 {
		t.Fatalf("rc %d, ran %v, wakes %d:\n%s", rc, r.called, wakes, stderr)
	}
	if *asks != 0 {
		t.Fatalf("the desktop's gate was asked %d time(s)", *asks)
	}
}

func TestBoxstoreRefusesWhatItCannotCarry(t *testing.T) {
	for _, argv := range [][]string{
		{"nix", "flake", "check"},
		{"just", "check"},
		{"nix", "build", ".#x", "--store", "ssh-ng://elsewhere"},
		{"nix", "build", ".#x", "--eval-store", "daemon"},
		{"nix", "build", ".#x", "--", "--rebuild"},
	} {
		w, r, _, stderr := pinWorld(t, "boxstore", argv...)
		if rc := w.Run(); rc != 2 || r.called {
			t.Fatalf("%v: rc %d, ran %v:\n%s", argv, rc, r.called, stderr)
		}
		if !strings.Contains(stderr.String(), "boxstore") {
			t.Fatalf("%v: the refusal does not name the kind:\n%s", argv, stderr)
		}
	}
}

func TestBoxstoreStillRunsWhileTheDesktopIsReserved(t *testing.T) {
	w, r, asks, stderr := pinWorld(t, "boxstore", "nix", "build", ".#x")
	reserveDesk(t, w, 1)
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if *asks != 0 {
		t.Fatalf("the reserved desktop's gate was asked %d time(s)", *asks)
	}
}
