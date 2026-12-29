require "raylib-cr/raygui"
require "./app"
require "./footer"
require "./refusal_words"

module Burl
  module UI
    # Pulling a snapshot from a host: the state and the verbs behind the
    # Serve panel's Pull button (#434, #323
    # phase 2).
    #
    # ## The door it does not open
    #
    # **No `require "burl-backend/burl/serve"` here, deliberately.**
    # `app_serve.cr` opens that door and `ui/spec/serve_require_spec.cr`
    # asserts it is the only file under `ui/src` that does -- the
    # guarantee that replaced "the serve tree is not linked at all" when
    # #394 linked it. A require here would be a second opener, and the
    # spec would fail, correctly: it is checking that a door opens
    # because somebody decided to open it. This file *uses* what that
    # one opened, which is not the same act, and the constant resolves
    # because requires are global to the binary rather than to the file.
    #
    # ## One panel, since Paul asked for it in those words
    #
    # This began as its own `Mode::Pull` with its own File-menu row.
    # Paul's sentence was *"pull should be inside the serve"*, and then
    # *"when I serve that modal provides a start or pull button"* -- so
    # the panel is `Mode::Serve`'s, with **both actions labelled and
    # visible at once**. Never one button whose meaning depends on
    # whether a field has text: that is #403's shape, a control that
    # lies about which state you are in, and it cost a golden re-record
    # this afternoon.
    #
    # Serving and pulling **at the same time is a real state**, not an
    # error -- the host is a `spawn`ed fiber and a fetch is another --
    # so the panel lets both be true rather than implying a mode. What
    # is left here is the state machine and the section drawers; the
    # panel that arranges them is `app_serve.cr`, because a surface a
    # person sees as one thing should be laid out in one place.
    #
    # ## Three steps, and the first one moves no bytes
    #
    # `burl-backend pull` established the order and ADR-0034 SS5 the
    # reason: ask `/roots` first, because a fetch that was never going to
    # be drainable is tens of megabytes nobody needed. So:
    #
    # 1. **Check** -- `/roots`, then `Import.shared_base`, which raises
    #    `Refused` when the two files share no history. The panel says
    #    which base a merge would use, before anything is transferred.
    # 2. **Fetch** -- to a named path shown *before* the button, with the
    #    footer counting bytes.
    # 3. **Preview** -- straight into `Mode::MergePreview`, which is
    #    #434a's panel and knows nothing about the network. The drain is
    #    still a decision made at this screen, which is ADR-0034 SS11 and
    #    #149 both: there is no network verb that applies.
    #
    # ## Why the fetch is on a fiber, and why the progress hook yields
    #
    # `Serve::Client.fetch` streams to completion. Called from the frame
    # loop it would freeze the window for the length of a 63 MB
    # transfer, so it is `spawn`ed -- and `ui.cr`'s frame loop has a
    # `Fiber.yield` whose comment anticipates exactly this ("a `spawn`
    # added here later for an unrelated reason should not have to
    # remember to also add this line").
    #
    # That gives the fetch a turn per frame. The opposite hazard is the
    # one that needs handling here: a fiber runs until it *blocks*, and
    # on a fast link the socket usually has more bytes ready, so the
    # fetch could hold the scheduler for a long stretch and stall the
    # window it is supposed to be drawing progress into. The progress
    # callback is called once per buffer, which makes it the natural
    # yield point -- so this one records the count **and yields**. The
    # hook earns its keep twice: it is how the footer knows, and it is
    # how the frame gets back.
    class App
      # 440, matching `SERVE_PANEL_MAX_W` rather than the preview's 520,
      # and found by driving the real binary rather than by the golden.
      #
      # At 520 the panel spans x 340..860 in an 800x450 window (the
      # render suite's geometry, and burl's own default until #461), and
      # the CONTEXT column starts at 830 -- so it overlapped, and the
      # column's text drew *over* the panel, because the panes are drawn
      # after the overlays. The `pull-panel-open` golden could not show
      # it: that scenario asks for 1000x700 (the two-pane ink-ratio
      # floor, #241), where 520 centred stops at 760 and never reaches
      # the column. The serve panel has never hit this because 440 is
      # narrow enough, which is the width this now borrows.
      #
      # The draw order is the deeper answer and is deliberately not
      # changed here: an overlay drawn under a pane is #265's class
      # (overlays overhanging the footer) and wants one decision across
      # every panel rather than a fourth surface quietly working around
      # it.
      PULL_PANEL_PAD      = 10
      PULL_LINE_H         = 18
      PULL_FIELD_H        = 24
      PULL_BUTTON_H       = 28
      PULL_ERROR          = Raylib::RED
      PULL_TEXT_MAX_LINES = 2
      # The limit for Pull's red line and for what Pair says: a sentence that
      # says what to do next is as long as two names make it.
      PULL_REFUSAL_MAX_LINES = 6
      # The host line's limit, the one Send's has. "host", the fingerprint
      # and the verdict take three lines at most, so the verdict is never
      # the part cut off.
      PULL_HOST_MAX_LINES = 6
      # Where a pulled snapshot lands, beside the notebook.
      #
      # A directory rather than a sibling file, and named per host and
      # timestamp rather than reused: `Serve::Client.fetch` refuses an
      # existing destination (`refuse_existing!`), so a reused name makes
      # the second pull fail on housekeeping rather than on anything
      # real. Unique names also mean a person can find and delete what
      # accumulated without guessing which of two files is which.
      #
      # Shown in the panel **before** the fetch starts rather than
      # reported after it -- say where the bytes are going before the
      # button, which is what #433 is asking for across every other
      # surface that writes a file.
      PULL_DIR = ".pulls"

      # Which of the three steps the panel is on. A string rather than an
      # enum for the reason the manifest reads it: it is drawn, it is
      # asserted by a render rule, and an enum would be spelled one way
      # here and another way there.
      @pull_stage : String = "ask"
      # `RaylibWidgets::LineEdit`, not `Raygui.text_box`, and this is not
      # a preference. `app_text_field.cr`'s header: raygui reads the
      # keyboard *inside its own draw call*, and every step of a
      # `BURL_UI_SCRIPT` scenario runs before the first frame -- so a
      # raygui field is invisible to the render harness by construction,
      # which #166 found the hard way. Typing routes through
      # `App#type_char`, and `#focused_field` gains one arm.
      #
      # Two fields is the first time that router has had to choose
      # *within* a mode. `@pull_focus` is that choice and Tab moves it,
      # because a host is an address and a code and neither is guessable
      # from the other.
      @pull_url_field = RaylibWidgets::LineEdit.new
      @pull_code_field = RaylibWidgets::LineEdit.new
      @pull_focus : String = "url"
      @pull_error : String? = nil
      # What `#pull_check!` learned: the base a drain would use, and how
      # many roots the two files share. Nil until asked.
      @pull_base : String? = nil
      @pull_shared : Int32 = 0
      # The host's identity, kept from step one so step two fetches
      # against the same key rather than re-authenticating and
      # re-pinning. `@pull_verdict` is the sentence the panel draws.
      @pull_identity : Burl::Serve::Client::Identity? = nil
      @pull_fingerprint : String? = nil
      @pull_verdict : String? = nil
      # What `#pull_check!` was answering about, so an edit to either
      # field can retire an answer that no longer describes it.
      @pull_checked_url : String = ""
      @pull_checked_code : String = ""
      # The notebook the check was about: a check made in another one is
      # retired, not fetched against (burl-support F1 on lane-sendui).
      @pull_checked_db : String = ""
      # The fetch in flight: where it is going, how far it has got, and
      # how big the host said it would be. `@pull_done` is the fiber's
      # only way to speak to the frame loop -- set last, after the file
      # is whole, so a frame that sees it can trust everything above it.
      @pull_destination : String? = nil
      # The machine the fetched file came from, as a carried shortcut names
      # it (ADR-0055 ruling 3): the listed row's name, else the address's
      # host. Set when the fetch starts, read when the preview opens.
      @pull_origin : String? = nil

      # The new-key line of a link pull, which goes from the fetch to the
      # preview with no step between where a person could read it.
      @pull_met : String? = nil
      @pull_bytes : Int64 = 0
      @pull_total : Int64? = nil
      @pull_done : Bool = false
      @pull_failed : String? = nil
      # A pull by diff (plan 247 slice B, Diff sync review item 6): the
      # roots the host listed at the check, which say what to ask for, and
      # whether the payload is in and home's copy is being rebuilt here.
      # The panel then reads "<size> received; rebuilding the copy here".
      @pull_roots : Burl::Serve::Client::Roots? = nil
      @pull_rebuilding : Bool = false

      # ## An import link, delivered from outside (#520 S2)
      #
      # The serve page's "Import into my burl" becomes
      # `burl://import/<host>:<port>/<token>`, which `ui.cr` hands to the
      # most recently opened burl as `import <url>`. It lands here: the
      # panel opens straight into its fetching stage, and when the fetch
      # is whole the existing "Import from a copy" preview opens -- the
      # same `#preview_copy!` a typed pull reaches, so the link can only
      # ever ASK (#149). Nothing here applies anything.
      #
      # The link replaces the address field and the code: the address is
      # the link's, and its token is the credential. Host identity is
      # checked and pinned exactly as for a typed pull -- the token admits
      # `GET /host` unspent (Paul's fork B) -- and the one `GET /burl`
      # spends it (his ruling that the FETCH spends it).
      @pull_via_link : Bool = false
      @pull_link_address : String = ""

      # The refusals a link can meet, in Paul's approved words (2026-09-23;
      # the expired one 2026-09-25, when unspent links got a lifetime).
      # Constants because `ui.cr` prints the first two on stderr when no
      # burl is running to show them.
      PULL_SAME_MACHINE    = "this link names this machine; a notebook is never imported into itself"
      PULL_UNREADABLE_LINK = "this is not a burl link this version can read"
      PULL_LINK_SPENT      = "this link has been used; ask the serve page for a new one"
      PULL_LINK_EXPIRED    = "this link has expired; ask the serve page for a new one"

      # Open the panel onto `url` and start its pull. Every refusal lands
      # in the panel's error line, where a person clicking a link in a
      # browser will actually see it.
      def start_link_pull!(url : String) : Nil
        # Through the "serve" action rather than by assigning `@mode`
        # here: that action is what opening this panel means, and
        # `@mode`'s writers are a counted population (nix/arch's
        # app-state rule), not something a new file adds to quietly.
        @actions["serve"].call
        @pull_error = nil
        @pull_failed = nil
        @pull_via_link = true
        @pull_origin = nil
        @pull_met = nil
        @pull_identity = nil
        @pull_fingerprint = nil
        @pull_url_field.clear
        @pull_code_field.clear
        @pull_stage = "ask"

        source = BurlUrl.import_source(url)
        unless source
          @pull_error = PULL_UNREADABLE_LINK
          return
        end
        host = source.host
        port = source.port || Burl::Serve::Host::DEFAULT_PORT
        @pull_link_address = "#{host}:#{port}"
        # Ruling 3, both halves: the literal spellings the URL alone can
        # answer, and any other name for this machine.
        if BurlUrl::SELF_HOSTS.includes?(host) || LocalAddress.this_machine?(host)
          @pull_error = PULL_SAME_MACHINE
          return
        end

        # An IPv6 literal needs its brackets back in a URL; `BurlUrl`
        # keeps them when the link carried a port and cannot have them
        # when it did not.
        url_host = host.includes?(':') && !host.starts_with?('[') ? "[#{host}]" : host
        base = "http://#{url_host}:#{port}"
        bearer = Burl::Serve::Client::Bearer.from_link(source.token)
        destination = pull_destination_for(base)
        @pull_destination = destination
        @pull_bytes = 0
        @pull_total = nil
        @pull_done = false
        @pull_stage = "fetching"
        Dir.mkdir_p(File.dirname(destination))
        link_pull!(base, bearer, destination)
      end

      # The link's own fetch, on a fiber: who answers, then the file.
      private def link_pull!(base : String, bearer : Burl::Serve::Client::Bearer, destination : String) : Nil
        spawn do
          begin
            identity, verdict = Burl::Serve::Client.authenticate(base, bearer)
            @pull_identity = identity
            @pull_fingerprint = identity.shown_fingerprint
            @pull_verdict = pull_verdict_label(verdict, identity, base)
            @pull_met = pull_new_key_line(verdict, identity, base)
            budget = Burl::YieldBudget.new
            Burl::Serve::Client.fetch(base, bearer, destination,
              identity: identity,
              progress: ->(so_far : Int64, total : Int64?) do
                @pull_bytes = so_far
                @pull_total = total
                budget.tick
                nil
              end)
            Burl::Serve::RecentHosts.record!(base)
          rescue ex : Burl::Serve::Client::Refused
            # By status, not sentence: 401 is a spent (or foreign) link,
            # 410 one past `ImportToken::UNSPENT_LIFETIME`.
            @pull_failed = case ex.status
                           when 401 then PULL_LINK_SPENT
                           when 410 then PULL_LINK_EXPIRED
                           else          refusal_line(base, ex, RefusalWords::PULL)
                           end
          rescue ex
            @pull_failed = error_line(base, ex, "Pull")
          ensure
            @pull_done = true
          end
        end
      end

      # A link pull draws its link where the fields are. Typing means the
      # person has moved on to a typed pull, so the fields come back
      # rather than taking keystrokes invisibly. Called by the panel's
      # key handling (`app_serve.cr`) after it has fed the fields.
      private def leave_link_pull_if_typed! : Nil
        return unless @pull_via_link
        return if @pull_url_field.text.empty? && @pull_code_field.text.empty?
        @pull_via_link = false
      end

      # The address in the field as Pull, Send and Pair ask it: `http://` in
      # front of one typed without a scheme, as the phone's app reads it.
      private def pull_address : String
        typed = @pull_url_field.text.strip
        typed.empty? || typed.includes?("://") ? typed : "http://#{typed}"
      end

      # An address chosen from the Serve panel's list replaces whatever was
      # typed, and leaves a link pull the way typing does (plan 411, D1-2).
      def fill_pull_address!(url : String) : Nil
        @pull_via_link = false
        @pull_url_field.set(url)
      end

      # Holds the fetching stage at a count, with no transfer behind it: the
      # `pull-pin-fetching:` script step, for frame 07's golden, which no
      # scenario could otherwise reach without a host (plan 411, D1-2).
      def pin_pull_fetching!(bytes : Int64, total : Int64?) : Nil
        @pull_destination = pull_destination_for(pull_address)
        @pull_stage = "fetching"
        @pull_bytes = bytes
        @pull_total = total
        @pull_done = false
        @pull_rebuilding = false
      end

      # The same, held at a diff pull's second state: `bytes` received and
      # home's copy being rebuilt here (Diff sync review item 6, frame
      # pull-diff-rebuilding.svg on plan 247). The `pull-pin-rebuilding:`
      # script step.
      def pin_pull_rebuilding!(bytes : Int64) : Nil
        pin_pull_fetching!(bytes, bytes)
        @pull_rebuilding = true
      end

      # A fetch that has finished, with `path` on disk as what it fetched,
      # so the next frame hands it to the preview (`#pull_handoff?`). The
      # `pull-pin-fetched:` script step (plan 2542, REBUILDWAY).
      def pin_pull_fetched!(path : String) : Nil
        @pull_destination = path
        @pull_stage = "fetching"
        @pull_done = true
        @pull_failed = nil
        @pull_via_link = false
      end

      # How the pin went, or, at a host that matched its pin and showed a
      # new key it was not known by, the new-key line.
      private def pull_verdict_label(verdict : Burl::Serve::KnownHosts::Verdict, identity : Burl::Serve::Client::Identity? = nil,
                                     url : String = "") : String
        if identity && (line = pull_new_key_line(verdict, identity, url))
          return line
        end
        case verdict
        in Burl::Serve::KnownHosts::Verdict::Matched    then "pinned"
        in Burl::Serve::KnownHosts::Verdict::Pinned     then "new; pinned now"
        in Burl::Serve::KnownHosts::Verdict::Unpinnable then "not pinned: that address names no host"
        in Burl::Serve::KnownHosts::Verdict::Unpinned   then "not pinned: a web server answers there"
        end
      end

      # The new-key line, or nil when the host was known by that key or met
      # for the first time.
      private def pull_new_key_line(verdict : Burl::Serve::KnownHosts::Verdict, identity : Burl::Serve::Client::Identity,
                                    url : String) : String?
        return nil unless verdict.matched? && (identity.meeting.try(&.learned?) || identity.meeting.try(&.moved?))
        Burl::Serve::Client.new_key_line(identity.name || Burl::Serve::KnownHosts.host_of(url) || url)
      end

      # The panel back at its first step, for the get a link started
      # (`app_get_notebook.cr`).
      private def pull_asks_again! : Nil
        @pull_stage = "ask"
      end

      # Clears Pull's answer and its refusal. Send's check calls it, so only
      # one of Fetch and Send now is ever live (`app_send.cr`).
      def retire_pull_check! : Nil
        return if @pull_stage == "fetching"
        @pull_stage = "ask"
        @pull_error = nil
        @pull_base = nil
        @pull_shared = 0
        @pull_destination = nil
      end

      def pull_check! : Nil
        return if transfer_running?
        retire_send_check!
        @pull_via_link = false
        @pull_error = nil
        url = pull_address
        # The code typed, or this machine's signature for a host it paired
        # with (plan 411, SLICE ID1-PAIR).
        code = serve_credential(url, @pull_code_field.text.strip)
        if url.empty? || code.nil?
          @pull_error = "a host address and a code are both required"
          return
        end
        begin
          # **Authenticate before asking anything**, which is what
          # `burl-backend pull` does through `#host_identity` and is not
          # optional politeness: `Serve::Client.authenticate` is what
          # pins the host's key in `KnownHosts` on first sight and
          # verifies it on every sight after (ADR-0034). Passing no
          # identity would compile, work, and quietly give this surface
          # a weaker guarantee than the CLI it is modelled on -- so the
          # verdict is kept and drawn rather than discarded, because
          # "new; pinned" and "pinned" are the two states trust-on-first-
          # use exists to let a person tell apart.
          identity, verdict = Burl::Serve::Client.authenticate(url, code, expect: disc_pull_fingerprint, roots: pair_line_roots(url, code),
            notebook_hint: link_pull_hint_for(url))
          @pull_identity = identity
          @pull_fingerprint = identity.shown_fingerprint
          @pull_verdict = pull_verdict_label(verdict, identity, url)
          if destination = get_destination_for(url)
            @pull_checked_url = @pull_url_field.text
            @pull_checked_code = @pull_code_field.text
            @pull_checked_db = @db.path
            @pull_destination = destination
            # The open notebook's own, asked about before any of it comes.
            return @pull_stage = "second" if get_same_as_open?(identity)
            @pull_stage = "related"
            return pull_fetch!
          end
          answer = Burl::Serve::Client.roots(url, code, identity)
          @pull_roots = answer
          @pull_shared = answer.shared_with(@db.merkle.roots.map(&.hash)).size
          @pull_base = Burl::Import.shared_base(@db, answer.roots.map(&.hash))
          @pull_checked_url = @pull_url_field.text
          @pull_checked_code = @pull_code_field.text
          @pull_checked_db = @db.path
          @pull_destination = pull_destination_for(url)
          @pull_stage = "related"
        rescue ex : Burl::Serve::Client::Refused
          @pull_error = paired_refusal(transfer_from(url), code, ex, "Pull") || refusal_line(url, ex, RefusalWords::PULL)
        rescue ex : Burl::Import::Refused
          unrelated = ex.message.try(&.starts_with?("no shared root"))
          @pull_error = unrelated ? GET_PULL_UNRELATED : error_line(url, ex, "Pull")
        rescue ex
          # `Import::Refused`'s "no shared root: ..." is written for a
          # terminal and is the sentence a person needs here too, so it is
          # shown as it is (`ErrorWords`).
          @pull_error = error_line(url, ex, "Pull")
          @pull_error = disc_other_host_text("Nothing was fetched.") || @pull_error if ex.is_a?(Burl::Serve::Client::OtherHost)
        end
      end

      # What stopped a sync before this computer had their changes
      # (`#show_sync_cause!`), in the place of a Pull's own.
      def show_pull_error!(cause : String) : Nil
        @pull_error = cause
      end

      # `pull-pin-older:<computer>`: Pull's stop at a computer met for the
      # first time by code that offers no new key (frame F1), in the words
      # a real one gets.
      def pin_pull_older!(computer : String) : Nil
        @pull_error = Burl::Serve::Client::OlderHome.new(computer).message
      end

      # The fingerprints `pull-pin-related` shows. "host" and the first
      # share a line at the panel's width; the second is wider than most
      # and takes a line to itself.
      PULL_PIN_KEY  = "v2:q2Vb3sX0nYk8cF1mR7tLwZp4hJ6dUe9AiGoK5vNs2Hc"
      PULL_PIN_WIDE = "v2:NegEOwPkbBz3CmMAewHznHqmK1Mq0w7gFbdMFpByIfM"

      # `pull-pin-related:<met|first|wide>`: Pull's answer from a computer
      # that offers a new key, with no computer behind it (plan 2622,
      # HK6d, frame F6c). `met` was pinned before, `first` is pinned now,
      # and `wide` was pinned before and has the wider fingerprint.
      def pin_pull_related!(which : String) : Nil
        retire_send_check!
        @pull_via_link = false
        @pull_error = nil
        @pull_fingerprint = which == "wide" ? PULL_PIN_WIDE : PULL_PIN_KEY
        @pull_verdict = pull_verdict_label(
          which == "first" ? Burl::Serve::KnownHosts::Verdict::Pinned : Burl::Serve::KnownHosts::Verdict::Matched)
        @pull_shared = 1
        @pull_base = "9f3c1a7be20d44"
        @pull_checked_url = @pull_url_field.text
        @pull_checked_code = @pull_code_field.text
        @pull_checked_db = @db.path
        @pull_destination = pull_destination_for(pull_address)
        @pull_stage = "related"
      end

      # Step two: fetch, on a fiber, with the footer counting.
      def pull_fetch! : Nil
        return unless @pull_stage == "related"
        # A script's action can arrive in the frame the notebook changed,
        # before `#update_serve` retires the check.
        return retire_pull_check! unless @db.path == @pull_checked_db
        url = pull_address
        code = serve_credential(url, @pull_code_field.text.strip) || return retire_pull_check!
        # Chosen at *check* time and reused here, not recomputed: the
        # panel drew this path before the button, and recomputing would
        # let the fetch go somewhere other than where the person was
        # told it would.
        destination = @pull_destination
        return unless destination
        # The listed row's name, when the address came from a click on one,
        # so the list shows this host by that name next time. Taken now,
        # from the frame's own fiber: the listing is not the fetch's to read.
        name = disc_pull_name
        from = transfer_from(url)
        @pull_origin = name || pull_host_of(url)
        @pull_met = nil
        @pull_bytes = 0
        @pull_total = nil
        @pull_done = false
        @pull_failed = nil
        @pull_rebuilding = false
        @pull_stage = "fetching"
        hint = link_pull_hint_for(url)
        opens = get_link_for(url)
        @get_opens = opens
        getting = !get_destination_for(url).nil?
        computer = @get_asked.try(&.[2]) || @pull_origin || url
        @get_landing = getting ? {computer, url, !code.is_a?(Burl::Serve::Client::Signed)} : nil

        Dir.mkdir_p(File.dirname(destination))
        spawn do
          begin
            budget = Burl::YieldBudget.new
            counted = ->(so_far : Int64, total : Int64?) do
              @pull_bytes = so_far
              @pull_total = total
              # See the header: the hook is the yield point as well as
              # the counter, or a fast link starves the frame loop the
              # progress is being drawn into. Once per budget, not per
              # chunk (SENDSPEED, `Burl::YieldBudget`).
              budget.tick
              nil
            end
            # Whole for a linked notebook: a diff rebuilds the copy on this
            # window's notebook, and its id would be this window's.
            if hint || getting || !pull_by_diff?(url, code, destination, counted)
              Burl::Serve::Client.fetch(url, code, destination,
                identity: @pull_identity, progress: counted)
            end
            App.hold_to_hint!(destination, hint)
            # What the Serve panel's list tries by address next time,
            # which is how it finds this host over a VPN (plan 411 D1-1).
            Burl::Serve::RecentHosts.record!(url, name)
            # A signed fetch that completed: green for that host key here.
            note_signed_sync!(code, from)
          rescue ex : Burl::Serve::Client::Refused
            # The host's own sentence, as the link pull shows it: a 409
            # says the notebook was replaced on disk and where to reopen it.
            @pull_failed = paired_refusal(from, code, ex, "Pull") || refusal_line(url, ex, RefusalWords::PULL)
          rescue ex : Burl::Serve::Client::OtherNotebook
            @pull_failed = ex.message
          rescue ex
            @pull_failed = error_line(url, ex, "Pull")
          ensure
            # A get keeps no part of a notebook it did not finish.
            Burl::Serve::Client.discard_partial(destination) if getting && @pull_failed
            # Last, so a frame that sees this can trust everything above
            # it -- including a `@pull_failed` set on the way through.
            @pull_done = true
          end
        end
      end

      # A pull by diff, on the fetch's fiber (plan 247 slice B; Diff sync
      # review item 6, answered (a)): the host sends only what this notebook
      # lacks, counted by `counted`, and home's copy is then rebuilt at
      # `destination` from that and this notebook, so the merge preview
      # reads it as it reads a whole snapshot. False, with nothing written,
      # when the host has no such route or does not serve this notebook, a whole download is parked at
      # `destination`, or the host failed to send an attachment its tree
      # named even after planning again (`Serve::Client.pull_by_diff`); the
      # caller then fetches the snapshot as before.
      #
      # The rebuild holds this thread for its whole length, 7.5 s and 10.4 s
      # on a copy of burl.burl (measured 2026-11-28). The yield before it
      # lets one frame draw "rebuilding the copy here" first, so that is
      # what stays on screen meanwhile.
      private def pull_by_diff?(url : String, code : Burl::Serve::Client::Credential,
                                destination : String, counted : Proc(Int64, Int64?, Nil)) : Bool
        roots = @pull_roots || return false
        return false if File.exists?(destination) || Burl::Serve::Client.parked(destination)
        rebuilding = ->(received : Int64) do
          @pull_bytes = received
          @pull_total = received
          @pull_rebuilding = true
          Fiber.yield
          nil
        end
        got = Burl::Serve::Client.pull_by_diff(@db, url, code, @pull_identity, roots, destination,
          progress: counted, rebuilding: rebuilding) || return false
        return true if got.size
        # The whole snapshot follows, with its own progress.
        @pull_rebuilding = false
        false
      end

      # `.pulls/<host>.burl` beside the notebook, or `<host>-2.burl`,
      # `-3` and so on when earlier pulls are still there.
      #
      # **A counter rather than a timestamp, and that is a decision the
      # render harness forced.** The first draft was
      # `<host>-20260907-192312.burl`, which is unique by construction
      # and is what a script would pick. It is also drawn in the panel
      # before the button (#433: say where the bytes are going), so it
      # would have made this panel's golden unreproducible for exactly
      # the reason `import-preview-open`'s base line did -- a wall clock
      # in drawn text is a golden that cannot be stable, and #449 is the
      # ticket for the missing override.
      #
      # Having been caught by that once already this afternoon, the
      # answer here is to not need it: a counter is deterministic given
      # the directory, so a scenario starting from an empty `.pulls/`
      # always draws the same name. It is also the better name to read --
      # `laptop.burl` and `laptop-2.burl` say which host and how many
      # times, where a timestamp says neither at a glance.
      #
      # Uniqueness is still what `Serve::Client.fetch`'s
      # `refuse_existing!` needs, and a file appearing between this
      # choice and the fetch is caught there rather than raced over
      # here.
      # The host part of a pull address, typed with or without its scheme
      # and port: `http://laptop:7777` and `laptop:7777` are both `laptop`.
      private def pull_host_of(url : String) : String?
        rest = url.sub(%r{^https?://}, "").sub(%r{/.*}, "")
        host = rest.starts_with?('[') ? rest[1...(rest.index(']') || rest.size)] : rest.split(':').first
        host.presence
      end

      private def pull_destination_for(url : String) : String
        host = url.scrub.sub(%r{^https?://}, "").gsub(/[^A-Za-z0-9._-]/, "-")
        host = host[0, 40] if host.size > 40
        host = "host" if host.empty?
        dir = File.join(File.dirname(@db.path), PULL_DIR)
        candidate = File.join(dir, "#{host}.burl")
        n = 2
        while File.exists?(candidate)
          candidate = File.join(dir, "#{host}-#{n}.burl")
          n += 1
        end
        candidate
      end

      private def draw_pull_ask(left : Int32, row : Int32, text_w : Int32) : Int32
        @pull_host_drawn.clear
        @pull_focused_field_y = nil
        @pull_url_label_y = nil
        web_server_undrawn!
        @pull_url_rect = nil
        @pull_code_rect = nil
        @get_address_rect = nil
        return draw_pull_link(left, row, text_w) if @pull_via_link
        # A label per field rather than one caption over both. The first
        # golden had "Address of the host, and the code it is showing:"
        # above a wide box and a narrow one, and nothing said which was
        # which -- width implies it and implication is not a label. A
        # code typed into the address field is the mistake this costs,
        # and it is one a person would blame on the code.
        @pull_url_label_y = row
        draw_text("Address of the host", left, row, MENU_FONT_SIZE, Palette.muted)
        draw_get_address(left, row, text_w)
        row += PULL_LINE_H
        # No field shows the keyboard while a send runs: the fields take no
        # keys then, and send-sending draws both unfocused.
        draw_pull_field(@pull_url_field, left, row, text_w, @pull_focus == "url" && @send_stage != "sending")
        @pull_url_rect = {left, row, text_w, PULL_FIELD_H}
        row += PULL_FIELD_H + 6
        draw_text("Code it is showing", left, row, MENU_FONT_SIZE, Palette.muted)
        row += PULL_LINE_H
        draw_pull_field(@pull_code_field, left, row, 120, @pull_focus == "code" && @send_stage != "sending")
        @pull_code_rect = {left, row, 120, PULL_FIELD_H}
        row = draw_get_unmet(left, row + PULL_FIELD_H + 4, text_w)
        row = draw_web_server_warning(left, row, text_w)
        under = serve_no_code_line.try { |line| Footer.truncate(line, text_w) { |s| measure_text(s, MENU_FONT_SIZE) } }
        draw_text(under || "Tab moves between them", left, row, MENU_FONT_SIZE, Palette.muted)
        row + PULL_LINE_H
      end

      # Beside the label, once the field holds an address no row names.
      private def draw_get_address(left : Int32, row : Int32, text_w : Int32) : Nil
        return unless get_address_offered? && get_destination_for(pull_address).nil?
        w = measure_text(GET_ADDRESS_LABEL, MENU_FONT_SIZE)
        return if w + measure_text("Address of the host", MENU_FONT_SIZE) + 8 > text_w
        x = left + text_w - w
        draw_text(GET_ADDRESS_LABEL, x, row, MENU_FONT_SIZE, Palette.link)
        record_in_serve_band("panel.serve.get_address", x, row, w)
        @get_address_rect = {x, row - 2, w, MENU_FONT_SIZE + 4}
      end

      # Under the code field, so it is in view with the field (`GET_UNMET`).
      private def draw_get_unmet(left : Int32, row : Int32, text_w : Int32) : Int32
        @get_unmet_bottom = nil
        return row unless line = unmet_line
        Footer.wrap(line, text_w, PULL_REFUSAL_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |chunk|
          draw_text(chunk, left, row, MENU_FONT_SIZE, Palette.remark)
          record_in_serve_band("panel.serve.get_unmet", left, row, measure_text(chunk, MENU_FONT_SIZE))
          row += PULL_LINE_H
        end
        @get_unmet_bottom = row
        row
      end

      @get_unmet_bottom : Int32? = nil

      # What stands where the fields do while a link is being pulled
      # (#520 S2, frame (1) as Paul approved it): where it came from, the
      # address it named, and -- once `/host` has answered -- which host
      # that is and whether it was already pinned. The fetching stage's
      # own "N of M" and "into ..." lines follow underneath, unchanged.
      private def draw_pull_link(left : Int32, row : Int32, text_w : Int32) : Int32
        draw_text("Importing from an import link", left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        unless @pull_link_address.empty?
          draw_text(@pull_link_address, left, row, MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        if fingerprint = @pull_fingerprint
          row = draw_pull_host(fingerprint, left, row, text_w)
        end
        row
      end

      # Where the focused field was drawn this frame, for the Serve
      # panel's Tab reveal (`app_serve.cr`, which only reads it). Reset
      # by `#draw_pull_ask`, so it is nil on a frame that drew no field.
      @pull_focused_field_y : Int32? = nil

      # Where "Address of the host" was drawn this frame, for a row click's
      # reveal, which shows the address with the code (`app_serve.cr`).
      @pull_url_label_y : Int32? = nil

      # Where the address and code fields were drawn this frame, for a
      # click's hit test (`#serve_field_click_at?`), as the Tracing panel
      # keeps its two. Reset by `#draw_pull_ask`, so a frame that drew no
      # field leaves nothing to click.
      @pull_url_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      @pull_code_rect : Tuple(Int32, Int32, Int32, Int32)? = nil

      # `#draw_theme_hex_field`'s shape, plus a focus outline, because
      # this is the first panel with two fields and "which one has the
      # keyboard" is otherwise invisible.
      private def draw_pull_field(field : RaylibWidgets::LineEdit,
                                  x : Int32, y : Int32, w : Int32,
                                  focused : Bool) : Nil
        @pull_focused_field_y = y if focused
        Raylib.draw_rectangle(x, y, w, PULL_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(x, y, w, PULL_FIELD_H, focused ? Palette.text : find_border_color)
        record_in_serve_band("panel.serve.field", x, y, w, PULL_FIELD_H)
        text_y = y + (PULL_FIELD_H - MENU_FONT_SIZE) // 2
        # Only the field with the keyboard draws a caret or a selection, as
        # the Tracing panel's two fields do: editing marks in both say
        # typing goes into both, and the outlines alone are two close greys
        # (plan 285 backlog, W7).
        # The text is recorded too, so a field that lost its text along with
        # its caret fails a rule rather than only a golden.
        # Both draw only the part of the text in view, inside the four-pixel
        # inset on each side, so a long address scrolls rather than drawing
        # past the box (plan 285 backlog).
        text_w = w - 8
        shown = line_edit_shown(field, text_w, MENU_FONT_SIZE)
        record_in_serve_band("panel.serve.field_text", x + 4, text_y, measure_text(shown, MENU_FONT_SIZE))
        unless focused
          draw_text(shown, x + 4, text_y, MENU_FONT_SIZE, Chrome.ink)
          return
        end
        draw_line_edit(field, x + 4, text_y, MENU_FONT_SIZE, width: text_w)
        record_pull_caret(field, x + 4, text_y)
        if band = line_edit_selection_x(field, shown, x + 4, MENU_FONT_SIZE)
          record_in_serve_band("panel.serve.selection", band[0], text_y, band[1] - band[0])
        end
      end

      # The caret as a region, so a scenario can count the carets on
      # screen (`region_count panel.serve.caret`).
      private def record_pull_caret(field : RaylibWidgets::LineEdit, x : Int32, text_y : Int32) : Nil
        record_in_serve_band("panel.serve.caret", line_edit_caret_x(field, x, MENU_FONT_SIZE), text_y,
          FIND_CARET_W)
      end

      # A text row's mark, or a field's box, recorded as the part inside the band, and not
      # at all when none is: a mark under the clip has no ink, and a
      # region with no ink fails the region rules.
      private def record_in_serve_band(name : String, x : Int32, text_y : Int32, w : Int32,
                                       h : Int32 = MENU_FONT_SIZE) : Nil
        top, band_h = serve_scroll_band
        y0 = {text_y, top}.max
        y1 = {text_y + h, top + band_h}.min
        return unless y1 > y0 && w > 0
        record_region(name, x, y0, w, y1 - y0)
      end

      # Step one's answer, which is the whole reason `/roots` is asked
      # before a byte moves: what a merge would use, and who the host
      # turned out to be.
      private def draw_pull_related(left : Int32, row : Int32, text_w : Int32) : Int32
        draw_text("#{@pull_shared} shared root(s)", left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if base = @pull_base
          draw_text("a merge would use #{base[0, 12]}", left, row,
            MENU_FONT_SIZE, Palette.text)
          row += PULL_LINE_H
        end
        # Both of the lines below **wrap**, and both were found
        # overflowing by driving the real binary rather than by the
        # golden -- which photographs the empty first stage at 1000x700
        # and can show neither. A `SHA256:` fingerprint is 43 characters
        # after its prefix and an absolute path is unbounded; at the
        # render suite's 800x450 both ran off the panel's right edge and
        # over the CONTEXT column.
        if fingerprint = @pull_fingerprint
          row = draw_pull_host(fingerprint, left, row, text_w)
        end
        row += PULL_LINE_H // 2
        # Where the bytes are going, before the button rather than after
        # (#433's ask, restated for this surface).
        #
        # Relative to the notebook, not absolute: the directory is the
        # one this database already lives in, so the interesting half is
        # `.pulls/<host>.burl` and the rest is the path the person is
        # already standing in -- the same argument `Footer.file_details`
        # makes for showing a basename.
        if destination = @pull_destination
          row = draw_pull_wrapped("into #{pull_relative(destination)}",
            left, row, text_w)
        end
        row
      end

      # A path shown the way the footer shows one: relative to the
      # notebook's own directory when it is under it, absolute only when
      # it is not.
      private def pull_relative(path : String) : String
        base = File.dirname(@db.path)
        path.starts_with?("#{base}/") ? path[(base.size + 1)..] : path
      end

      # The host line as drawn at `text_w`: which host answered and how
      # its pin went, wrapped where `measure` says a line is full.
      def pull_host_lines(fingerprint : String, text_w : Int32, & : String -> Int32) : Array(String)
        Footer.wrap("host #{fingerprint} (#{@pull_verdict})", text_w, PULL_HOST_MAX_LINES) { |s| yield s }
      end

      # The host line's lines drawn this frame, for the manifest.
      @pull_host_drawn = [] of String

      private def draw_pull_host(fingerprint : String, left : Int32, row : Int32, text_w : Int32) : Int32
        pull_host_lines(fingerprint, text_w) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, left, row, MENU_FONT_SIZE, Palette.muted)
          @pull_host_drawn << line
          row += PULL_LINE_H
        end
        row
      end

      private def draw_pull_wrapped(text : String, left : Int32, row : Int32,
                                    text_w : Int32) : Int32
        Footer.wrap(text, text_w, PULL_TEXT_MAX_LINES) { |s|
          measure_text(s, MENU_FONT_SIZE)
        }.each do |line|
          draw_text(line, left, row, MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      private def draw_pull_fetching(left : Int32, row : Int32, text_w : Int32) : Int32
        have = @pull_bytes
        total = @pull_total
        line = if @pull_rebuilding
                 "#{Footer.human_size(have)} received; rebuilding the copy here"
               elsif total
                 "#{Footer.human_size(have)} of #{Footer.human_size(total)}"
               else
                 Footer.human_size(have)
               end
        draw_text(line, left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if destination = @pull_destination
          draw_text("into #{File.basename(destination)}", left, row,
            MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      # The fetch fibre's one way of speaking to the frame loop,
      # asked by `#update_serve` before it looks at input so a frame
      # arriving after the fetch finished acts on it immediately rather
      # than a frame later.
      #
      # Returns true when it consumed the frame -- the drain preview is
      # now open and `Mode::Serve` is gone, so nothing after it should
      # keep reading this panel's input.
      private def pull_handoff? : Bool
        return false unless @pull_stage == "fetching" && @pull_done
        return retire_first_pull! if pair_first_ended_away?
        if said = pair_first_ended(@pull_failed)
          pair_say!(said)
          return retire_first_pull! if @pull_failed
        end
        if failure = @pull_failed
          pull_failed_back!(failure)
          return false
        end
        return false unless destination = @pull_destination
        if landing = @get_landing
          @get_landing = nil
          link = @get_opens
          @get_opens = nil
          if @db.path == @pull_checked_db
            open_got_notebook!(destination, link, landing)
          else
            got_notebook_elsewhere!(destination)
          end
          return true
        end
        # Straight into #434a's preview panel, which knows nothing about
        # the network: the fetched file is a copy on this disk like any
        # other, and `#preview_copy!` is the same call the "Import from a
        # copy..." row makes.
        #
        # Rescued here, as that row's browser rescues it, because this runs
        # from the frame loop, outside the action rescue: a fetched copy the
        # drain refuses (a damaged store, #432; a note at home burl cannot
        # read) ended burl-ui (REVIEW note 1024, I7; lane-pullrescue). The
        # refusal says the File menu's line, under the panel.
        #
        # The open notebook's flush runs first, outside the rescue, so a
        # failure writing it reaches the loop as it always did: a held
        # lock gets the loop's own line, and a CORRUPT or IOERR still ends
        # the process. Inside the rescue it would read as a fault of the
        # fetched file (burl-support's break pass). `#preview_copy!`'s own
        # flush then finds nothing to write.
        @pull_stage = "ask"
        flush_body! if @body_autosaver.dirty?
        begin
          preview_copy!(destination, origin: @pull_origin, met: @pull_met)
        rescue ex
          error = could_not_use_text(destination, ex)
          pull_failed_back!(error)
          pull_stopped!(ex, error)
          return false
        end
        true
      end

      # The first sync after a pairing broke off, and the pair's own line says
      # so, or it ended in another notebook: Pull starts again from its check.
      private def retire_first_pull! : Bool
        @pull_stage = "ask"
        false
      end

      # A link pull has no "related" answer to go back to -- it never ran
      # the check a typed pull runs -- so it fails back to "ask", where the
      # error sits under the link it is about and the fields are one
      # keystroke away (#520 S2).
      private def pull_failed_back!(error : String) : Nil
        @pull_stage = @pull_via_link ? "ask" : "related"
        @pull_error = error
      end
    end
  end
end
