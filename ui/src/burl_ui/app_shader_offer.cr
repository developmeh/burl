require "./app"
require "./footer"
require "./shader_inventory"
require "./shader_trust"
# Its authored half (plan 186 slice 10), required here rather than from
# ui.cr, which is at the file-length limit (burl-shape).
require "./app_shader_authored"
require "./app_starter_install"

module Burl
  module UI
    # The shader-trust boundary's visible half (ADR-0023 §5, ticket
    # #124): the strip burl shows when the file you just opened carries
    # GLSL it is not running.
    #
    # `shader_trust.cr` holds the policy and the storage;
    # `shader_inventory.cr` holds the one question asked of the database.
    # What is here is the App's own state (is this file trusted, has the
    # offer been waved away this session), the strip's geometry, its
    # input, and its drawing — the same "one surface's own state, drawing
    # and manifest support in its own reopened-class file" split
    # `app_empty_state.cr` and `app_footer.cr` already follow.
    #
    # ## The one thing #122 must ask
    #
    # `#shader_icons_enabled?`. It is the whole gate. A renderer that
    # asks the database "are there shaders" instead of asking this "may
    # they run" is a renderer that has reintroduced the vulnerability,
    # and it will look like it works, because it will.
    #
    # ## Why this strip is reserved rather than floated
    #
    # `#content_h` shrinks by `SHADER_OFFER_H` while the offer is up
    # (see `app_footer.cr`), so the tree, the body pane, the CONTEXT
    # column and the divider all stop above it and no pane is drawn under
    # it at all. The alternative — an overlay floating on top — would
    # mean rows drawn and then covered, which the render harness has an
    # entire mechanism for (`rendered_as: "occluded"`,
    # `#modal_overlay_bounds`) and which exists because a covered row is
    # a row the rules cannot assert ink for. Reserving costs one
    # subtraction in one method and produces nothing for that mechanism
    # to have to describe.
    #
    # It also means the offer is **exactly zero pixels** for a `.burl`
    # with no shaders in it: `#shader_offer_h` returns 0, `#content_h` is
    # the expression it always was, and `#draw_shader_offer` returns
    # before drawing anything. That is not an accident of this design, it
    # is the requirement the design was chosen to meet.
    #
    # **And it is zero pixels for every other `.burl` too, which is a
    # different fact and a stronger one.** This used to add "which every
    # fixture the render goldens were recorded against is" -- true, and
    # it reads as though a fixture carrying GLSL would make the strip
    # appear. It would not. `ShaderFeature::ENABLED` is `false`, so
    # `ShaderInventory.by_name` answers empty for any database at all and
    # an empty source set digests to nil, so `#shader_offer_visible?`
    # cannot be true in a built binary whatever is opened.
    #
    # Keep the two apart when reading this file. Zero-pixels-by-design is
    # what would make the feature safe to turn on; the compiled-out gate
    # is why it is unreachable now. #516 asked for a fixture carrying a
    # shader so the offer could be photographed, and was deferred because
    # only the second of those is what stops it.
    @[Part("window")]
    class App
      # The strip's height. Tall enough for a 14px line of text with a
      # button around it and its own top border; deliberately not
      # derived from `ROW_HEIGHT` or from `@settings.font_size`, for the
      # reason `FOOTER_H` is not either — this is fixed chrome, and the
      # document's font grid is not its business.
      SHADER_OFFER_H = 28
      # Chrome again, so a fixed size. Matches `FOOTER_FONT_SIZE`, the
      # bar this one sits directly on top of.
      SHADER_OFFER_FONT_SIZE = 14
      SHADER_OFFER_PAD       =  8
      # Air between the two buttons, and the padding inside each one.
      SHADER_OFFER_BTN_GAP = 6
      SHADER_OFFER_BTN_PAD = 8
      # Leaves four pixels of strip above and below a button, which is
      # what keeps the two edges from reading as one thick border.
      SHADER_OFFER_BTN_H = 20

      # Saturated on purpose. Every other surface in burl is drawn in the
      # page's own off-white or in `Chrome.selection`; this one is the only
      # thing in the app that is a security decision, and a security
      # decision the eye slides over is one that gets answered by
      # whichever button is nearest. It appears only for a file that
      # actually carries shaders, so it costs nothing on any other
      # frame.
      SHADER_OFFER_BG = Raylib::GOLD

      private def shader_offer_line_color : Raylib::Color
        Chrome.border
      end

      private def shader_offer_text_color : Raylib::Color
        Chrome.ink
      end

      SHADER_OFFER_BTN_BG = Raylib::RAYWHITE

      # One button in the strip: what it says and which `@actions` entry
      # it dispatches. The action name rather than a proc, for the reason
      # `build_actions` exists at all — a button that called a method
      # directly would be a second path into the same behaviour, and an
      # unscriptable one.
      record ShaderOfferButton,
        label : String,
        action : String,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32

      # --- state -------------------------------------------------------

      # The buttons as `#draw_shader_offer` actually drew them, for
      # `#write_manifest` to report.
      #
      # Recorded rather than recomputed, on the same "ground truth of
      # what was drawn" contract `@drawn_rows` and the footer's three
      # text fields keep — and here it is load-bearing rather than
      # stylistic: `ui.cr` calls `#write_manifest` *after*
      # `Raylib.close_window`, and `#shader_offer_buttons` measures its
      # labels against the loaded font, which by then is gone.
      getter drawn_shader_offer_buttons : Array(ShaderOfferButton) = [] of ShaderOfferButton

      # May this one shader run? **The gate #122 asks**, per shader since
      # SHADER-TRUST (Paul, REVIEW 2247 item 1 A): a shader signed by
      # someone whose shaders count here, or one this person allowed,
      # draws, and the rest of the file's set waits (`ShaderGate`). A name
      # the file does not hold has no verdict, and does not draw.
      def shader_enabled?(name : String) : Bool
        @shader_verdicts[name]?.try(&.draws?) || false
      end

      # Does every shader in the file draw? False for a file with none:
      # there is nothing for a yes to be *of*, and a stale yes would be a
      # file trusted for whatever it later grows, the "trusted forever"
      # failure the digest exists to prevent. The Settings row's Turn off
      # and the decorate preview ask this.
      def shader_icons_enabled? : Bool
        !@shader_digest.nil? && !@shader_verdicts.empty? && @shader_verdicts.each_value.all?(&.draws?)
      end

      # The verdicts in the file's order, for the Settings row and the
      # manifest.
      def shader_verdicts : Array(ShaderGate::Verdict)
        @shader_verdicts.values
      end

      # The shaders the strip asks about, and those burl died drawing.
      private def waiting_shaders : Array(ShaderGate::Verdict)
        @shader_verdicts.values.select(&.why.waiting?)
      end

      private def stopped_shaders : Array(ShaderGate::Verdict)
        @shader_verdicts.values.select(&.why.stopped?)
      end

      # Is the offer on screen this frame?
      #
      # **The latch, not the question.** `#shader_offer_wanted?` is the
      # question; this is the answer as of the top of this frame, and
      # everything that reads it — `#shader_offer_h`, and therefore
      # `#content_h` and therefore every pane's height, plus the strip's
      # own hit test and its draw — gets one answer for the whole frame.
      #
      # That was free while only a button press could change it (#124):
      # the offer's state moved between frames, because the only things
      # that moved it were `#reset_to!` and two actions dispatched from
      # its own buttons. Ticket #129 makes the *file* able to move it —
      # `burl-mcp` writes a shader, the icon picker installs one — and
      # that happens in the middle of `#update_after_layout`, after
      # `#recompute_layout!` has already turned `#content_h` into
      # `@visible_rows` and `@panel_h`. Without the latch that frame
      # would hit-test against a layout 28 pixels taller than the one it
      # then drew, and draw its last tree row underneath the strip —
      # ink outside a declared region, which fails every render scenario
      # at once.
      def shader_offer_visible? : Bool
        @shader_offer_shown
      end

      # Should it be?
      #
      # When a shader waits, or one stopped after burl died drawing it,
      # and the strip has not been waved away this session. A file turned
      # off in Settings asks nothing: that was this person's answer, and
      # Enable is beside it there (item 3 A).
      private def shader_offer_wanted? : Bool
        return false if @shader_digest.nil? || @shader_offer_dismissed
        @shader_verdicts.each_value.any? { |v| v.why.waiting? || v.why.stopped? }
      end

      # Settles the latch, from `#recompute_layout!` — first thing in a
      # frame, before anything reads `#shader_offer_h`.
      #
      # **Opening the strip is deferred while the caret is in the body.**
      # It reserves 28 pixels out of `#content_h`, so every pane
      # narrows or shortens the moment it appears: the tree loses a row,
      # the body pane re-wraps, and a caret two thirds of the way down a
      # paragraph moves under the hand that is typing. That is an
      # acceptable interruption when the user has just opened a file and
      # a poor one when somebody else's write arrived mid-sentence, and
      # nothing is lost by waiting — the file is *already* untrusted by
      # then (see `#refresh_shader_trust_if_changed!`), so no new GLSL
      # is running while the offer waits for a gap to appear in.
      #
      # Closing is never deferred. It is always the consequence of a
      # click the user just made in the strip itself, and a security
      # prompt that lingered after being answered would be worse than a
      # pane that resized.
      private def settle_shader_offer! : Nil
        wanted = shader_offer_wanted?
        return if wanted == @shader_offer_shown
        return if wanted && editing_body?
        @shader_offer_shown = wanted
      end

      # How many shaders the file carries — the number the strip quotes.
      # Zero for everything that exists today.
      getter shader_count : Int32

      # The strip's height *as the layout sees it*: `SHADER_OFFER_H`
      # while it is up, and 0 otherwise. Every consumer goes through this
      # rather than through `#shader_offer_visible?` plus a constant, so
      # that "the offer is showing" and "the layout is one strip shorter"
      # cannot get out of step — the same one-definition rule
      # `#rich_toolbar_reserved?` follows for the body pane's own
      # reserved row.
      def shader_offer_h : Int32
        shader_offer_visible? ? SHADER_OFFER_H : 0
      end

      # `{x, y, w, h}` — the full window width, in the band between the
      # content and the footer.
      #
      # Defined against `#footer_y` rather than `#content_h` even though
      # the two differ by exactly this strip, because `#content_h` is
      # defined against `#shader_offer_h`, and defining this against
      # `#content_h` would close the loop.
      def shader_offer_bounds : Tuple(Int32, Int32, Int32, Int32)
        {0, footer_y - SHADER_OFFER_H, @window_w, SHADER_OFFER_H}
      end

      # What the strip says. ASCII only, for the reason
      # `app_empty_state.cr` sets out at length: the atlas bakes only
      # `Fonts::CODEPOINTS`, and anything outside it draws as `?`.
      #
      # It names the risk in the one sentence a person can act on. Not
      # "untrusted content" (which says nothing about what happens), and
      # not the driver-reset detail either — somebody deciding in two
      # seconds needs to know it is code and whose hardware it runs on.
      #
      # Since SHADER-TRUST it counts only the shaders that wait, and
      # names who changed them when a signature proves it (Paul, REVIEW
      # 2247 item 2 A): the name is what tells a person that trusting
      # someone in Identity is the way to stop the question. After burl
      # died drawing a shader, it says that instead (item 4 A).
      def shader_offer_message : String
        stopped = stopped_shaders
        return ShaderGate.stopped_message(stopped) unless stopped.empty?
        ShaderGate.offer_message(waiting_shaders)
      end

      # The two buttons, right-aligned, laid out from the right edge
      # inward.
      #
      # **"Not now" is the rightmost.** The right-hand end of a button
      # row is where a confirming click goes by convention and by muscle
      # memory, and the whole point of this strip is that the confirming
      # click is the dangerous one. Putting the safe answer where the
      # reflex lands is the cheapest thing this surface can do, and it
      # costs a user who genuinely wants the shaders one extra moment of
      # aim.
      #
      # Widths are measured rather than fixed, with the same
      # `#measure_text` the labels are drawn through — a guessed width
      # would put the label off-centre in its own box at any font raylib
      # rasterises slightly differently.
      def shader_offer_buttons : Array(ShaderOfferButton)
        _, bar_y, bar_w, _ = shader_offer_bounds
        y = bar_y + (SHADER_OFFER_H - SHADER_OFFER_BTN_H) // 2
        # After a crash the strip is about one stopped shader: Turn it on,
        # or OK, which leaves it off and closes the strip (item 4 A).
        specs = if stopped_shaders.empty?
                  [{"Enable shaders", "trust-shaders"}, {"Not now", "dismiss-shader-offer"}]
                else
                  [{"Turn it on", "turn-on-stopped-shaders"}, {"OK", "dismiss-shader-offer"}]
                end
        widths = specs.map { |spec| measure_text(spec[0], SHADER_OFFER_FONT_SIZE) + 2 * SHADER_OFFER_BTN_PAD }
        total = widths.sum + SHADER_OFFER_BTN_GAP * (widths.size - 1)
        x = bar_w - SHADER_OFFER_PAD - total
        buttons = [] of ShaderOfferButton
        specs.each_with_index do |spec, i|
          buttons << ShaderOfferButton.new(spec[0], spec[1], x, y, widths[i], SHADER_OFFER_BTN_H)
          x += widths[i] + SHADER_OFFER_BTN_GAP
        end
        buttons
      end

      # The button under (`px`, `py`), or nil — including nil whenever
      # the strip is not up, so a caller never has to check both. Same
      # contract as `#rich_toolbar_button_at`.
      def shader_offer_button_at(px : Int32, py : Int32) : ShaderOfferButton?
        return nil unless shader_offer_visible?
        shader_offer_buttons.find do |b|
          px >= b.x && px < b.x + b.w && py >= b.y && py < b.y + b.h
        end
      end

      # --- the trust decision ------------------------------------------

      # Recomputed for whichever database `#reset_to!` just adopted.
      #
      # In `#reset_to!` and nowhere else, for exactly the reason
      # `#record_recent_database!` is: every way of coming to be looking
      # at a database — launch, File > Open, New, Save a copy — ends
      # there, and a trust decision that five call sites each had to
      # remember to refresh is a trust decision that one of them would
      # eventually be looking at the previous file's answer for. That
      # particular bug would be silent and would run somebody else's
      # GLSL.
      #
      # A *different* file is the only thing it answers for.
      # `#refresh_shader_trust_if_changed!` below is the same file
      # changing underneath the session, which is a separate question
      # with a separate answer about the dismissal — see there.
      #
      # The dismissal is cleared here too. It is a *session* fact about
      # one open file, and carrying it across a file swap would mean
      # opening a shader-carrying `.burl` with the offer already waved
      # away — the one state this whole feature exists to prevent
      # somebody arriving at without noticing.
      private def refresh_shader_trust! : Nil
        adopt_shader_sources!(ShaderInventory.by_name(@db))
        @shader_offer_dismissed = false
      end

      # The same recomputation for a file that is **already open**
      # (ticket #129), answering whether the shader set actually moved.
      #
      # `#refresh_shader_trust!` above runs in `#reset_to!` and nowhere
      # else, which was right while nothing could write `shaders` — and
      # became a hole the moment something could. `burl-mcp` is ADR-0015's
      # whole premise (an assistant working on a `.burl` its owner has
      # open) and ADR-0023 §1 makes "have Claude write me a diamond" the
      # *expected* way to author an icon, so a shader arriving under a
      # live session is the ordinary case rather than the exotic one.
      #
      # **It is a trust question and not only a staleness one.** The
      # digest is over the sources, so new sources are new executable
      # content and the yes recorded against the old digest simply is not
      # the one being asked about — `Store#trusted?` compares the pair
      # and answers no, with no branch here to get wrong. That is the
      # drop back to untrusted, and it is why this is safe to run at any
      # point in a frame: its effect on what may execute is only ever
      # subtractive, and the compile cache is keyed off `@shader_sources`
      # so nothing new can reach a driver before `#warm_shader_cache!`
      # below is allowed to ask for it.
      #
      # The *offer* is a different matter, because it resizes every pane;
      # see `#settle_shader_offer!` for when that lands.
      #
      # Guarded on the sources rather than on the digest, because they
      # answer different questions and both matter. A rename leaves the
      # digest exactly where it was (names are deliberately not in it)
      # while changing what `notes.icon` can resolve to, so it has to be
      # adopted; and comparing the maps is what keeps the ordinary
      # "somebody wrote a note" frame down to one `SELECT` and a hash
      # compare rather than a re-decision about trust.
      private def refresh_shader_trust_if_changed! : Bool
        found = ShaderInventory.by_name(@db)
        return false if found == @shader_sources
        was = @shader_digest
        adopt_shader_sources!(found)
        # A dismissal is "not this code, not now". It survives a change
        # that leaves the code alone — renaming a shader must not
        # resurrect a strip the user has already waved away this session
        # — and does not survive one that does not, because then it is
        # an answer to a question about bytes that are gone.
        @shader_offer_dismissed = false if @shader_digest != was
        # ...and for a file that is *still* trusted after all that (the
        # rename case, or a digest the user happens to have agreed to
        # before), compiles whatever is new. A no-op otherwise, and
        # specifically a no-op that touches no driver — the guard is
        # `#shader_icons_enabled?`, the same one every other path uses.
        warm_shader_cache!
        true
      end

      # What both of the above do with the answer.
      #
      # One read of the table, two consumers: the digest wants the
      # sources in canonical order, and the compile cache wants them by
      # name (`app_shader_icons.cr`). Two queries would be two answers
      # to "what does this file carry", which is the single thing
      # `ShaderInventory`'s comment forbids.
      private def adopt_shader_sources!(found : Hash(String, String)) : Nil
        @shader_sources = found
        sources = ShaderInventory.sources_of(@shader_sources)
        @shader_count = sources.size
        @shader_digest = ShaderTrust.digest(sources)
        decide_shaders!
        # Whatever the *previous* contents of that map had compiled is
        # now unreferenced — the file just closed, or the revision just
        # superseded. See `#release_unreferenced_shaders!`; it is here
        # rather than at either caller so that no future third way of
        # replacing `@shader_sources` can forget it.
        release_unreferenced_shaders!
      end

      # Each shader's answer, from this person's decisions and the file's
      # signatures (`ShaderGate`). Asked again whenever either moves: the
      # sources (above), a decision made here (Enable, Turn off, Turn it
      # on), and a trust or link record written in the Identity dialog
      # (`#redecide_shaders!`), so lowering a person stops their shaders
      # at once.
      private def decide_shaders! : Nil
        db = @db.db
        @shader_verdicts = ShaderGate.decide(@shader_sources, @shader_trust, shader_trust_key,
          ->(source : String) { Burl::ShaderWrites.in_force(db, source) },
          ->(source : String) { Burl::ShaderWrites.writer_name(db, source) })
      rescue SQLite3::Exception
        # A file whose identity tables cannot be read lets nothing draw by
        # signature; what this person allowed still draws.
        @shader_verdicts = ShaderGate.decide(@shader_sources, @shader_trust, shader_trust_key,
          ->(_source : String) { nil.as(Burl::ShaderWrites::Signed?) },
          ->(_source : String) { nil.as(String?) })
      end

      # After a trust or link record is written here: the same shaders,
      # perhaps different answers. A shader that now draws is compiled; one
      # that no longer does is simply not asked for again.
      def redecide_shaders! : Nil
        decide_shaders!
        warm_shader_cache!
      end

      # The identity half of the stored record — see
      # `ShaderTrust.file_key` for why it is a resolved path and
      # `ShaderTrust.digest` for why the path is only half.
      private def shader_trust_key : String
        ShaderTrust.file_key(@db.path)
      end

      # "Enable shaders": the user's yes.
      #
      # Records the pair, not the path — so this yes expires the moment
      # the file's executable content changes, and burl asks again about
      # the new code rather than inheriting the answer to a question
      # about the old.
      #
      # A no-op with no digest, which is not defensive padding: the
      # action is in `@actions`, so `BURL_UI_SCRIPT` can dispatch it
      # against any database at all, and "trust a file that has nothing
      # to trust" must not write a record that a later shader would then
      # arrive underneath.
      #
      # A failed write is reported and the grant survives *for this
      # session only*. That is the honest degradation: the user asked for
      # this and is entitled to have it happen now, and a config
      # directory that cannot be written is a reason for burl to forget
      # by tomorrow, not a reason to refuse today. `#record_recent!`'s
      # write is rescued the same way and for the same reason, with the
      # difference that this one says so on stderr because the user is
      # standing right there having just clicked.
      #
      # Per shader since SHADER-TRUST: it allows each source that waits,
      # or that stopped, by its own hash, so a later edit by someone else
      # stops only the shader it changed. It also turns a file turned off
      # in Settings back on (item 3 A).
      def trust_shaders! : Nil
        return unless digest = @shader_digest
        @shader_offer_dismissed = false
        hashes = @shader_verdicts.each_value.reject(&.draws?).map(&.hash).to_a
        @shader_trust.trust!(shader_trust_key, digest, hashes)
        begin
          @shader_trust.save(@shader_trust_path)
        rescue ex : File::Error | IO::Error
          STDERR.puts "burl: could not record shader trust for #{@db.path} (#{ex.message}); " \
                      "shaders are enabled for this session only"
        end
        decide_shaders!
        # The yes is the moment the compile is allowed to happen, and
        # this is the only place other than `#reset_to!` where
        # `#shader_icons_enabled?` goes from false to true. Doing it here
        # rather than waiting for a draw is what gives the icon UI and
        # the logfile the *whole* list of what did not build, rather than
        # whichever rows happened to be on screen.
        warm_shader_cache!
      end

      # "Not now": the user's not-yet.
      #
      # In memory only, and gone on the next open of this file. A
      # persisted no would need a persisted undo — some menu entry
      # somewhere that says "actually, ask me again" — and that surface
      # belongs to the icon UI (#123). Until it exists, a decline that
      # outlived the session would be a state with no way out of it, for
      # a file the user may well want the icons of tomorrow.
      #
      # Nothing is lost by forgetting: the file stays untrusted either
      # way, which is the only fact with consequences.
      def dismiss_shader_offer! : Nil
        @shader_offer_dismissed = true
      end

      # The way back from a "not now" (ticket #128).
      #
      # The paragraph above says a session-scoped decline is a state
      # with no way out of it *until some surface says "ask me again"*.
      # The settings panel's shader row is that surface, and this is the
      # verb behind its button — so the sentence naming the risk is
      # still what a yes is given in front of. That is the whole reason
      # this exists rather than the row simply dispatching
      # `"trust-shaders"` itself: a grant made from a 140-pixel button in
      # a preferences form is a grant made without
      # `#shader_offer_message` on screen, and putting the confirming
      # click somewhere the warning is not is exactly the failure the
      # strip's own button order was chosen to avoid.
      #
      # Not a toggle. Waving the offer away again is what the strip's
      # own "Not now" is for, and a button that both summoned and
      # dismissed it would read as "shaders on/off" while doing neither.
      def reoffer_shaders! : Nil
        @shader_offer_dismissed = false
      end

      # The way back from a yes.
      #
      # Reached from the settings panel's shader row (#128) and from the
      # `@actions` table it dispatches through. It was in that table
      # with no surface at all when #124 landed, because a trust
      # boundary with a one-way door is not a boundary — and a door
      # nothing opens is the same thing with extra steps, which is what
      # #128 is about.
      #
      # Since SHADER-TRUST it turns the file off (Paul, REVIEW 2247 item 3
      # A): nothing draws, whoever signed it, and the Settings row reads
      # "turned off" with Enable beside it, which is the way back. The
      # strip does not come back for it: turning off was this person's
      # answer, and the row already says what it was.
      def revoke_shaders! : Nil
        @shader_offer_dismissed = false
        @shader_trust.revoke!(shader_trust_key)
        begin
          @shader_trust.save(@shader_trust_path)
        rescue ex : File::Error | IO::Error
          STDERR.puts "burl: could not un-record shader trust for #{@db.path} (#{ex.message})"
        end
        decide_shaders!
      end

      # "Turn it on" on the strip after a crash (item 4 A): the stopped
      # shaders may draw again, and each is marked again the first time it
      # does, so a second crash stops it again.
      def turn_on_stopped_shaders! : Nil
        stopped_shaders.each { |v| @shader_trust.unstop!(shader_trust_key, v.hash) }
        begin
          @shader_trust.save(@shader_trust_path)
        rescue ex : File::Error | IO::Error
          STDERR.puts "burl: could not record a shader turned on for #{@db.path} (#{ex.message})"
        end
        decide_shaders!
        warm_shader_cache!
      end

      # Records that burl died drawing shader `name` in this file, as
      # `FirstDraw.recover!` does at start, and asks again; false when the
      # file holds no such shader. The `shader-stopped:` script step's.
      def stop_shader!(name : String) : Bool
        return false unless verdict = @shader_verdicts[name]?
        @shader_trust.stop!(shader_trust_key, verdict.hash)
        begin
          @shader_trust.save(@shader_trust_path)
        rescue ex : File::Error | IO::Error
          STDERR.puts "burl: could not record a stopped shader for #{@db.path} (#{ex.message})"
        end
        @shader_offer_dismissed = false
        decide_shaders!
        true
      end

      # --- the first-draw mark (item 4 A) --------------------------------

      # Called with each file shader's program as a draw asks for it: the
      # first time a source draws on this machine, the mark goes down
      # first (`FirstDraw`).
      private def mark_first_draw!(name : String) : Nil
        return unless verdict = @shader_verdicts[name]?
        @first_draw.mark!(@shader_trust, shader_trust_key, verdict.hash, name)
      end

      # Called once a frame has been drawn and shown: whatever was marked
      # in it finished, so it is recorded as drawn and the mark cleared.
      def settle_first_draws! : Nil
        recipe_frame_shown!(minimized: Raylib.window_minimized?)
        @first_draw.settle!(@shader_trust, @shader_trust_path)
      end

      # --- input --------------------------------------------------------

      # A left press inside the strip, returning whether it was ours.
      #
      # `true` makes `#update_after_layout` skip the frame's mode
      # dispatch. That is needed rather than tidy: the CONTEXT column's
      # hit test is `mx >= @context_pane_x` with no vertical bound at
      # all, and `#handle_tree_mouse`'s is `mx < @tree_pane_width` with
      # none either, so a press on a button at the far left or the far
      # right would otherwise also be a press in a pane. The pane-side
      # guards that *are* vertical have been moved from `#footer_y` to
      # `#content_h` in the same change (they always meant "the bottom of
      # the content" and the two numbers were equal until this strip
      # existed), which handles the hover and drag cases; this handles
      # the press.
      #
      # A press inside the strip that hits neither button still counts as
      # ours and still swallows the frame. Clicking the message text of a
      # security prompt and having the tree selection change underneath
      # it is worse than the click doing nothing.
      #
      # Skipped as `#update_guidance_offer` is: wherever the press lands
      # while the open menu or panel closes on a press outside it, and only
      # on the panel itself while it is one that stays open.
      private def update_shader_offer : Bool
        return false unless shader_offer_visible?
        return false unless Raylib::MouseButton::Left.pressed?
        return false if open_panel_clicks_away?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        x, y, w, h = shader_offer_bounds
        return false unless mx >= x && mx < x + w && my >= y && my < y + h
        if overlay = modal_overlay_bounds
          ox, oy, ow, oh = overlay
          return false if mx >= ox && mx < ox + ow && my >= oy && my < oy + oh
        end
        if button = shader_offer_button_at(mx, my)
          @actions[button.action].call
        end
        true
      end

      # --- drawing --------------------------------------------------------

      # Drawn after the panes and before the footer.
      #
      # Nothing is drawn under it — the strip is reserved out of
      # `#content_h`, not floated over anything — so the z-order is
      # about the footer alone, which owns the pixels below it and is
      # drawn last for its own reasons.
      def draw_shader_offer : Nil
        unless shader_offer_visible?
          # Emptied rather than left stale. `#write_manifest` reports
          # the frame that was drawn, and a dismissed offer still
          # listing its buttons would be the manifest claiming clickable
          # rectangles that are not on screen -- the exact class of
          # manifest-disagrees-with-the-pixels lie the whole file exists
          # to prevent.
          @drawn_shader_offer_buttons = [] of ShaderOfferButton
          return
        end
        x, y, w, h = shader_offer_bounds
        Raylib.draw_rectangle(x, y, w, h, SHADER_OFFER_BG)
        # A rule along the top edge, so the strip reads as a bar that
        # arrived rather than as the bottom of the page having changed
        # colour. Nothing along the bottom: the footer's own bar starts
        # on the next pixel.
        draw_hrule(x, y, w, shader_offer_line_color)

        buttons = shader_offer_buttons
        # Recorded here, at the moment they are drawn, for the manifest
        # to report -- see `@drawn_shader_offer_buttons`.
        @drawn_shader_offer_buttons = buttons
        # Where the text has to stop. The leftmost button's x, less the
        # gap — measured from the buttons rather than from a reserved
        # width, so a narrow window shortens the sentence instead of
        # letting it run underneath them.
        text_limit = (buttons.first?.try(&.x) || (x + w)) - SHADER_OFFER_PAD
        text_x = x + SHADER_OFFER_PAD
        text_y = y + (h - SHADER_OFFER_FONT_SIZE) // 2
        message = Footer.truncate(shader_offer_message, {text_limit - text_x, 0}.max) do |candidate|
          measure_text(candidate, SHADER_OFFER_FONT_SIZE)
        end
        draw_text(message, text_x, text_y, SHADER_OFFER_FONT_SIZE, shader_offer_text_color)

        buttons.each do |button|
          Raylib.draw_rectangle(button.x, button.y, button.w, button.h, SHADER_OFFER_BTN_BG)
          draw_thin_outline(button.x, button.y, button.w, button.h, shader_offer_line_color)
          label_w = measure_text(button.label, SHADER_OFFER_FONT_SIZE)
          draw_text(button.label,
            button.x + (button.w - label_w) // 2,
            button.y + (button.h - SHADER_OFFER_FONT_SIZE) // 2,
            SHADER_OFFER_FONT_SIZE, shader_offer_text_color)
        end
      end
    end
  end
end
