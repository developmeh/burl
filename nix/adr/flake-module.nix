# `checks.burl-adr-status`: docs/adr/README.md's Status column still
# agrees with the Status section of every ADR it links (#234).
#
# The failure this closes: an ADR's own Status line moves -- Proposed to
# Accepted, Accepted to Superseded -- and the table in README.md, which
# a reader trusts *instead of* opening the file, keeps saying the old
# thing. It has already happened silently once: #227 found 0026 and
# 0027 both still reading Proposed in the table days after their own
# files said Accepted, and the only reason anybody noticed is that a
# ticket happened to be open against the neighbouring row. Same shape as
# #228 (docs/diagrams), one directory over -- a hand-kept derived view
# with nothing that fails when it drifts.
#
# Pure text, so this needs less than #228's manifest did: no hash to
# seed, nothing to write, just `docs/adr/status-check.sh` reading both
# sides and failing loudly (file, its own status, the table's claim)
# whenever they disagree. It also asserts every docs/adr/NNNN-*.md
# appears in the table exactly once -- the drift in the other direction,
# a new ADR nobody linked, is invisible today the same way a stale
# status is. Both checks are one parse of the same two inputs, so
# splitting them into separate scripts would only be two places to keep
# in sync instead of one.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      checks.burl-adr-status = pkgs.stdenv.mkDerivation {
        name = "burl-adr-status";
        src = ../../docs/adr;
        dontConfigure = true;
        buildPhase = ''
          bash status-check.sh
        '';
        installPhase = "touch $out";
      };
    };
}
