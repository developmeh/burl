require "./spec_helper"
require "../src/burl_ui/platform"

# The seam ticket #94 asked for and the allowlist ticket #156 needed.
#
# **The reason this file can exist at all is `Platform.launcher=`.** The
# thing under test spawns processes, and a spec that opened a browser
# would be worse than no spec: it would pass on a machine with no
# handler, fail on a machine with a slow one, and open sixty tabs on a
# developer's desktop. So the launcher is swapped for one that records
# its arguments, which turns "what does burl hand to the operating
# system" -- the one question that actually matters here -- into an
# assertion.
#
# Every example restores it in an `ensure`. A leaked recording launcher
# would make a later spec silently not launch anything and pass anyway,
# which is the failure mode a global hook has and the reason
# `.reset_launcher` is a named method rather than a constant callers
# re-assign by hand.
private def with_recording_launcher(&)
  calls = [] of {String, Array(String)}
  Burl::UI::Platform.launcher = ->(command : String, args : Array(String)) do
    calls << {command, args}
    nil
  end
  begin
    yield calls
  ensure
    Burl::UI::Platform.reset_launcher
  end
end

describe Burl::UI::Platform do
  describe ".openable_url?" do
    it "accepts http and https" do
      Burl::UI::Platform.openable_url?("http://example.com").should be_true
      Burl::UI::Platform.openable_url?("https://example.com/a/b?c=d#e").should be_true
    end

    it "accepts a scheme in any case, because a scheme is case-insensitive" do
      Burl::UI::Platform.openable_url?("HTTPS://EXAMPLE.COM").should be_true
      Burl::UI::Platform.openable_url?("Http://example.com").should be_true
    end

    # The allowlist, stated as the list of things a note body must not be
    # able to make the desktop do. Every one of these is a *legal cmark
    # link destination* -- `cmark-gfm -t xml` hands all of them back as
    # ordinary `link` nodes -- so none of them is hypothetical, and the
    # only thing standing between a pasted note and `xdg-open` acting on
    # them is this predicate.
    it "refuses every scheme that is not http or https" do
      [
        "file:///etc/passwd",
        "file:///home/user/.ssh/id_ed25519",
        "javascript:alert(1)",
        "JavaScript:alert(1)",
        "data:text/html,<script>alert(1)</script>",
        "vbscript:msgbox(1)",
        "smb://server/share",
        "ssh://host",
        "mailto:someone@example.com",
        "tel:+15550100",
        "chrome://settings",
        "x-custom-handler://do-something",
      ].each do |target|
        Burl::UI::Platform.openable_url?(target).should be_false
      end
    end

    it "refuses a bare path or a relative reference, which xdg-open would happily open" do
      Burl::UI::Platform.openable_url?("/etc/passwd").should be_false
      Burl::UI::Platform.openable_url?("../../secrets").should be_false
      Burl::UI::Platform.openable_url?("example.com").should be_false
      Burl::UI::Platform.openable_url?("").should be_false
    end

    # `://` is required rather than just `http:`. Both allowed schemes
    # are hierarchical, so a host-less form is not something to pass on
    # -- and `http:evil` is exactly the shape a blocklist would wave
    # through.
    it "requires an authority, not just a scheme" do
      Burl::UI::Platform.openable_url?("http:example.com").should be_false
      Burl::UI::Platform.openable_url?("https://").should be_false
      Burl::UI::Platform.openable_url?("http://").should be_false
    end

    # The opener is spawned with an argument vector and never a shell, so
    # a space cannot split an argument on burl's side. The handler
    # downstream is somebody else's shell script, and a URL with a
    # newline or a NUL in it is not one a browser produced.
    it "refuses whitespace and control characters anywhere in the target" do
      Burl::UI::Platform.openable_url?("https://example.com/a b").should be_false
      Burl::UI::Platform.openable_url?("https://example.com\nfile:///etc/passwd").should be_false
      Burl::UI::Platform.openable_url?("https://example.com\t--flag").should be_false
      Burl::UI::Platform.openable_url?("https://example.com\u0000x").should be_false
    end
  end

  # The record the render manifest reports as `launch_requests` (plan
  # 285, BUG AWAYREADERS): the harness's launcher starts nothing, so this
  # is the only evidence a frame can carry that a start was asked for.
  describe ".start" do
    it "hands the command to the launcher and records the command line" do
      with_recording_launcher do |calls|
        before = Burl::UI::Platform.requested.size
        Burl::UI::Platform.start("/bin/burl-ui", ["burl://note/x"])
        calls.should eq [{"/bin/burl-ui", ["burl://note/x"]}]
        Burl::UI::Platform.requested.size.should eq before + 1
        Burl::UI::Platform.requested.last.should eq "/bin/burl-ui burl://note/x"
      end
    end

    it "records an opened URL too, since it goes through the same launcher" do
      with_recording_launcher do |_|
        Burl::UI::Platform.open_url("https://example.com/b").should be_true
        Burl::UI::Platform.requested.last.should end_with " https://example.com/b"
      end
    end
  end

  describe ".open_url" do
    it "hands an http URL to the platform's opener, once, as a single argument" do
      with_recording_launcher do |calls|
        Burl::UI::Platform.open_url("https://example.com/a").should be_true
        calls.size.should eq 1
        calls[0][0].should eq Burl::UI::Platform::OPEN_COMMAND
        calls[0][1].should eq ["https://example.com/a"]
      end
    end

    # The half that is a security property rather than a feature: a
    # refused scheme must not reach the launcher *at all*. Asserting the
    # return value alone would pass for an implementation that spawned
    # the process and then said false.
    it "never reaches the launcher for a refused scheme" do
      with_recording_launcher do |calls|
        Burl::UI::Platform.open_url("file:///etc/passwd").should be_false
        Burl::UI::Platform.open_url("javascript:alert(1)").should be_false
        Burl::UI::Platform.open_url("/etc/passwd").should be_false
        calls.should be_empty
      end
    end

    # A missing `xdg-open` is not a reason to take down an editor with an
    # unsaved note in it.
    it "reports false rather than raising when the opener cannot be run" do
      begin
        Burl::UI::Platform.launcher = ->(_command : String, _args : Array(String)) do
          raise File::NotFoundError.new("no such file", file: "xdg-open")
        end
        Burl::UI::Platform.open_url("https://example.com").should be_false
      ensure
        Burl::UI::Platform.reset_launcher
      end
    end
  end

  describe ".open_path" do
    # The attachment path. Deliberately *not* allowlisted: the string is
    # a file burl itself wrote to a temp directory or one the user picked
    # in burl's own browser, not something out of a note body -- and a
    # URL-scheme check here would refuse every attachment there is.
    it "opens a plain filesystem path, which .open_url would refuse" do
      with_recording_launcher do |calls|
        Burl::UI::Platform.open_path("/tmp/burl-attachment-x/outline.md").should be_true
        calls.size.should eq 1
        calls[0][1].should eq ["/tmp/burl-attachment-x/outline.md"]
      end
    end
  end

  describe "OPEN_COMMAND" do
    # Compile-time dispatch, so there is exactly one of these in a built
    # binary and the assertion is about the platform this suite is
    # running on. `nix flake check` runs it on Linux; the darwin arm is
    # covered by the same line reading `open` when this suite is built
    # there, which is all a compile-time branch can be asked for.
    it "is the desktop opener for the platform this was compiled for" do
      {% if flag?(:darwin) %}
        Burl::UI::Platform::OPEN_COMMAND.should eq "open"
      {% else %}
        Burl::UI::Platform::OPEN_COMMAND.should eq "xdg-open"
      {% end %}
    end
  end
end
