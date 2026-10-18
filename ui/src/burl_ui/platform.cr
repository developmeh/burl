require "burl-backend/burl/paths"

module Burl
  module UI
    # The one place burl hands a string to the operating system
    # (ticket #94, the half ticket #156 needed).
    #
    # Before this there was exactly one such place -- `xdg-open` spelled
    # out inside `App#open_attachment` -- and #94's argument for moving
    # it was not that one call site is a problem. It is that the *second*
    # one is: #156 wants to open an `http` URL from a note body, and a
    # second `Process.new("xdg-open", ...)` in a different file is how a
    # platform decision stops being a decision and becomes two habits
    # that can disagree. So the command name moved here and nothing else
    # did: `#extract_attachment` still owns temp files, this module owns
    # only "hand `target` to whatever the desktop uses to open things".
    #
    # ## The policy, stated here because this is where it is enforced
    #
    # **burl claims a platform when someone has run it there, not when
    # the code compiles for it.** `meta.platforms = lib.platforms.linux`
    # in `ui/flake-module.nix` stays until that changes. The
    # `{% if flag?(:darwin) %}` below makes macOS *possible* -- it does
    # not make it supported, and a later reader should not mistake one
    # for the other. Nothing here has ever run on a Mac.
    #
    # That is also why the dispatch is compile-time rather than a runtime
    # `case ENV["XDG_SESSION_TYPE"]?` or a probe for which binary exists:
    # a build for one platform should not carry another's fallbacks, and
    # a compile-time branch is the only kind that is *checked* -- the
    # arm that is not taken still has to parse and typecheck, and the arm
    # that is taken is the only code in the binary.
    #
    # ## Why `Platform` and not `App`
    #
    # It is a module of plain module functions with no raylib, no
    # `Burl::UI::App` and no window in it, for the reason
    # `markdown.cr`/`body_tokens.cr` next door are: the half that decides
    # *whether* a string may be handed to the OS is exactly the half
    # worth testing, and `ui/spec/platform_spec.cr` tests it under a bare
    # `crystal spec` with no display. `.launcher=` is what makes the
    # other half testable too -- see there.
    module Platform
      # What the desktop's "open this with whatever handles it" command
      # is called. `xdg-open` everywhere but macOS, which spells the same
      # verb `open`.
      #
      # Windows is deliberately absent rather than mapped to `start`:
      # `start` is a `cmd.exe` builtin and not a program, so it cannot be
      # spawned the way these two can, and the shell quoting that makes
      # it work is exactly the kind of untested code #94 refused to
      # write. A Windows build does not compile today for a dozen other
      # reasons; when one does, this constant is the first thing it has
      # to answer for, and it should answer with a real implementation
      # rather than inherit a plausible-looking string.
      OPEN_COMMAND =
        {% if flag?(:darwin) %}
          "open"
        {% else %}
          "xdg-open"
        {% end %}

      # The schemes a note body may hand to the OS handler, as an
      # **allowlist** (ticket #156).
      #
      # This is a security boundary and not a convenience: a note body is
      # arbitrary text -- typed, pasted, imported from another tool, or
      # written by the MCP server on an assistant's say-so -- and
      # `#open_url` is a single click away from it. `xdg-open` will
      # cheerfully act on `file:///home/you/.ssh/id_ed25519`, and a
      # desktop with a handler registered for some `x-app:` scheme will
      # act on that too. What burl can promise about a link in a body is
      # "this opens a web page", so those are the two schemes.
      #
      # An allowlist rather than a blocklist of the dangerous ones,
      # because the dangerous set is open: it is every scheme every
      # application on the user's machine has ever registered, which
      # burl cannot enumerate and would have to keep enumerating. Two
      # entries that need a reason to grow is the shape that stays
      # correct on a machine nobody here has seen.
      URL_SCHEMES = {"http", "https"}

      # The schemes a note body's text is *scanned* for, which is a
      # different question from the one above and was the same constant
      # until #458.
      #
      # **Two roles were sharing one list and they pull opposite ways.**
      # `URL_SCHEMES` answers "may this be handed to the OS", and its
      # whole argument is that it must stay short. `ExternalLinks` was
      # asking it a second question -- "does a run of text starting here
      # look like a link" -- and the two agreed only because every
      # scheme burl could draw was also one it could launch.
      #
      # `burl://` breaks that: it must be *found* in body text, so a
      # reference pasted into a note is clickable, and it must **never**
      # reach `#open_url`, because burl resolves it itself against the
      # database already open (`App#follow_burl_link!`). Adding it to
      # the allowlist above would have made a note body able to ask the
      # desktop to launch whatever has registered `burl:` -- which on a
      # machine where #482 is done is burl, and on any other machine is
      # an open question. That is exactly the reasoning the allowlist
      # exists to enforce, so the allowlist does not grow.
      #
      # Kept as a superset rather than a separate list of one: a scheme
      # that can be opened can obviously be drawn, so deriving this from
      # that is what stops the two drifting when the next one is added.
      LINK_SCHEMES = URL_SCHEMES + {NOTE_SCHEME}

      # burl's own scheme (#458). Named here rather than in `NoteRef`
      # because the scanner above and the address module both need it
      # and neither owns the other.
      NOTE_SCHEME = "burl"

      # How a target is actually spawned -- swappable, because a spec
      # must not open a browser.
      #
      # This is the seam's real payoff and the reason `#open_url`'s
      # refusals are testable at all. `ui/spec/platform_spec.cr` sets a
      # recording launcher, asserts that `http://` reaches it and that
      # `file://` and `javascript:` do not, and puts the real one back in
      # an `ensure`. Nothing in the app ever sets it: production runs
      # exactly the default below.
      #
      # A `Proc` on the module rather than an injected collaborator
      # threaded through `App`, because there is one process-wide answer
      # to "how does this machine launch things" and threading it would
      # have meant a constructor argument in a class that already has
      # fifteen.
      alias Launcher = Proc(String, Array(String), Nil)

      # `Process.new`, not `Process.run`: `run` waits for the child, and
      # while `xdg-open` usually forks and returns immediately, several
      # of the desktop-specific openers it delegates to (and `xdg-open`'s
      # own generic fallback) `exec` the application and stay in the
      # foreground for as long as it runs. `run` would therefore freeze
      # burl's frame loop for the lifetime of whatever the user just
      # opened, which is a hang, not a delay. An unwaited `Process` is
      # reaped by Crystal's own SIGCHLD handling, so this leaves no
      # zombie behind either.
      #
      # stderr is inherited so the opener's own complaints (no handler
      # for this type, no display) reach the terminal burl was launched
      # from; stdin and stdout are closed, since a GUI opener has no use
      # for either and a child inheriting stdout can interleave with
      # burl's own diagnostics. (Moved here verbatim from
      # `App#launch_with_default_handler`, which is now one line.)
      # No type annotation on the constant -- Crystal does not allow one
      # -- so the `: Nil` return annotation on the proc literal is what
      # makes this a `Launcher` and not a `Proc(String, Array(String),
      # Process)`. Without it `@@launcher = DEFAULT_LAUNCHER` fails to
      # typecheck, which is a good failure and an obscure-looking one.
      DEFAULT_LAUNCHER = ->(command : String, args : Array(String)) : Nil {
        Process.new(command, args,
          input: Process::Redirect::Close,
          output: Process::Redirect::Close,
          error: Process::Redirect::Inherit)
        nil
      }

      @@launcher : Launcher = DEFAULT_LAUNCHER

      def self.launcher=(launcher : Launcher) : Launcher
        @@launcher = launcher
      end

      # Back to spawning real processes. A named method rather than
      # asking callers to remember `DEFAULT_LAUNCHER`, so a spec's
      # `ensure` cannot restore the wrong thing.
      def self.reset_launcher : Nil
        @@launcher = DEFAULT_LAUNCHER
      end

      # Every command line this process asked the launcher to start, in
      # order, as `command arg...`. The render manifest reports it
      # (`launch_requests`): the harness's launcher starts nothing, and a
      # frame cannot see a process.
      @@requested = [] of String

      def self.requested : Array(String)
        @@requested
      end

      # `command` with `args`, through the launcher, and recorded.
      def self.start(command : String, args : Array(String)) : Nil
        @@requested << ([command] + args).join(' ')
        @@launcher.call(command, args)
      end

      # Is `target` a URL burl is willing to hand to the OS handler?
      #
      # Asked by the *pointer* as well as by the opener
      # (`App#update_body_link_cursor`), which is why it is a predicate
      # and not only a guard inside `#open_url`: blue text that answers a
      # click with nothing at all is the failure mode ticket #17 already
      # refused for a dangling `[[wikilink]]`, and a `javascript:` link
      # in a body is the same shape. The hand does not come up over one,
      # so the refusal is visible before the click rather than silent
      # after it.
      #
      # Hand-parsed rather than `URI.parse`d, and that is deliberate:
      # `URI.parse` is a *parser*, not a validator -- it accepts
      # `javascript:alert(1)` happily (scheme `javascript`, opaque
      # remainder) and it accepts a good deal that no scheme grammar
      # does. What is wanted here is the narrowest possible question,
      # asked directly:
      #
      #   - the target begins with `http://` or `https://`, matched
      #     case-insensitively because a scheme is (RFC 3986 §3.1) and
      #     `HTTPS://EXAMPLE.COM` is a URL a person can legitimately
      #     paste;
      #   - `://` is *required*, not just `http:` -- both of these
      #     schemes are hierarchical and a `http:foo` with no authority
      #     is not something to pass on;
      #   - there is a host after it, so `https://` alone is refused;
      #   - and there is no whitespace or control character anywhere in
      #     it. That last one is the argument-injection guard: `xdg-open`
      #     is spawned with an argument *vector* and never a shell, so a
      #     space cannot split an argument here -- but the handler
      #     downstream is somebody else's shell script, and a URL with a
      #     newline in it is not a URL a browser would have produced.
      def self.openable_url?(target : String) : Bool
        return false if target.empty?
        scheme_end = target.index("://")
        return false unless scheme_end
        return false unless URL_SCHEMES.includes?(target[0, scheme_end].downcase)
        return false if target.size <= scheme_end + 3
        target.each_char do |c|
          return false if c.ascii_whitespace? || c.ascii_control?
        end
        true
      end

      # Opens `target` with the desktop's handler if -- and only if -- it
      # is an `http`/`https` URL. Says whether it did.
      #
      # The allowlist is enforced *here*, inside the one method the URL
      # path goes through, rather than at each call site. A guard a
      # caller has to remember is a guard the next call site forgets, and
      # this is the boundary where forgetting it means a note body
      # choosing what the OS executes.
      #
      # The `false` return is not decoration: `App#follow_body_link_at?`
      # falls through to the ordinary click on it, so a click on a
      # `javascript:` link puts the caret in the text -- the same thing
      # a click on a dangling `[[wikilink]]` does, and for the same
      # reason (what the user can actually do about a link that goes
      # nowhere is edit it).
      def self.open_url(target : String) : Bool
        unless openable_url?(target)
          # stderr, not silence: a refusal a user cannot see is
          # indistinguishable from burl being broken, and there is
          # nowhere on a body pane to put a message. The pointer already
          # said so before the click (see `#openable_url?`); this is for
          # whoever asks why.
          STDERR.puts "burl: refusing to open #{target.inspect} " \
                      "(only #{URL_SCHEMES.join('/')} URLs are opened)"
          return false
        end
        launch(target)
      end

      # Opens a path on the local filesystem with the desktop's handler.
      #
      # The attachment path (`App#open_attachment`), and deliberately
      # *not* allowlisted: this is a file burl itself just wrote to a
      # temp directory, or one the user picked in burl's own file
      # browser. The string does not come from a note body, which is the
      # whole thing `#open_url`'s allowlist exists to distrust.
      def self.open_path(path : String) : Bool
        launch(path)
      end

      # The one spawn. Every path above funnels through it, so "how many
      # places in burl can start a process" has the answer one, and
      # `.launcher=` only has to be honoured once.
      #
      # The rescue is for the one failure that is not the child's: the
      # opener not being installed at all raises here rather than exiting
      # nonzero over there. It reports and returns false -- a missing
      # desktop utility is not a reason to take down an editor with an
      # unsaved note in it.
      private def self.launch(target : String) : Bool
        start(OPEN_COMMAND, [target])
        true
      rescue ex
        STDERR.puts "burl: could not run #{OPEN_COMMAND} for #{target}: #{ex.message}"
        false
      end

      # ## Where burl's per-user files live
      #
      # `Burl::Paths`, forwarded (#94). These three are the other half of
      # the seam this module's header argues for -- and they are
      # **forwarders, not a second opinion**: each is one call, so a
      # future edit here that disagreed with the backend would have to be
      # a deliberate act rather than a drift.
      #
      # The decision itself is in `backend/` because it cannot be here.
      # `ui/` depends on `burl-backend` and not the reverse, so a
      # `config_dir` defined in this module could never have served
      # `Burl::DeviceId.path`, `Burl::Serve::HostKey.path`,
      # `Burl::Serve::KnownHosts.path` or `Burl::Database.lock_dir` --
      # four of the eight call sites #94 covers, one of them named in the
      # ticket's own body. `Burl::Paths` carries the `XDG_*`-first rule
      # and the reason it is a correctness rule rather than a
      # convention; read it there before adding a platform branch
      # anywhere.
      def self.config_dir : String
        Burl::Paths.config_dir
      end

      def self.state_dir : String
        Burl::Paths.state_dir
      end
    end
  end
end
