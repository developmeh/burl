module Burl
  module Recipe
    class Run
      class VerbsHost
        # The fields a value does not carry itself (`BurlRecipe::Fields`;
        # SPEC 1, *The fields of each type*): a note's, and what kind of
        # file an attachment is and the day it was added. A heading's `text`
        # is what stands under it now.
        def field(value : BurlRecipe::Run::Value, name : String) : BurlRecipe::Run::Value
          case value
          when Int64
            note_field(value, name)
          when BurlRecipe::Run::Attached
            attached_field(value, name)
          when BurlRecipe::HeadingItem
            name == "text" ? heading_text(value) : super
          else
            super
          end
        end

        # A field the note has nothing for is empty, as a task's part is.
        # A note at the top level has no parent to give, which stops the
        # step that asks.
        private def note_field(id : Int64, name : String) : BurlRecipe::Run::Value
          if name == "updated" && (pages = @notes.pages)
            # A preview writes nothing: a note an earlier step changed would
            # be changed today.
            return day_of(Time.utc.to_rfc3339(fraction_digits: 3)) if pages.is_a?(Verbs::PreviewPages) && pages.changed?(id)
            # The day a note was changed is known once it is written.
            pages.land unless pages.is_a?(Verbs::PreviewPages)
          end
          note = @notes.find(id) || raise BurlRecipe::Refused.new("No note with id #{id}")
          case name
          when "title"     then note.title
          when "link"      then "[[#{note.title}::#{note.stable_id}]]"
          when "path"      then @notes.ancestors(id).map(&.title).join(" > ")
          when "format"    then note.format
          when "status"    then status_of(note)
          when "created"   then day_of(note.created_at)
          when "updated"   then day_of(note.updated_at)
          when "parent"    then note.parent_id || raise BurlRecipe::Refused.new("#{note.title} is at the top level, so it has no parent")
          when "icon"      then note.icon || ""
          when "extension" then note.extension || ""
          else                  raise BurlRecipe::Refused.new("a note has no #{name}")
          end
        end

        private def status_of(note : Note) : String
          return "deleted" if Deleted.deleted?(@notes, note.id)
          note.archived? ? "archived" : "live"
        end

        private def attached_field(file : BurlRecipe::Run::Attached, name : String) : BurlRecipe::Run::Value
          found = @notes.attachments.list(file.note).find(&.filename.== file.filename) ||
                  raise BurlRecipe::Refused.new("#{file.filename} is no longer on #{title(file.note) || "note #{file.note}"}")
          case name
          when "type"  then found.mime || ""
          when "added" then day_of(found.created_at)
          else              raise BurlRecipe::Refused.new("an attachment has no #{name}")
          end
        end

        # The day an instant falls on, on this computer, as `{today}` is.
        private def day_of(at : String) : String
          Time.parse_rfc3339(at).to_local.to_s("%Y-%m-%d")
        rescue Time::Format::Error
          ""
        end
      end
    end
  end
end
