module Burl
  # The one spelling of a `burl://note` link (plan 187): the note by its
  # `stable_id`, and optionally one line of it by that line's.
  #
  # The grammar is burl-ui's -- `Burl::UI::NoteRef.parse` reads it, and
  # `NoteRef.link` spells it through this -- and it lives here so the
  # backend's writers of it (burl-mcp's `link`, a moved attachment's
  # reference) cannot drift from what burl follows. A copy in each place
  # is two spellings of one grammar, which is the failure
  # `ui/spec/note_link_spec.cr` exists to catch.
  #
  # `stable_id`, never the integer id, for `NoteRef.link`'s reason: the
  # 32-hex id is the identity that travels between copies of a notebook,
  # and a link is worth having exactly when it leaves the machine that
  # made it.
  module NoteLink
    PREFIX = "burl://note/"

    def self.for(note_stable_id : String, line_stable_id : String? = nil) : String
      line_stable_id ? "#{PREFIX}#{note_stable_id}##{line_stable_id}" : "#{PREFIX}#{note_stable_id}"
    end
  end
end
