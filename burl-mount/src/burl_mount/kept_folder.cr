require "./names"
require "./not_saved"
require "./tree"

module Burl
  module Mount
    # `_not-saved/` at the top of a `--write` mount: the texts nothing took,
    # read-only, each under its note's title and the time. The folder is there
    # only while it holds something.
    module KeptFolder
      NAME = "_not-saved"

      # In place of a version in the read log: what was opened is none.
      VERSION = "not-saved"

      # The bytes a title may take in a name, leaving room for the time.
      TITLE_BYTES = 200

      # The texts under their names, oldest first. A note that is gone is
      # named by its id.
      def self.files(texts : Array(NotSaved::Text), tree : Tree) : Array({String, NotSaved::Text})
        taken = Set(String).new
        texts.sort_by(&.at).map do |text|
          title = tree.note(text.note).try { |note| Names.stem(note.title, TITLE_BYTES) } || text.note
          base = "#{title} #{text.at.to_utc.to_s("%Y-%m-%dT%H%M%SZ")}"
          name = "#{base}.txt"
          count = 1
          while taken.includes?(name)
            name = "#{base} #{count += 1}.txt"
          end
          taken << name
          {name, text}
        end
      end
    end
  end
end
