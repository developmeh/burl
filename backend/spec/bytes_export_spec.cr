require "./spec_helper"
require "./support/bad_bytes"

# A published site over notes that are not UTF-8 is UTF-8 throughout, and its
# links are pointed at its files as any other's. Helpers are prefixed `bx_`.

describe "a published site over bytes that are not UTF-8" do
  it "is UTF-8, with its attachment link rewritten" do
    BAD_SEQUENCES.each do |bad|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = "# H#{bad}\n\n[see#{bad}](a#{bad}b) [file#{bad}](f.txt \"t#{bad}\") ![i](f.txt)\n\n#{bad_lines(bad).join('\n')}"
        note = notes.create(nil, "T#{bad}", body, format: "markdown")
        notes.attachments.add(note.id, "f.txt", "hi".to_slice)
        notes.attachments.add(note.id, "n#{bad}.txt", "hi".to_slice)
        with_scratch_path(".bytes-site") do |directory|
          Burl::HtmlExport.write([notes.find(note.id).not_nil!], directory, "S#{bad}", {} of String => Burl::HtmlExport::EmbeddedLine,
            nil, {note.id => notes.attachments.list(note.id)}) { |_, io| io << "hi" }
          Dir.glob("#{directory}/**/*").each do |path|
            {path.to_slice, path.valid_encoding?}.should eq({path.to_slice, true})
            next if File.directory?(path) || !path.ends_with?(".html")
            {path, File.read(path).valid_encoding?}.should eq({path, true})
          end
          page = File.read(Dir.glob("#{directory}/notes/*.html").first)
          page.should contain("#{note.id}-files/f.txt")
          page.should_not contain(%(="f.txt"))
        end
        notes.find(note.id).not_nil!.body.to_slice.should eq(body.to_slice)
      end
    end
  end
end
