# FIRST, before `spec` (plan 281, STICKYRACE): `require "spec"` runs
# `Spec.cli.main(ARGV)` at top level, and `--junit_output` makes that
# create its file -- a `File.open`, so a `Fiber.syscall`, so a moment the
# 1.21 monitor may hand the main thread's scheduler to a pool thread
# (`StickyMain`'s header). Recorded after it, `StickyMain.record!` found
# itself on that pool thread and refused: 4 of 6 UI baselines under
# `crystal spec --junit_output` at box load 37. Recorded here, the
# guard is in place before anything opens a file, as it is in ui.cr.
# Every spec file requires this file first; `sticky_main_spec.cr`
# checks that it does.
require "../src/burl_ui/sticky_main"
# Plan 418 slice 2: a UI spec binary is also an SVG child. `SvgChild::Host`
# starts this executable with `--svg-worker`, as burl-ui starts itself, so
# a spec drives the real child rather than a stand-in. Before `spec`, whose
# CLI would refuse the flag.
require "../src/burl_ui/svg_child"
require "../src/burl_ui/puml_dot"
# Plan 1591 slice 4: a spec hands the child a stand-in `dot` (one that
# never exits) through the environment the child inherits. Read only
# here, in the spec binary; burl-ui itself never looks `dot` up this way.
if (stand_in = ENV["BURL_SPEC_PUML_DOT"]?) && ARGV.first? == Burl::UI::SvgChild::FLAG
  Burl::UI::PumlDot.override = stand_in
end
Burl::UI::SvgChild.serve_if_asked!(ARGV)
require "spec"
require "file_utils"
require "burl-backend/burl"
require "./support/suite_dirs"

# The host key an accept is signed with (`Burl::AcceptSignature`), held in
# memory for the whole suite. The window signs a press with this computer's
# key file, which a spec must neither read from whoever runs the suite nor
# leave in the suite's own config folder (`LeakGuard`).
class SpecAcceptKeys < Burl::AcceptSignature::Keys
  def initialize
    @pair = Burl::Serve::HostKeyPair.generate
  end

  def signing : Burl::Serve::HostKeyPair
    @pair
  end

  def checking : Burl::Serve::HostKeyPair?
    @pair
  end
end

Burl::AcceptSignature.keys = SpecAcceptKeys.new

# `EditController` mutates real data through `Burl::Notes`, so its specs
# need an actual `.burl` file (same reasoning as backend/spec/spec_helper.cr's
# own `with_test_db`).
def with_test_db(&)
  path = File.tempname("burl-ui-spec", ".burl")
  db = Burl::Database.create(path)
  begin
    yield db
  ensure
    db.close
    File.delete(path) if File.exists?(path)
    # A write a spec made under a held lock waits beside the notebook
    # (ADR-0074), and the queue file outlives the database by design.
    File.delete?(Burl::WriteQueue.path_for(path))
    LeakGuard.deleted(path)
  end
end

# A real directory, for a spec whose subject reads or writes one.
#
# **It was deleted and is back, for a different caller.** `2c2a186` moved
# `FileBrowser` into `raylib-widgets` and took this with it, because the
# browser was its only user and stubbing a filesystem out from under a
# *file* browser would have left the only interesting part untested.
# `ShaderTrust::Store` and `ShaderLog` want the same thing for the same
# reason -- both are files on disk outside the `.burl` (ADR-0023 §5), and
# a store that never touched a filesystem would be asserting a Hash.
#
# Same shape as `with_test_db` above: make the fixture, hand it to the
# block, remove it in an `ensure` so a failing expectation still cleans
# up after itself.
def with_test_dir(&)
  path = File.tempname("burl-ui-spec-dir")
  Dir.mkdir_p(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path) if Dir.exists?(path)
  end
end

# A run's own cache and account home (plan 284), as backend/spec's
# spec_helper does and for its reasons: every save locks its notebook
# under `Database.lock_dir`, which falls back to the person's real
# ~/.cache with no XDG_CACHE_HOME set, and nothing removes the file;
# #416's third lock and the handoff socket's second site use the
# account's home. A child process this suite starts (`support/child_modes`)
# inherits both through the environment, so two processes of one spec
# lock in one place. Set before the support files, which a child may act
# on as soon as they load.
Burl::Paths.account_home_override = (ENV["BURL_SPEC_ACCOUNT_HOME"] ||= File.tempname("uh").tap { |home| Dir.mkdir_p(home) })
ENV["XDG_CACHE_HOME"] = (ENV["BURL_SPEC_CACHE"] ||= File.tempname("uc").tap { |cache| Dir.mkdir_p(cache) })

require "./support/child_modes"
require "./support/leak_guard"
require "../src/burl_ui/trust_since_reads"
require "./support/on_channel"

# Pairing's word check, typed for the person (plan 2583, PF8): the word
# they would read off home's own screen is the one at `home.position` of
# home's five.
def spec_checked(home : Burl::Serve::Client::PairHome) : Burl::Serve::Client::Confirmed
  home.confirm(Burl::Identity::Words.list(home.fingerprint).not_nil![home.position]).not_nil!
end

# Meets home with `code`, types its word and sends the request.
def spec_pair_request(base_url : String, code : String, signer : Burl::Identity::Signs) : Burl::Serve::Client::PairTicket
  Burl::Serve::Client.pair_request(base_url, signer, spec_checked(Burl::Serve::Client.pair_home(base_url, code, met: OnChannel.met(base_url))))
end

# A `Jobs` launcher that starts nothing: each submitted job waits in
# `bodies` until the spec runs it, so an example can look at the app
# between a press and the job's work.
class SpecHeldJobs
  getter bodies = [] of Proc(Nil)

  def launcher : Proc(Proc(Nil), Nil)
    ->(body : Proc(Nil)) { @bodies << body; nil }
  end

  def run_next : Nil
    @bodies.shift.call
  end
end

# An app with a key reads whose trust changed off the frame and keeps the
# levels in the state folder (`app_trust_since.cr`). Off for the suite;
# `trust_since_app_spec.cr` and the other specs of it turn it on.
Burl::UI::TrustSinceReads.on = false
