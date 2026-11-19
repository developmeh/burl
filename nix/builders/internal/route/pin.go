package route

import (
	"fmt"
	"strings"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/reserve"
)

// The pin (plan 281, BOXONLY). While any builder is reserved, a box run
// builds in the routed builder's own store instead of handing derivations
// to the laptop's daemon, which would spread them over /etc/nix/machines
// and so onto the reserved builder; a local run, which nix spills the same
// way, refuses. Without a reservation nothing here applies, and the
// spill-over stays (ROUTEPIN, as Paul ruled).

// StoreURI is a remote builder's store, as `--store` and `store =` take it.
// It carries the builder's key, so it works without a Host entry in the
// ssh config (measured: the box form built only on the box, 2026-11-19).
func StoreURI(b config.Builder) string {
	uri := fmt.Sprintf("ssh-ng://%s@%s", b.User, b.Host)
	if b.SSHKey != "" {
		uri += "?ssh-key=" + b.SSHKey
	}
	return uri
}

// BuilderLabel is how messages name a builder: its label, or its name.
func BuilderLabel(cfg *config.Config, name string) string {
	for _, b := range cfg.Builders {
		if b.Name == name {
			if b.Label != "" {
				return b.Label
			}
			return b.Name
		}
	}
	return name
}

// Refusal is why a run of this kind cannot start under these
// reservations, or "". A reservation that is past its max age, or whose
// file cannot be read, refuses every run: a session that died holding it
// has left a question only a person can answer, so it is never silently
// ignored. An active one refuses a local run.
func Refusal(cfg *config.Config, rs []reserve.Reservation, kind string, now time.Time) string {
	for _, r := range rs {
		desc := r.Describe(BuilderLabel(cfg, r.Builder), now)
		switch {
		case r.Problem != "": // rule:reserveproblem
			return desc + ". Read it, then release it: burl-route release " + r.Builder
		case r.Expired(now): // rule:reserveexpired
			return desc + "; it is past its max age, so nothing builds until its owner says whether the run is done. Release it (burl-route release " + r.Builder + ") or take it again with a new max age"
		}
	}
	if kind == "boxcheck" || kind == "boxbuild" || len(rs) == 0 { // rule:reservelocal
		return ""
	}
	return rs[0].Describe(BuilderLabel(cfg, rs[0].Builder), now) +
		". A run here would let nix hand derivations to it. Run it on the box instead: BURL_BUILD_KIND=boxbuild (a nix build) or boxcheck (a check)"
}

// IsReserved reports whether a builder is reserved.
func IsReserved(rs []reserve.Reservation, name string) bool {
	for _, r := range rs {
		if r.Builder == name {
			return true
		}
	}
	return false
}

// PinCommand is the command a pinned run executes, or a refusal. Under the
// pin every nix call the command makes uses the remote store, through
// NIX_CONFIG. `nix build`, `nix flake check` and `just check` run as
// given. `nix develop [ref] -c just check ...` cannot: nix develop
// refuses a remote store ("is not a local store so it does not support
// command execution", measured), and realising its shell here could hand
// that build to the reserved builder. So it runs as the devshell's own
// `just`, which justOf finds for the flake ref and refuses when that `just`
// is not already on this machine: nothing builds here to get it. The
// shell's own variables are link paths for compiling here, which a check
// built on the box does not read.
func PinCommand(argv []string, justOf func(ref string) (string, string)) ([]string, string) {
	if _, why := Shape(argv); why != "" {
		return nil, "under a reservation " + strings.TrimPrefix(why, "a boxbuild ")
	}
	if !(argv[0] == "nix" && argv[1] == "develop") {
		return argv, ""
	}
	ref, at := ".", 0
	for i := 2; i < len(argv); i++ {
		a := argv[i]
		if a == "-c" || a == "--command" {
			at = i
			break
		}
		switch {
		case a == "--max-jobs" && i+1 < len(argv):
			i++ // Shape's own flag; the box decides its jobs
		case strings.HasPrefix(a, "-"):
			return nil, fmt.Sprintf("under a reservation `nix develop` runs as the devshell's just, which cannot carry nix develop's %s; drop it", a)
		case ref != ".":
			return nil, "under a reservation `nix develop` takes one flake ref at most"
		default:
			ref = a
		}
	}
	just, why := justOf(ref) // rule:pinjust
	if why != "" {
		return nil, why
	}
	return append([]string{just}, argv[at+2:]...), ""
}

// PinEnv is NIX_CONFIG with the routed builder's store added.
func PinEnv(nixConfig, store string) string {
	if nixConfig != "" {
		nixConfig += "\n"
	}
	return nixConfig + "store = " + store
}
