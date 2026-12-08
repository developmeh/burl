package boxd

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"regexp"
	"strings"
)

// Limits is the builder key's `limits` (plan 281, SSHNG-LIMITS): the
// max-jobs and cores this machine's nix-daemon builds with. A laptop
// building in this machine's store over ssh-ng cannot set them, because
// an ssh-ng store forwards no client setting, so `just check` asks here
// and prints what it is given. It is read-only: it runs the system nix
// twice and writes nothing, the wrapper lease included.
type Limits struct {
	// Nix is the system nix, by absolute path (a box unit and a forced
	// command get a minimal PATH).
	Nix string
	// Run runs argv with exactly env as its environment and returns its
	// stdout and stderr together. Replaceable for a test.
	Run    func(argv, env []string) (string, error)
	Stdout io.Writer
	Stderr io.Writer
}

// limitsEnv is the whole environment the reads get. The daemon reads
// /etc/nix/nix.conf and nix's defaults, and never this user's own config
// nor an NIX_CONFIG in the ssh session, so the reads must not either.
var limitsEnv = []string{"NIX_USER_CONF_FILES=/dev/null"}

var settingNumber = regexp.MustCompile(`^[0-9]+$`)

// Print prints "max-jobs N cores M" and returns 0, or prints nothing on
// stdout, says why on stderr and returns 1. nix prints max-jobs = auto as
// its number, so anything but a number is a failed read.
func (l *Limits) Print() int {
	var vals []string
	for _, name := range []string{"max-jobs", "cores"} {
		out, err := l.Run([]string{l.Nix, "--extra-experimental-features", "nix-command", "config", "show", name}, limitsEnv) // rule:limitsenv
		v := strings.TrimRight(out, "\n")
		if err != nil || !settingNumber.MatchString(v) { // rule:limitsnumber
			first := strings.SplitN(v, "\n", 2)[0]
			if first == "" {
				first = "(nothing)"
			}
			fmt.Fprintf(l.Stderr, "burl-deskbox: limits: %s config show %s gave no number: %s\n", l.Nix, name, first)
			return 1
		}
		vals = append(vals, v)
	}
	fmt.Fprintf(l.Stdout, "max-jobs %s cores %s\n", vals[0], vals[1])
	return 0
}

// SystemNix is the first system nix that exists: the default profile's,
// as on the desktop, or NixOS's, as on the AWS box.
func SystemNix(exists func(string) bool) string {
	for _, p := range []string{"/nix/var/nix/profiles/default/bin/nix", "/run/current-system/sw/bin/nix"} {
		if exists(p) { // rule:systemnix
			return p
		}
	}
	return "/nix/var/nix/profiles/default/bin/nix"
}

// Executable is SystemNix's exists: a regular file that may be run.
func Executable(p string) bool {
	st, err := os.Stat(p)
	return err == nil && st.Mode().IsRegular() && st.Mode()&0o111 != 0
}

// RunEnv is Limits' Run: argv under exactly env, stdout and stderr together.
func RunEnv(argv, env []string) (string, error) {
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Env = env
	out, err := cmd.CombinedOutput()
	return string(out), err
}
