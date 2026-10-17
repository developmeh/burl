require "./crash_report"

module Burl
  module UI
    # Text a person typed that could not be written, because the notebook
    # it belonged to was replaced on disk first (plan 285, A1), or was not
    # at its path (lane-awaysave). Paul ruled on plan 285's
    # replaced-notebook footer review (2026-10-17) that it goes to a plain
    # file, and the footer names the folder.
    #
    # Neither notebook file can take it: the one the window opened is no
    # longer at its path, and the file now there belongs to whatever put
    # it there (`Burl::ReplacedRefused`).
    module Recovered
      # One piece of unwritten text, and what it was: a note's body, its
      # guidance, or a title being typed.
      record Entry, label : String, text : String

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
      # `away` says the notebook was moved or deleted rather than replaced.
      def self.write!(notebook : String, entries : Array(Entry), now : Time = Time.local,
                      into : String? = nil, away : Bool = false) : String?
        folder = dir
        Dir.mkdir_p(folder)
        path = into || File.join(folder, "#{CrashReport.stamp(now)}-#{File.basename(notebook, ".burl")}.md")
        File.write(path, render(notebook, entries, now, away))
        path
      rescue error
        STDERR.puts "burl: could not keep the unsaved text: #{error.message}"
        nil
      end

      # The Markdown, as a string, so a spec can read it without a file.
      def self.render(notebook : String, entries : Array(Entry), now : Time = Time.local, away : Bool = false) : String
        String.build do |io|
          io << "# Unsaved text from " << File.basename(notebook) << "\n\n"
          if away
            io << notebook << " was not at its path at " << now.to_s("%Y-%m-%d %H:%M:%S")
            io << " (it was moved or deleted), so this text could not be written to it. "
            io << "burl kept it here. If the notebook came back while burl was open, it may be there too.\n"
          else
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
