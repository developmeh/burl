package run

import (
	"path/filepath"
	"testing"
	"time"
)

// PERF-QUIET-B': a run names the lock it holds in its command's
// environment, so `burl-route quiet` inside it can take the others.
func TestARunNamesItsLockToItsCommand(t *testing.T) {
	w, r, _, stderr := pinWorld(t, "boxbuild", "nix", "build", ".#x")
	reserveDesk(t, w, time.Hour)
	if rc := w.Run(); rc != 0 || !r.called {
		t.Fatalf("rc %d, ran %v:\n%s", rc, r.called, stderr)
	}
	if got, want := envOf(r.env, "BURL_ROUTE_LOCK"), filepath.Join(w.Cfg.SlotDir, "boxcheck1"); got != want {
		t.Fatalf("BURL_ROUTE_LOCK = %q, want %q", got, want)
	}
}
