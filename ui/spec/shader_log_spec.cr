require "./spec_helper"
require "../src/burl_ui/shader_log"

# Where a session's shader failures go (ADR-0023 §2, ticket #121).
#
# The raylib-free half of the compile cache, deliberately, and the same
# split `shader_trust_spec.cr` describes: the policy about *where* the
# log lives and *what* a line says is pure, and the compile that produces
# a line is not. `ShaderCache` itself links raylib and needs a GL context
# to say anything interesting, so it is verified against the real binary
# instead -- this suite vendors no raylib-cr at all (see
# `checks.burl-ui-spec` in `ui/flake-module.nix`).

private def with_env(name : String, value : String?, &)
  previous = ENV[name]?
  if value
    ENV[name] = value
  else
    ENV.delete(name)
  end
  begin
    yield
  ensure
    if previous
      ENV[name] = previous
    else
      ENV.delete(name)
    end
  end
end

describe Burl::UI::ShaderFailure do
  it "spells the two kinds the way the log and the icon UI read them" do
    Burl::UI::ShaderFailure::Compile.label.should eq "compile-failure"
    Burl::UI::ShaderFailure::Link.label.should eq "link-failure"
  end
end

describe Burl::UI::ShaderLog do
  describe ".default_path" do
    it "takes BURL_UI_SHADER_LOG over everything else" do
      # Without this override every spec run and every render scenario
      # that ever trusts a shader writes into the developer's real
      # ~/.local/state -- the same reason `BURL_UI_SETTINGS` and
      # `BURL_UI_SHADER_TRUST` exist.
      with_env("BURL_UI_SHADER_LOG", "/tmp/burl-spec-shaders.log") do
        Burl::UI::ShaderLog.default_path.should eq "/tmp/burl-spec-shaders.log"
      end
    end

    it "lands in XDG_STATE_HOME/burl otherwise" do
      # State, not config and not cache: the XDG spec names state for
      # logs, and ADR-0023 §1's "the config directory gets nothing" is
      # about shader sources and compiled artifacts, neither of which
      # this is.
      with_env("BURL_UI_SHADER_LOG", nil) do
        with_env("XDG_STATE_HOME", "/xdg-state") do
          Burl::UI::ShaderLog.default_path.should start_with "/xdg-state/burl/"
        end
      end
    end

    it "falls back to ~/.local/state/burl with no XDG_STATE_HOME" do
      with_env("BURL_UI_SHADER_LOG", nil) do
        with_env("XDG_STATE_HOME", nil) do
          Burl::UI::ShaderLog.default_path.should start_with(
            File.join(Path.home.to_s, ".local", "state", "burl"))
        end
      end
    end
  end

  describe ".filename" do
    it "carries the date and the pid, so two sessions cannot interleave" do
      # The pid is the half that matters: two burl windows open on one
      # afternoon share a date, and an author reading a shuffled deck of
      # two sessions' failures cannot answer "did three of my icons
      # break, or one", which is the only question this file exists for.
      name = Burl::UI::ShaderLog.filename(Time.local(2026, 8, 19, 14, 3, 11), 4242)
      name.should eq "shader-failures-2026-08-19-4242.log"
    end
  end

  describe "#record" do
    it "creates the directory and appends one line per failure" do
      with_test_dir do |dir|
        path = File.join(dir, "nested", "shaders.log")
        log = Burl::UI::ShaderLog.new(path)
        log.record("diamond", "a" * 64, Burl::UI::ShaderFailure::Link, "/notes.burl")
        log.record("flame", "b" * 64, Burl::UI::ShaderFailure::Compile)
        lines = File.read_lines(path)
        body = lines.reject(&.starts_with?("#"))
        body.size.should eq 2
        body[0].should contain "link-failure"
        body[0].should contain "diamond"
        body[0].should contain "/notes.burl"
        body[1].should contain "compile-failure"
        body[1].should contain "flame"
      end
    end

    it "writes its header once per session, not once per line" do
      with_test_dir do |dir|
        path = File.join(dir, "shaders.log")
        log = Burl::UI::ShaderLog.new(path)
        3.times { |i| log.record("s#{i}", "c" * 64, Burl::UI::ShaderFailure::Compile) }
        headers = File.read_lines(path).count(&.starts_with?("# burl shader failures"))
        headers.should eq 1
      end
    end

    it "keeps only a prefix of the content hash, not the whole thing" do
      # Long enough to tell two revisions of one icon apart in a log,
      # short enough not to wrap the line. Nothing is keyed on it -- the
      # cache's key is the full `Burl::Shader#content_hash`.
      with_test_dir do |dir|
        path = File.join(dir, "shaders.log")
        hash = "0123456789abcdef" * 4
        Burl::UI::ShaderLog.new(path).record("d", hash, Burl::UI::ShaderFailure::Link)
        body = File.read_lines(path).reject(&.starts_with?("#"))
        body[0].should contain "0123456789ab"
        body[0].should_not contain hash
      end
    end

    it "never raises when the log cannot be written" do
      # **The contract.** Failing to write a diagnostic about a shader
      # that already failed must not be what stops somebody opening their
      # notes -- the same stance ADR-0023 §2 takes on the compile itself.
      log = Burl::UI::ShaderLog.new("/proc/burl-spec-cannot-exist/shaders.log")
      log.record("diamond", "a" * 64, Burl::UI::ShaderFailure::Link)
    end
  end
end
