require "json"
require "./crash_report"

module Burl
  module UI
    # Text a person typed that could not be written, because the notebook
    # it belonged to was replaced on disk first (plan 285, A1), or was not
    # at its path (lane-awaysave). Paul ruled on plan 285's
    # replaced-notebook footer review (2026-10-17) that it goes to a plain
    # file, and the footer names the folder. Remarks still being typed when
    # the window closes go here too, since none is written until [add]
    # (BUG KEEPEDITS), and so does typing refused because another program
    # archived the note it was typed into (BUG REFUSEDKEEP, note 822).
    #
    # For a notebook replaced or moved, neither notebook file can take it:
    # the one the window opened is no longer at its path, and the file now
    # there belongs to whatever put it there (`Burl::ReplacedRefused`).
    module Recovered
      # One piece of unwritten text, and what it was: a note's body, its
      # guidance, a title being typed, or a remark.
      record Entry, label : String, text : String

      # Why the text could not be written, which the file's first paragraph
      # says: the notebook was replaced on disk, it was not at its path, or
      # the window closed with remarks being typed (plan 285, BUG KEEPEDITS),
      # which are never written until [add], or another program archived
      # the note (BUG REFUSEDKEEP) or deleted it under an open guidance box
      # (plan 285, GUIDEHIDESTRAND), whose title `archived_title` carries,
      # or a fork's guidance from home was being edited when a drop, a link
      # or a switch took the window (GUIDEHIDESTRAND), or the window closed
      # on a notebook open read-only because a newer burl wrote it or its
      # schema is one this build does not know (plan 285, BUG
      # NEWERQUITLOSS; Paul, REVIEW 1083).
      enum Why
        Replaced
        Away
        Remarks
        Archived
        Deleted
        FromHome
        Newer
        Upgraded
        Unsigned
        NotAdded
        Failed
      end

      # Overrides the folder, for a test that must not write under the
      # person's home, as `CrashReport::DIR_ENV` does for crash reports.
      DIR_ENV = "BURL_UI_RECOVERED_DIR"

      # `Burl::Paths.recovered_dir`: beside the crash reports on Linux,
      # and under Application Support on macOS.
      def self.dir : String
        if override = ENV[DIR_ENV]?.presence
          return override
        end
        Burl::Paths.recovered_dir
      end

      # `dir` with the home folder written `~`, as the footer shows it.
      def self.dir_for_footer : String
        home = Path.home.to_s
        folder = dir
        folder.starts_with?("#{home}/") ? "~#{folder[home.size..]}" : folder
      end

      # Writes the file and returns its path, or nil when it could not be
      # written. Never raises: it runs from the frame, and the window must
      # go on showing the notebook read-only either way.
      #
      # `into` overwrites a file this window already wrote, so an absence
      # that is kept again and again leaves one file (`App#keep_away_edits!`).
      # `why` says which it was, for the file's first paragraph and its
      # name; `archived_title` names the note, and is read only with
      # `Why::Archived`.
      #
      # **A new file never replaces one already there** (BUG KEEPEDITS, K1).
      # Two keeps in one second, by one process, for one notebook used to
      # build the same name, and the second write replaced the first: at a
      # quit while away, the remark drafts were lost to the rename kept a
      # moment later. The name carries `why`, and a name already taken gets
      # a number. Only `into` is ever overwritten.
      def self.write!(notebook : String, entries : Array(Entry), now : Time = Time.local,
                      into : String? = nil, why : Why = Why::Replaced, archived_title : String? = nil) : String?
        folder = dir
        # The kept text is the person's notes, so the folder and its files
        # are theirs alone (plan 2542, ATREST L4).
        Burl::Paths.make_dirs(folder, Burl::Paths::PRIVATE_DIR)
        path = into || fresh_path(folder, "#{CrashReport.stamp(now)}-#{File.basename(notebook, ".burl")}-#{why.to_s.downcase}")
        text = render(notebook, entries, now, why, stranded_wal?(notebook, why), archived_title)
        if into
          # `into` holds text the window no longer has, so a write that fails
          # half way must leave the old file whole: write beside it, then rename.
          temp = "#{path}.tmp"
          begin
            File.write(temp, text, perm: Burl::Paths::PRIVATE_FILE)
            File.rename(temp, path)
          rescue ex
            File.delete?(temp)
            raise ex
          end
        else
          File.write(path, text, perm: Burl::Paths::PRIVATE_FILE)
        end
        path
      rescue error
        STDERR.puts "burl: could not keep the unsaved text: #{error.message}"
        nil
      end

      # A kept copy to offer at the next open (plan SAVEKEEPS slice 4):
      # the file, and the note its text was typed in.
      record Ask, copy : String, note : String?, title : String, at : Time

      ASK_SUFFIX = ".ask"

      # Marks the copy at *path* to be offered. False when the mark could not
      # be written, and the copy is then not offered.
      def self.ask!(path : String, notebook : String, note : String, title : String, at : Time = Time.utc) : Bool
        mark = {notebook: File.expand_path(notebook), note: note, title: title, at: at.to_unix}
        File.write(path + ASK_SUFFIX, mark.to_json, perm: Burl::Paths::PRIVATE_FILE)
        true
      rescue error
        STDERR.puts "burl: could not mark the kept text to be offered: #{error.message}"
        false
      end

      # The copies marked for *notebook*, oldest first. A mark this cannot
      # read, or whose copy is gone, is passed over.
      def self.asks(notebook : String) : Array(Ask)
        wanted = File.expand_path(notebook)
        folder = dir
        return [] of Ask unless Dir.exists?(folder)
        found = Dir.children(folder).select(&.ends_with?(".md#{ASK_SUFFIX}")).compact_map do |name|
          read_ask(File.join(folder, name), wanted)
        end
        found.sort_by! { |ask| {ask.at, ask.copy} }
      rescue File::Error
        [] of Ask
      end

      private def self.read_ask(mark : String, notebook : String) : Ask?
        copy = mark.chomp(ASK_SUFFIX)
        return nil unless File.exists?(copy)
        json = JSON.parse(File.read(mark))
        return nil unless json["notebook"].as_s == notebook
        Ask.new(copy, json["note"].as_s, json["title"].as_s, Time.unix(json["at"].as_i64))
      rescue JSON::ParseException | KeyError | TypeCastError | File::Error
        nil
      end

      # The copy at *path* is not to be offered any more; the copy stays.
      def self.unask!(path : String) : Nil
        File.delete?(path + ASK_SUFFIX)
      rescue File::Error
      end

      # The copy and its mark, once a saved note holds the text.
      def self.remove!(path : String) : Nil
        File.delete?(path)
        unask!(path)
      rescue error : File::Error
        STDERR.puts "burl: could not remove the kept text: #{error.message}"
      end

      private def self.fresh_path(folder : String, stem : String) : String
        path = File.join(folder, "#{stem}.md")
        n = 1
        while File.exists?(path)
          n += 1
          path = File.join(folder, "#{stem}-#{n}.md")
        end
        path
      end

      # Edits committed before the notebook moved, and not yet saved into
      # it, are in the WAL at the old path, and the moved file does not have
      # them: `@db.close` does not checkpoint a database whose file has moved
      # (measured in BUG KEEPEDITS, note 804). Said only when that WAL holds
      # something.
      private def self.stranded_wal?(notebook : String, why : Why) : Bool
        why.away? && File.exists?("#{notebook}-wal") && File.size("#{notebook}-wal") > 0
      end

      # The Markdown, as a string, so a spec can read it without a file.
      def self.render(notebook : String, entries : Array(Entry), now : Time = Time.local, why : Why = Why::Replaced,
                      stranded : Bool = false, archived_title : String? = nil) : String
        String.build do |io|
          io << "# Unsaved text from " << File.basename(notebook) << "\n\n"
          case why
          in Why::Remarks
            io << "burl was closed at " << now.to_s("%Y-%m-%d %H:%M:%S") << " while these remarks were being typed in "
            io << notebook << ". A remark is added to its line only with [add], so burl kept them here and wrote none of them. "
            io << "To add one, open the note, find the line, and add the remark again.\n"
          in Why::Away
            io << notebook << " was not at its path at " << now.to_s("%Y-%m-%d %H:%M:%S")
            io << " (it was moved or deleted), so this text could not be written to it. "
            io << "burl kept it here. If the notebook came back while burl was open, it may be there too.\n"
            if stranded
              io << "\n" << notebook << "-wal holds edits made before the move; put the notebook back at "
              io << notebook << " before opening it elsewhere.\n"
            end
          in Why::Deleted
            io << notebook << %(: the note ") << archived_title << %(" was deleted by another program at )
            io << now.to_s("%Y-%m-%d %H:%M:%S") << ", before this text was written to it. "
            io << "burl kept it here, and wrote it to no note.\n"
          in Why::FromHome
            io << notebook << %(: the guidance of ") << archived_title << %(" comes from home and is read-only )
            io << "in this fork, so this text could not be written to it. Something else took the window at "
            io << now.to_s("%Y-%m-%d %H:%M:%S") << ". burl kept it here, and wrote it to no note.\n"
          in Why::Archived
            io << notebook << %(: the note ") << archived_title << %(" was archived by another program at )
            io << now.to_s("%Y-%m-%d %H:%M:%S") << ", before this text was written to it. "
            io << "burl kept it here, and wrote it to no note.\n"
          in Why::Newer
            # Paul's sentence, verbatim (REVIEW 1083), for both kinds of
            # read-only, as the footer says "written by a newer burl" for both.
            io << notebook << " was written by a newer burl, so burl opened it read-only "
            io << "and could not write this text to it. burl kept it here, and wrote it to no note.\n"
          in Why::Upgraded
            # Paul's sentence (REVIEW 2154, Q2): opened for writing, and a
            # newer burl upgraded the file afterwards (BUG STALEUI, plan 284).
            io << notebook << " was upgraded by a newer burl while it was open, so burl could not "
            io << "write this text to it. burl kept it here, and wrote it to no note.\n"
          in Why::Unsigned
            # Shown to Paul by burl-coordinator (plan 411, F2 residual).
            io << notebook << ": burl was closed at " << now.to_s("%Y-%m-%d %H:%M:%S")
            io << " while ssh-agent could not sign this text, so it was not written to it. "
            io << "burl kept it here, and wrote it to no note.\n"
          in Why::NotAdded
            # ADR-0074 section 3 (REVIEW 2694 item 1, option B): a change that
            # waited for another process's lock, and that the notebook then
            # would not take.
            io << notebook << ": these changes waited while another program was writing to it, and at "
            io << now.to_s("%Y-%m-%d %H:%M:%S") << " burl could not add them. burl kept them here, and added "
            io << "the changes made after them.\n"
          in Why::Failed
            # Plan SAVEKEEPS: written at the first failure, with the window
            # still open and still trying.
            io << notebook << " could not be saved at " << now.to_s("%Y-%m-%d %H:%M:%S")
            io << ", so burl kept this text here too. If a later save landed, it is there.\n"
          in Why::Replaced
            io << notebook << " was replaced on disk by another file at "
            io << now.to_s("%Y-%m-%d %H:%M:%S") << ", before this text was written to it. "
            io << "burl kept it here instead, and wrote it to neither file.\n"
          end
          entries.each do |entry|
            fence = CrashReport.fence_for(entry.text)
            io << "\n## " << entry.label << "\n\n"
            io << fence << '\n' << entry.text
            io << '\n' unless entry.text.ends_with?('\n')
            io << fence << '\n'
          end
        end
      end
    end
  end
end
