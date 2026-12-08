package main

import (
	"strings"
	"testing"

	"burl/builders/internal/config"
)

// The harness overrides find the desktop and the box by their roles: the
// desktop is the gated remote, the box the waiter with no login gate.
// Since DESK-WAIT the desktop waits too, so "the remote that waits" no
// longer names the box alone; read that way, the box's overrides landed
// on the desktop and the desktop's were never applied (burl-route-parity
// red at 641e4bfef).
func TestTheOverridesFindTheDesktopAndTheBoxByRole(t *testing.T) {
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("BURL_BOX_CHECK_SLOTS", "1")
	t.Setenv("BURL_DESK_CHECK_SLOTS", "2")
	t.Setenv("BURL_DESK_ASK", "stub-ask desk")
	t.Setenv("BURL_BOX_ANSWERS", "stub-answers box")
	if err := applyEnv(cfg); err != nil {
		t.Fatal(err)
	}
	byName := map[string]config.Builder{}
	for _, b := range cfg.Remotes() {
		byName[b.Name] = b
	}
	d, a := byName["desktop"], byName["aws"]
	if d.Slots != 2 || strings.Join(d.Ask, " ") != "stub-ask desk" {
		t.Errorf("desktop slots %d, ask %q: the desktop's overrides did not reach it", d.Slots, d.Ask)
	}
	if a.Slots != 1 || strings.Join(a.Answers, " ") != "stub-answers box" {
		t.Errorf("aws slots %d, answers %q: the box's overrides did not reach it", a.Slots, a.Answers)
	}
}
