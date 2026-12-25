# The search and notebook topics (plan 1689). Topic text for `burl_help`; see help_topics.cr.
module Burl
  module MCP
    module HelpText
      SEARCH_NOTEBOOK = {
        "search" => <<-'TEXT',
          burl_search_query: the long form.

          Run one structured search: text, tags, contexts, key:value pairs,
          priorities, which kinds of line to look at, which subtrees to look in,
          and any/all grouping. This is the engine behind burl's own search drawer
          -- burl_search is the older, simpler tool over titles and bodies, and
          this is the one that can filter. EXECUTED, NEVER STORED: nothing here
          writes, and no note appears in the database as a result of calling it.
          Ask burl_search_vocabulary first for the words this file actually uses.

          TWO ANSWERS, because a query asks two questions. notes lists the notes
          that matched, as {id, title}. tasks lists the TASK LINES that matched, in
          burl_task_list's row shape -- so a row here is addressed by the same
          note_id and line that burl_task_complete, burl_task_edit,
          burl_task_delete and burl_task_move take. A note whose task matched
          appears in BOTH lists: notes says which notes the query found, tasks says
          which of their lines did. A line only reaches tasks if it matched AS a
          task, which is what the default kinds do -- narrow kind to body alone and
          a task line that matches is a note hit with no row, because you asked
          about lines and not about tasks.

          EVERY FILTER VALUE IS A TOKEN, spelled the way burl's own saved views
          spell it, so a query run here can be kept as a view unchanged: tag takes
          +project or @context, pair takes key:value, prio takes (A), and a leading
          - excludes instead of requiring -- so "-@home" means not at home. The key
          says which member a token must be: prio:+work is rejected rather than
          quietly read as a tag. in takes +<stable_id> to search that note and
          everything under it, or -<stable_id> to exclude that subtree; a stable id
          names the same note after a sync, which a note id does not.

          HOW TERMS COMBINE: passed loosely in tag/pair/prio, terms of the same
          kind are OR'd and the kinds are AND'd -- two projects means either
          project, a project and a context means both. group is the explicit form
          for anything else: each group joins its own terms with any or all, and
          the groups are AND'd with each other. There is ONE level and no nesting,
          so an OR of ANDs cannot be expressed and is not silently approximated.
          kind chooses what the find text is compared against: titles, body (every
          line), tasks (task lines by their whole text) or tags (task lines by
          their +project and @context tokens only, so "home" finds +home and not
          "buy home insurance"). Omit for all four.

          QUESTIONS ARE A FIFTH KIND, NOT A DEFAULT: kind ["questions"] matches the
          heading line of every burl question (a heading ending {single} or
          {multi}), reported in lines with the reason questions. A question state
          narrows it, written as a group term: ?open keeps unanswered questions,
          ?done answered or invalid ones, and ?stale ones closed as stale -- e.g.
          group [{"join":"all","terms":["?open"]}]. tag, pair and prio reject a
          state term. A state term turns the questions kind on, as typing ?open
          does in burl's search drawer, and query echoes kind:questions when it
          did. Tag, pair and priority filters always restrict to task lines
          whatever kind says, because they are task vocabulary. A query needs
          something to look for -- find, or at least one tag, pair, prio or group
          term. kind, in, match, case and lines narrow a search and are not one, so
          a call carrying only those is rejected rather than answered with an empty
          result you would read as "nothing matches". query echoes back what your
          arguments became, as the clause lines a saved view carries. searched and
          total say how many notes the scope let this look at out of how many the
          file holds, and skipped names a scope entry whose note is gone -- the
          search ran on what was left. widenings appear only when nothing matched:
          each is a relaxation that WAS RUN, with the hits it would really find.

          CONFLICTS ARE A SIXTH KIND, NOT A DEFAULT: kind ["conflicts"] lists every line
          with an unanswered write conflict, reported in lines with the reason
          conflicts and its context lines. Like questions it is a search alone, with
          no find; with find it keeps only the conflicted lines that match. Tag, pair
          and prio filters restrict to task lines, so a query carrying them lists no
          conflicts. Reading a conflict is all this does: answering one stays the
          owner's, in burl.

          THE LISTINGS ARE burl_task_list's, FIELD FOR FIELD: notes is an object
          {count, offset, truncated, notes}, and the matched task lines arrive as
          the same two lists that tool answers with -- open and done, each {count,
          offset, truncated, tasks}, done carrying no rows and a requested false
          unless you pass include_done true. offset and limit page all three the
          same way, and fingerprint is the same guard: a digest of the task lines
          this call matched, comparable only between calls whose query arguments
          are identical. notes is the QUERY's answer and include_done does not
          narrow it, so a note whose only task hits are completed lines still
          appears there with no rows in open -- done.count is what explains that,
          and the drawer running the same query shows the same notes. The caps are
          on the listings and not on the search, so a row in open can name a note
          the cut notes list did not reach -- raise limit, page with offset, or
          narrow the query rather than reading that as an inconsistency.

          AND lines IS THE MATCHING TEXT ITSELF: the same envelope again, reporting
          how many lines, context too, and carrying none of them until you pass
          include_lines true. A row is {note_id, line, text, reasons, heading,
          heading_level}, addressed by the same note_id and line every task tool
          takes, so a hit can be read and then edited with no second lookup.
          reasons is empty on a context line -- the lines argument decides how many
          of those sit either side of a hit. heading is the markdown heading the
          line sits under, from the parser rather than from a search for #, and it
          is null when there is none to name: before the first heading, or in a
          note that is not markdown.

          `burl_search_query` runs a structured search — tags, contexts,
          `key:value` pairs, priorities — and stores nothing. That is the
          one to reach for when you need a slice of this notebook for an
          answer. `burl_view_create` keeps such a query as a permanent
          note, and it is for when the **person has asked** for a slice to
          be kept, not for making your own next query easier.
          TEXT
        "notebook" => <<-'TEXT',
          Links, deletion, attachments and text.

          To hand the person a note, give its link,
          `burl://note/<stable_id>` -- `burl_note_read` returns it as
          `link` -- and burl opens that note when they follow it. For one
          line, append `#` and that line's `stable_id` from `blocks`:
          `burl://note/<stable_id>#<line stable_id>`. Build it from a
          `stable_id`, never the integer `id`, which means nothing in
          another copy of the notebook.

          Deleting a note moves it and its entire subtree into the Deleted
          section, read-only, until the person empties it in burl.
          `burl_note_restore` with the note's `id` puts it back where it
          was. An agent never deletes for good. A `notes` and `blocks` payload from
          an older burl_note_delete, whose rows were really removed, is
          reinserted with its ids, parents, bodies and styling; without
          `blocks` the lines come back with new identities, and a live note
          whose parent was archived since is rejected, restoring nothing.

          Notes can also carry attached files, which appear in no body and
          in no other tool: `burl_attachment_list` is the only way to see
          them. `burl_attachment_delete` has no undo at all — it returns no
          bytes, and nothing here can read an attachment's bytes back out,
          so a file removed from the database is gone.

          Write note text in plain ASCII: no emoji, and use `-`, `--` or
          the word "to" rather than em/en dashes. The owner's display
          covers only a small punctuation set beyond ASCII, and an emoji
          has no glyph there at all — either way the character draws as a
          missing-glyph box on their screen even though the file stores it
          correctly.
          TEXT
      }
    end
  end
end
