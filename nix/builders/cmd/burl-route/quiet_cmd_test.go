package main

import (
	"testing"

	"burl/builders/internal/config"
)

// A --wait that is not a whole number of seconds is refused, and nothing
// runs (PERF-QUIET-B').
func TestQuietRefusesABadWait(t *testing.T) {
	cfg, err := config.Load("../../builders.example.toml")
	if err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{
		{"--wait", "soon", "--", "false"},
		{"--wait", "-5", "--", "false"},
		{"--"},
		{"false"},
	} {
		if rc := quietCmd(cfg, args); rc != 2 {
			t.Errorf("%q: rc %d, want 2", args, rc)
		}
	}
}
