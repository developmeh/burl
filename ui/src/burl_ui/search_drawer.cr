require "burl-backend/burl"

module Burl
  module UI
    # What the search drawer *says* and how its controls move the query
    # (tickets #496 and #499): the labels on the toggles, the scope
    # chips, and the typed `in:` escape hatch's grammar. Drawing it is
    # `app_search.cr`'s job (`App#draw_search_drawer`); deciding it is
    # here.
    #
    # Its own raylib-free module, on `find.cr`/`task_list.cr`'s
    # precedent and for their reason: `checks.burl-ui-spec` runs with no
    # display, so the grammar of `in:` and the rule that a kind cannot
    # be toggled off when it is the last one are ordinary specs rather
    # than a photograph.
    #
    # ## The query is `Burl::Search::Query`, and this file never keeps a
    # ## second one
    #
    # Every control here is a function from a `Query` to a `Query`. The
    # drawer holds one query and the controls rewrite it, so what the
    # engine runs and what the drawer shows cannot be two things -- the
    # rule `app_tasks.cr` keeps for its filter, one level down. The
    # match modes are exactly `Search::Match`'s members and nothing is
    # added for the reference's toggle trio (note 81 §3 adopted four
    # kinds and a match mode, not case or whole-word); a toggle the
    # engine has no word for would be a second vocabulary.
    #
    # ## Scope is held by stable id
    #
    # A chip is a `Search::Place`, and a `Place` is a `stable_id`. That
    # is #491's model and it is why a rename cannot break a scope and a
    # delete is a `(gone)` chip rather than a failure: the chip names the
    # note, not its title, and the title is looked up when it is drawn.
    # `in:` is the typed escape hatch (#499): comma-separated names,
    # resolved exactly as `[[links]]` are, a leading `-` for exclude.
    # Exclusion is otherwise a chip's right-click and nothing else --
    # Paul, 2026-09-07 -- so there is no verb for it here beyond
    # `.toggle_exclude`.
    module SearchDrawer
      # `enter  esc`, the panel-header hint the find panel and the task
      # list already spell. ASCII, for `task_list.cr`'s reason.
      HINT = "enter  esc"

      FIND_LABEL = "Find"
      IN_LABEL   = "in:"
      # What an unresolved scope chip says. The place is still held --
      # a note that comes back through a drain is in scope again -- and
      # the chip says why nothing is being searched there.
      GONE_LABEL = "(gone)"

      # The kind toggles, in `Query::ALL_KINDS`' order, and their words.
      def self.kind_label(kind : Search::Kind) : String
        case kind
        in .titles? then "titles"
        in .body?   then "body"
        in .tasks?  then "tasks"
        in .tags?   then "tags"
        end
      end

      def self.match_label(match : Search::Match) : String
        case match
        in .text?   then "text"
        in .regexp? then "regex"
        end
      end

      # `lines 1`, or `lines -` where the control does not apply (kinds
      # = tasks alone, §14 Q3): the number is still held and comes back
      # when a document kind is switched on, so the label says the
      # control is inert rather than that the value is zero.
      def self.lines_label(query : Search::Query) : String
        query.context_lines_apply? ? "lines #{query.context_lines}" : "lines -"
      end

      # Flip one kind. **Refuses to empty the set**: a query with no
      # kinds runs over nothing and the drawer would show four dark
      # toggles with no way to read which one to press, so the last lit
      # kind stays lit and the click is a no-op.
      def self.toggle_kind(query : Search::Query, kind : Search::Kind) : Search::Query
        kinds = query.kinds.dup
        if kinds.includes?(kind)
          return query if kinds.size == 1
          kinds.delete(kind)
        else
          kinds << kind
        end
        query.copy_with(kinds: kinds)
      end

      def self.step_match(query : Search::Query) : Search::Query
        query.copy_with(match: query.match.text? ? Search::Match::Regexp : Search::Match::Text)
      end

      # Cycle the context-line count through 0..2, wrapping -- the shape
      # every stepping action in this app has. A no-op while the control
      # is greyed, so a scripted `search-lines-next` cannot move a value
      # the person cannot see.
      def self.step_lines(query : Search::Query, delta : Int32 = 1) : Search::Query
        return query unless query.context_lines_apply?
        span = Search::MAX_CONTEXT_LINES - Search::MIN_CONTEXT_LINES + 1
        next_lines = Search::MIN_CONTEXT_LINES +
                     (query.context_lines - Search::MIN_CONTEXT_LINES + delta) % span
        query.copy_with(context_lines: next_lines)
      end

      # What the typed `in:` field parsed to: the places that resolved,
      # and the names that did not, for the drawer to say so.
      record Parsed, places : Array(Search::Place), unknown : Array(String)

      # The `in:` grammar. Comma-separated, whitespace trimmed, empty
      # entries dropped, a leading `-` excludes. Each name goes to the
      # block, which answers a `stable_id` or nil -- `Notes#resolve_title`
      # through the caller, so a name resolves exactly as a `[[link]]`
      # does and this file holds no second opinion about titles.
      def self.parse_scope(text : String, & : String -> String?) : Parsed
        places = [] of Search::Place
        unknown = [] of String
        text.split(',').each do |entry|
          name = entry.strip
          next if name.empty?
          exclude = name.starts_with?('-')
          name = name[1..].strip if exclude
          next if name.empty?
          if id = yield name
            places << Search::Place.new(stable_id: id, exclude: exclude)
          else
            unknown << name
          end
        end
        Parsed.new(places, unknown)
      end

      # The chip's text: the title, `-` in front when excluded, or
      # `(gone)` when the id resolves to nothing any more.
      def self.chip_label(title : String?, exclude : Bool) : String
        (exclude ? "-" : "") + (title || GONE_LABEL)
      end

      # Add a place, keeping an existing exclusion on the same id -- the
      # query's own normalisation says exclude wins when both are given,
      # so `Search in X...` on a note already excluded leaves it
      # excluded rather than silently flipping it.
      def self.with_place(query : Search::Query, stable_id : String) : Search::Query
        query.copy_with(scope: query.scope + [Search::Place.new(stable_id: stable_id)])
      end

      def self.with_places(query : Search::Query, places : Array(Search::Place)) : Search::Query
        query.copy_with(scope: query.scope + places)
      end

      # The chip's right-click (#499): include becomes exclude and back.
      def self.toggle_exclude(query : Search::Query, stable_id : String) : Search::Query
        scope = query.scope.map do |place|
          place.stable_id == stable_id ? Search::Place.new(stable_id: place.stable_id, exclude: !place.exclude) : place
        end
        query.copy_with(scope: scope)
      end

      # --- #364's tag chips ---------------------------------------------
      #
      # `Query#tags` has been a complete engine feature since #491 --
      # include, exclude, occurrence highlighting, the AND-across-kinds
      # and OR-within-a-kind rule `Search.chips_pass?` implements -- with
      # **no way to reach it from the app**. Nothing in `ui/src`
      # constructed a `Search::Tag` before #364. These two are the way in.
      #
      # Beside the place mutators above rather than in a file of their
      # own, because they are the same shape over the query's other chip
      # list, and a second home would be a second set of conventions for
      # `copy_with` on one struct.

      # Add a tag chip. Idempotent by construction: `Query` normalises
      # `tags` deduped by `{kind, name}`, so clicking the same token
      # twice is the same query and costs nothing -- which is why the
      # gesture needs no "already filtered?" test at the call site.
      def self.with_tag(query : Search::Query, tag : Search::Tag) : Search::Query
        query.copy_with(tags: query.tags + [tag])
      end

      # Remove one, by identity rather than by object: the chip drawn is
      # rebuilt from the query every frame, so the `x` that removes it
      # has only `{kind, name}` to name it by.
      def self.without_tag(query : Search::Query, kind : Search::TagKind,
                           name : String) : Search::Query
        query.copy_with(tags: query.tags.reject { |tag|
          tag.kind == kind && tag.name == name
        })
      end

      def self.without_place(query : Search::Query, stable_id : String) : Search::Query
        query.copy_with(scope: query.scope.reject { |place| place.stable_id == stable_id })
      end

      # Backspace in an empty `in:` field takes the last chip, the way
      # a tag editor does. "Last" is the query's normalised order, which
      # is by id -- stable across a redraw, which is what matters for a
      # key that can repeat.
      def self.without_last_place(query : Search::Query) : Search::Query
        return query if query.scope.empty?
        without_place(query, query.scope.last.stable_id)
      end

      # The drawer's one line of status: what the last run said, or
      # what stops the next one. Empty before anything has run.
      def self.status(document : Search::Document?, unknown : Array(String)) : String
        unless unknown.empty?
          return "no note named #{unknown.map(&.inspect).join(", ")}"
        end
        return "" unless document
        if reason = document.error
          return reason
        end
        parts = [] of String
        if header = document.header
          parts << header
        end
        if text = document.empty_text
          parts << text
        elsif document.hit_count > 0
          n = document.hit_count
          parts << "#{n} hit#{n == 1 ? "" : "s"} in #{document.note_count} note#{document.note_count == 1 ? "" : "s"}"
        end
        if skipped = document.skipped_text
          parts << skipped
        end
        parts.join(" - ")
      end
    end
  end
end
