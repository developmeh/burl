require "./spec_helper"

# VERSYM (nix/crystal-versym/default.nix): every Crystal program here is
# linked with `-Wl,--no-export-dynamic`, so `.dynsym` no longer names our
# methods. A backtrace must still name them: Crystal reads the name from
# DWARF and falls back to `dladdr` (which needs `.dynsym`) only without
# debug info. This spec binary is linked through that wrapper, so a frame
# named here is a frame named without the export.

private def versym_backtrace_probe_raises : Nil
  raise "versym probe"
end

describe "backtraces under --no-export-dynamic (VERSYM)" do
  it "name the method that raised" do
    trace = begin
      versym_backtrace_probe_raises
      [] of String
    rescue ex
      ex.backtrace
    end
    trace.should_not be_empty
    trace.any?(&.includes?("versym_backtrace_probe_raises")).should be_true
  end
end
