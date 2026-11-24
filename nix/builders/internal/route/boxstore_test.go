package route

import (
	"strings"
	"testing"
)

// Plan 1352, BOXSTORE: `plan boxstore` says what `run` does.

func TestBoxstorePlanNamesTheBoxsPoolAndAsksNoOtherBuilder(t *testing.T) {
	f := free()
	p := decideUnder(t, f, nil, "boxstore", "nix", "build", ".#x")
	if p.Exit != 0 {
		t.Fatalf("refused:\n%s", all(p))
	}
	if r := line(p, "route"); !strings.HasPrefix(r, "aws pool=") {
		t.Fatalf("route = %q\n%s", r, all(p))
	}
	want := "nix build .#x --eval-store auto --store ssh-ng://nixbuilder@buildbox?ssh-key=/home/paulscoder/.ssh/buildbox_ed25519"
	if c := line(p, "command"); c != want {
		t.Fatalf("command = %q\nwant      %q", c, want)
	}
	if called(f, "ask") || called(f, "path") || len(f.spilled) != 0 {
		t.Fatalf("another builder was asked: %v %v", f.calls, f.spilled)
	}
}

func TestBoxstorePlanRefusesWhatRunRefuses(t *testing.T) {
	for _, argv := range [][]string{
		{"nix", "flake", "check"},
		{"nix", "build", ".#x", "--store", "ssh-ng://elsewhere"},
		{"nix", "build", ".#x", "--", "--rebuild"},
	} {
		p := decideUnder(t, free(), nil, "boxstore", argv...)
		if p.Exit != 2 || !strings.Contains(all(p), "boxstore") {
			t.Fatalf("%v: exit %d\n%s", argv, p.Exit, all(p))
		}
	}
}
