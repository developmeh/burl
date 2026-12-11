require "./finder"

module Muta
  module Sites
    # A site that cannot be applied to the text it names: its token is not
    # on the line as code, or its line is not the shape its operator edits.
    class NotApplied < Exception; end

    # Applies one site to a file's text, through the same `CodeMask` the
    # finder reads. So a site exists exactly when it can be applied, and
    # an edit can never land inside a literal (mutation/mutate.awk).
    module Apply
      NUM_VALUE = /=[ \t]*-?[0-9][0-9_]*/

      # The whole file with the site applied. Lines keep their newlines,
      # and an EARLY_EXIT deletes its line.
      def self.apply(source : String, site : Site, flags : Flags = Flags.new) : String
        apply(source, CodeMask.build(source, flags, site.path), site)
      end

      # The same, with the file's mask already built, so a caller applying
      # every site of a file parses it once.
      def self.apply(source : String, mask : CodeMask, site : Site) : String
        index = site.line - 1
        unless 0 <= index < mask.lines.size
          raise NotApplied.new("#{site}: the file has #{mask.lines.size} lines")
        end
        raw = mask.lines[index]
        lines = mask.lines.dup
        case site.op
        when "EARLY_EXIT"
          unless mask.masks[index].matches?(Finder::EARLY_EXIT)
            raise NotApplied.new("#{site}: the line does not open with return, next or break")
          end
          lines.delete_at(index)
        when "NUM_LITERAL"
          m = raw.match(NUM_VALUE) || raise NotApplied.new("#{site}: no integer after `=`")
          value = m[0].sub(/^=[ \t]*/, "").delete('_').to_i128? ||
                  raise NotApplied.new("#{site}: #{m[0]} does not fit in 128 bits")
          lines[index] = m.pre_match + "= #{value + 1}" + m.post_match
        else
          tok, want = site.occurrence
          replacement = Operators::REPLACEMENT[tok]? || raise NotApplied.new("#{site}: #{tok} is not in operator set #{OPERATOR_SET}")
          at = Operators.find(mask.masks[index], raw, tok, want) ||
               raise NotApplied.new("#{site}: token not found outside literals")
          bytes = raw.to_slice
          lines[index] = String.new(bytes[0, at - 1]) + replacement + String.new(bytes[at - 1 + tok.bytesize..])
        end
        joined = lines.join('\n')
        source.ends_with?('\n') && !lines.empty? ? joined + '\n' : joined
      end

      # Whether an edit landed on the site's line, read off the difference
      # between the file before and after: an identity check, not a shape
      # check, because a mutant applied to the wrong line and scored under
      # the right one is the silent kind of wrong (mutation/lib.sh,
      # mut_assert_landed). Nil when it landed, else the reason in the
      # bash tool's words: NO-files:0, NO-shape:<added>/<deleted>,
      # NO-line:<line>.
      #
      # The line is the OLD side's: an EARLY_EXIT deletes its line, so the
      # new side names the line before it.
      def self.not_landed(before : String, after : String, site : Site) : String?
        old_lines = before.split('\n')
        new_lines = after.split('\n')
        p = 0
        while p < old_lines.size && p < new_lines.size && old_lines[p] == new_lines[p]
          p += 1
        end
        s = 0
        while s < old_lines.size - p && s < new_lines.size - p && old_lines[old_lines.size - 1 - s] == new_lines[new_lines.size - 1 - s]
          s += 1
        end
        deleted = old_lines.size - p - s
        added = new_lines.size - p - s
        return "NO-files:0" if deleted == 0 && added == 0
        want = site.op == "EARLY_EXIT" ? {0, 1} : {1, 1}
        return "NO-shape:#{added}/#{deleted}" unless {added, deleted} == want
        at = p + 1
        return nil if at == site.line
        # Deleting one of a run of identical lines reads as deleting the
        # last of them; any line of the run is the same edit.
        if deleted == 1 && site.line < at && (site.line - 1...at).all? { |i| old_lines[i] == old_lines[at - 1] }
          return nil
        end
        "NO-line:#{at}"
      end
    end
  end
end
