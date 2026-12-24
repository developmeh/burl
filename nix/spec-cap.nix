# The cap on each spec process (nix/spec-cap-watch.sh), for a check that
# runs a suite: `install` before the suite is compiled, `env` on the
# derivation. `mb` is what one process and everything it starts may hold;
# `quiet` is how long, in seconds, may pass with no new example started.
rec {
  install = "cp ${./spec-cap.cr} spec/zz_spec_cap_spec.cr";
  # For a suite whose every spec file must require its helper before `spec`,
  # as ui's must (sticky_main_spec.cr).
  installBehindHelper = "(echo 'require \"./spec_helper\"'; cat ${./spec-cap.cr}) > spec/zz_spec_cap_spec.cr";
  env = { mb, quiet ? 600 }: {
    SPEC_CAP_WATCH = "${./spec-cap-watch.sh}";
    SPEC_CAP_MB = toString mb;
    SPEC_CAP_QUIET_S = toString quiet;
  };
}
