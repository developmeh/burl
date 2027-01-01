require "json"
require "./app"

module Burl
  module UI
    # `#write_manifest`'s sections for the floating panels that are not
    # one of the pickers: the shader offer, the overlay claim, and both
    # conflict queues. Split out of `app_manifest.cr`, which keeps the
    # call list that fixes the manifest's key order -- see there.
    @[Part("window")]
    class App
      private def manifest_shaders(j : JSON::Builder) : Nil
        # The shader-trust boundary's model side (ADR-0023 §5, ticket
        # #124). A manifest that predates it reads as "no shaders,
        # not trusted, no offer", which is what every frame recorded
        # before this meant.
        #
        # `enabled` is the fact with consequences and it is reported
        # separately from `trusted` on purpose: they are the same
        # boolean today only because a trusted file always has a
        # digest, and a scenario asserting "may shaders run" should
        # be asserting the gate `#122` reads rather than one of the
        # two things it is made of.
        j.field "shaders" do
          j.object do
            j.field "count", @shader_count
            j.field "trusted", shader_icons_enabled?
            j.field "enabled", shader_icons_enabled?
            # Each shader's answer (`ShaderGate`, SHADER-TRUST), by name:
            # off, stopped, signed, allowed or waiting.
            j.field "states" do
              j.object do
                @shader_verdicts.each { |name, v| j.field name, v.why.to_s.downcase }
              end
            end
            j.field "offer_message", shader_offer_visible? ? shader_offer_message : ""
            j.field "offer_visible", shader_offer_visible?
            # The buttons as drawn, with the rectangles a click has
            # to land in -- the same "the manifest cannot disagree
            # with the pixels about *where* things are" contract the
            # tree rows' own bboxes keep. Empty when the offer is
            # down, rather than absent, so a rule can assert the
            # emptiness.
            j.field "offer_buttons" do
              j.array do
                @drawn_shader_offer_buttons.each do |b|
                  j.object do
                    j.field "label", b.label
                    j.field "action", b.action
                    j.field "bbox" { j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } } }
                  end
                end
              end
            end
            # The settings panel's shader row (ticket #128), as it
            # was drawn -- the truncated sentence, not the one it
            # started from, on the same "report the frame that
            # happened" contract the footer's text zones keep.
            #
            # Emitted only in `Mode::Settings`, which is the only
            # mode that draws the panel, so these two can never be a
            # frame older than this one: outside that mode the keys
            # are absent rather than stale, and a rule asserting them
            # against a frame with no panel in it fails loudly
            # instead of matching whatever the panel last said.
            #
            # And only while the feature is live at all: a dormant
            # build (`shader_feature.cr`) never calls
            # `#draw_settings_shader_row`, so the two ivars below
            # would hold what they were initialised to rather than
            # what a frame drew. Absent is the honest answer for a
            # row nobody drew, and it is the *loud* one -- the
            # `settings_shaders` rule directive fails on a missing
            # key and would have quietly matched an empty string.
            if ShaderFeature::ENABLED && @mode == Mode::Settings
              j.field "settings_row" do
                j.object do
                  j.field "message", @drawn_settings_shader_message
                  j.field "warning", @drawn_settings_shader_warning
                  if b = @drawn_settings_shader_button
                    j.field "button" do
                      j.object do
                        j.field "label", b.label
                        j.field "action", b.action
                        j.field "bbox" { j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } } }
                      end
                    end
                  end
                end
              end
            end
          end
        end
        # The floating panel this frame has up, if any, and the
        # rectangle it claims (#191, #256).
        #
        # The `regions` array, earlier in the manifest, already carries most of these,
        # and this is not a duplicate of it. A region is a *licence
        # to draw* -- the "no ink outside" rule reads their union,
        # so a box that is too tall passes as long as some other
        # region covers where it spilled to, which is exactly what
        # let two panels overhang the footer for months without a
        # single scenario going red. This field is the panel's own
        # claim, on its own, with no slack added to it (the regions
        # get a pixel each side for their borders; an assertion
        # about whether something *fits* cannot afford that), so
        # `rules.cr` can measure it against the content area and
        # fail the frame.
        #
        # It also covers the three popup menus, which declare no
        # region at all: the File menu draws inside `tree` and is
        # therefore invisible to every rule in the suite. That is
        # the one #191 is about.
        #
        # Emitted as `null` rather than omitted when no panel is up,
        # so a rules file can tell "this frame has no overlay" from
        # "this manifest predates the field".
        j.field "overlay" do
          if overlay = modal_overlay
            name, bbox = overlay
            x, y, w, h = bbox
            j.object do
              j.field "name", name
              j.field "bbox" { j.array { [x, y, w, h].each { |v| j.number v } } }
            end
          else
            j.null
          end
        end
      end

      private def manifest_conflicts(j : JSON::Builder) : Nil
        # The resolver's model-side ground truth (#149). A golden
        # proves the panel's pixels; only these can say the scenario
        # is looking at the *second* of two conflicts, on the block
        # it thinks, with the text it thinks on each side.
        #
        # `queued` is the **resolver's snapshot**, not a count over
        # `merge_conflicts` -- deliberately, because the panel works
        # off a snapshot (see `app_conflicts.cr` for why re-reading
        # per frame would renumber the list under the pointer). It is
        # 0 before any drain and after the last resolution, and it
        # keeps its value if the panel is escaped with rows still in
        # it, which is the honest reading of "how many this session
        # has left to show" rather than a claim about the table.
        #
        # Emitted in every scenario rather than only the ones that
        # opened the panel, so "this drain queued nothing" is an
        # assertion a clean-merge scenario can actually make.
        j.field "conflicts" do
          j.object do
            j.field "queued", conflict_count
            j.field "index", @mode == Mode::Conflicts ? conflict_position : -1
            if @mode == Mode::Conflicts && (c = current_conflict)
              j.field "note", c.note_title || ""
              j.field "scalar", c.scalar?
              # #525. Without this the manifest cannot tell a
              # guidance conflict from a body one, and the rules
              # layer reads the panel's kind off exactly this
              # object -- `rules.cr` takes `conflicts["scalar"]`
              # into `conflict_scalar`, which three `.rules` files
              # assert on.
              #
              # A guidance conflict can be driven now that
              # `edit-guidance` writes guidance from a script:
              # `conflict-guidance-line` builds one by
              # `import-copy … merge-preview-apply`, as every
              # conflict scenario is built. It asserts the kind
              # with `conflict_subject` ("… - one guidance line"),
              # the panel's own words, which come from the same
              # `Pending#guidance?` this field feeds. So `rules.cr`
              # has no `block_set` getter: it would assert the
              # same fact a second time, one layer from what is
              # drawn. This field stays for `jq` over a manifest
              # dir.
              j.field "block_set", c.block_set
              # The three sides as the panel draws them, which for a text
              # row is the row's own text and for an attachment row
              # (ADR-0055) the file, size and short digest.
              j.field "base", conflict_side_text(c, "base") || ""
              j.field "mine", conflict_side_text(c, "mine") || ""
              j.field "theirs", conflict_side_text(c, "theirs") || ""
              # ADR-0055: the file an attachment row is about, and whether
              # Take theirs is drawn enabled.
              j.field "attachment", c.attachment || ""
              j.field "take_theirs", conflict_theirs_takeable?
              # ADR-0056 NH-2: a same-file row's line under its question
              # (where the name reaches, or what blocks it), and its answers.
              j.field "name_choice", conflict_same_file?(c) ? (conflict_name_choice(c).try(&.refused) || name_choice_reach(c) || "") : ""
              j.field "answers", conflict_button_labels(c).join(" / ")
              # A scalar row's context half (#385), and the reason
              # the three strings above are no longer the whole row.
              # They render the fields still in question; this is
              # what the note already holds from theirs, which the
              # panel draws as one muted line naming the fields.
              #
              # Emitted always rather than only when non-empty,
              # unlike `refusal` below, because "this row has no
              # settled fields" is the assertion `conflict-cycle-row`
              # wants to keep making -- that frame's `parent` reads
              # as uncontested against the base and is the question
              # anyway, which is the whole of what #385 got wrong on
              # its first pass.
              j.field "settled" do
                j.array { c.settled_fields.each { |f| j.string f } }
              end
              # The subject as drawn, and a table conflict's muted lines
              # (plan 1009, TABLE-RESOLVE: R2, R3a and R4): the line under
              # the sides joined with a space, and R4's line under the
              # subject, each empty when the panel draws none.
              j.field "title", conflict_title
              j.field "subject", conflict_subject(c)
              j.field "cell_note", conflict_cell_note_lines(c).join(" ")
              j.field "columns_differ", c.columns_differ ? CONFLICT_COLUMNS_DIFFER : ""
              # The refusal on this row (#378), reported the way the
              # file browser's hint is and for that ticket's reason:
              # both halves, because the failure worth catching is
              # the *difference* between them.
              #
              # `#conflict_refusal_lines` wraps the sentence to the
              # panel and folds anything past
              # `CONFLICT_REFUSAL_MAX_LINES` into the last line,
              # where `Footer.truncate` cuts it. A refusal that
              # outgrew its budget is still a perfectly well-formed
              # array of lines whose tail — the half naming the
              # recovery — is simply gone, and nothing structural
              # can see that without the whole sentence beside it.
              # #195 put exactly that bug back into the browser's
              # hint three commits after #197 fixed it, from another
              # file, for another ticket; the sentence here lives in
              # `backend/src/burl/conflicts.cr` and is one edit away
              # from the same fate.
              #
              # Emitted only when there is one, so the invariant in
              # `rules.cr` stays off every frame that never refused.
              if reason = conflict_refusal
                j.field "refusal", reason
                j.field "refusal_lines" do
                  j.array { conflict_refusal_lines.each { |l| j.string l } }
                end
              end
            end
          end
        end
        # #338's queue, and its surface. Model-side ground truth for
        # a feature whose whole visible form is a 3px bar and a
        # digit: a golden proves *something* is in the gutter, only
        # this can say it is the line it should be on, carrying the
        # number of versions it should carry, attributed the way the
        # rows say.
        #
        # `marked` is the open note's marked lines in the order they
        # were drawn -- which is the order `body-conflict:N` indexes
        # -- so a scenario asserting `body_conflicts 1` and one
        # scripting `body-conflict:0` are counting the same list.
        # `queued` is the file-wide line count behind the footer,
        # emitted always so "this write collided with nothing" is an
        # assertion an ordinary scenario can make.
        j.field "write_conflicts" do
          j.object do
            j.field "queued", queued_write_conflicts
            j.field "marked", body_conflict_marks
            manifest_conflict_card(j)
            j.field "versions" do
              j.array do
                visible_conflict_versions.each do |row|
                  j.object do
                    j.field "n", row.number
                    j.field "origin", row.origin.to_column
                    j.field "mine", row.mine_text
                    j.field "theirs", row.theirs_text
                    j.field "base", row.base_text || ""
                  end
                end
              end
            end
          end
        end
        manifest_remarks(j)
        manifest_seen(j)
        manifest_bell(j)
        manifest_updates(j)
        manifest_to_accept_page(j)
        manifest_cleared(j)
        manifest_animation(j)
        manifest_stamps(j)
      end

      # Plan 2052's fields inside `write_conflicts`, in a method of their own
      # so `#manifest_conflicts` stays under `burl-shape`'s 60-line limit:
      # S4's footer chip, S3's notice at the top of the note and where the caret is among the
      # marked lines, and S2's unfolded card, its words row by row and its
      # choices as drawn, so two views can be held to one card.
      private def manifest_conflict_card(j : JSON::Builder) : Nil
        j.field "chip", conflict_chip_text || ""
        j.field "notice", conflict_notice_shown? ? conflict_notice_text : ""
        j.field "notice_position", conflict_notice_position || ""
        j.field "card", @mode == Mode::LineConflict
        j.field "card_rows" { j.array { conflict_card_texts.each { |t| j.string t } } }
        j.field "choices" { j.array { drawn_conflict_choices.each { |c| j.string c.label } } }
      end

      # Plan 185's remark marks, cards and hover, written beside
      # `write_conflicts` by `#manifest_conflicts`. Its own method so that
      # one stays under `burl-shape`'s 60-line limit for a branching def.
      private def manifest_remarks(j : JSON::Builder) : Nil
        # Plan 185 S2a. `marked` is how many remark marks this frame drew
        # and `lines` the file-wide count behind the footer, two numbers
        # on `write_conflicts`' reasoning: asserting only the second
        # passes with the marks on a note nobody is looking at.
        # `hover_row` is the source editor's hovered line (-1 for none),
        # and `plus`/`count` say which of the two hover inks it drew, which
        # a golden shows and only this can name.
        j.field "remarks" do
          j.object do
            j.field "lines", remarked_lines
            j.field "marked", drawn_remark_marks
            j.field "hover_row", body_line_hover || -1
            j.field "plus", drawn_remark_plus?
            j.field "count", drawn_remark_count || 0
            # S2c: each card as drawn -- its line's row, how many remarks
            # it lists, and how many rows it takes.
            j.field "cards" do
              j.array do
                drawn_remark_cards.each do |card|
                  j.object do
                    j.field "row", card.row
                    j.field "remarks", card.remarks
                    j.field "rows", card.h // ROW_HEIGHT
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
