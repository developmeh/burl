require "./import_attachments"

module Burl
  module Import
    private class Pass
      # Whether `change` did nothing to its note but take files off it that
      # another note of the same side holds, outside Deleted. That is read
      # as a move of the note is: no edit, so a deletion of the note stands.
      # Every other change still beats a deletion (ADR-0054). `elsewhere`
      # answers, for that side, whether a note other than the first has
      # these contents.

      private def moved_off?(change : Merkle::Diff::Change, elsewhere : String, String -> Bool) : Bool
        base, other = change.base, change.other
        return false unless base && other && change.fields.includes?("attachments")
        return false unless change.fields.all?(&.in?("attachments", "parent", "sort_key"))
        was, now = named_contents(base.attached), named_contents(other.attached)
        return false unless base.attached.shortcuts == other.attached.shortcuts && (now - was).empty?
        gone = was - now
        !gone.empty? && gone.all? { |(_, digest)| elsewhere.call(change.stable_id, digest) } # rule:movedoff
      end

      private def named_contents(attached : Merkle::Attached) : Array({String?, String})
        attached.files.map { |f| {f.filename.as(String?), f.content_hash} } +
          attached.linked.map { |l| {l.name.as(String?), l.content_hash} }
      end

      private def theirs_elsewhere(sid : String, digest : String) : Bool
        @source.attachments.any? do |other, rows|
          other != sid && rows.any?(&.digest.==(digest)) &&
            !under_deleted?(other) { |at| @source.notes[at]?.try(&.parent_stable_id) }
        end
      end

      private def mine_elsewhere(sid : String, digest : String) : Bool
        parents = Notes.parent_pairs(@conn).to_h
        Import.attachment_rows(@conn, "main").any? do |other, rows|
          other != sid && rows.any?(&.digest.==(digest)) && !under_deleted?(other) { |at| parents[at]? }
        end
      end

      private def under_deleted?(sid : String, & : String -> String?) : Bool
        at = sid.as(String?)
        while at
          return true if at == Deleted::SECTION_STABLE_ID
          at = yield at
        end
        false
      end
    end
  end
end
