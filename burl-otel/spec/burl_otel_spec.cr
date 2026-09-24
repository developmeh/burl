require "./spec_helper"

describe Burl::OTel do
  # The shard's own version, not burl's -- see the constant's comment and
  # `todotxt/flake-module.nix`'s argument for the same exception.
  #
  # This example also exists to keep `checks.burl-otel-spec` from being
  # green over nothing. `crystal spec` over an empty spec directory
  # exits 0 and reports zero examples, which is indistinguishable in a
  # build log from a suite that ran and passed; the flake module refuses
  # a zero count for that reason, and this is the example that keeps the
  # count above zero from the first commit.
  it "reports its own version, which is not burl's" do
    Burl::OTel::VERSION.should match(/\A\d+\.\d+\.\d+\z/)
  end
end
