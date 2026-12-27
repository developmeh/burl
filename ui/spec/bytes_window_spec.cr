require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/draw_stub"
require "./support/bad_bytes"

# Every kind of note holding a line that is not UTF-8 is drawn. Helpers are
# prefixed `bw_`.

class Burl::UI::App
  def bw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def bw_frames!(steps : String = "") : Nil
    run_script(steps) unless steps.empty?
    3.times do
      update_guarded
      draw_guarded
    end
  end
end

private BW = "a\xFF"

private BW_NOTES = {
  {"markdown", BAD_SEQUENCES.join("\n\n") { |bad| bad_lines(bad).join('\n') }},
  {"todotxt", BAD_SEQUENCES.join('\n') { |bad| bad_lines(bad).join('\n') }},
  {"markdown", "#{BW}\n# #{BW}\n\n- [ ] #{BW}\n\nsee [[#{BW}]] [#{BW}](#{BW})\n"},
  {"markdown", "## T #{BW}\n\n| h | #{BW} |\n| - | - |\n| 1 | #{BW} |\n"},
  {"markdown", "## B {board: A}\n\n- [ ] #{BW} col:A\n- [ ] b col:A\n"},
  {"markdown", "## Q #{BW} {single}\n\n- [ ] #{BW}\n- [ ] b\n"},
  {"todotxt", "#{BW}\nbuy +#{BW} @#{BW} due:#{BW}\n(A) milk +home"},
  {"plain", "#{BW}\n[[#{BW}]]"},
  {"richtext", "#{BW}\n**#{BW}**"},
  {"code", "#{BW}\n# #{BW}"},
  {"view", "#{BW}\n#{BW}"},
  {"recipe", "#{BW}\nTasks of [[#{BW}]] as t\n  #{BW}"},
}

# Runs the frames, adding to *failed* what went wrong.
private def bw_try(failed : Array(String), name : String, &) : Nil
  yield
rescue ex
  trace = ex.backtrace.find(&.includes?("burl")).to_s
  failed << "#{name}: #{ex.class} #{ex.message.to_s.scrub[0, 100]} at #{trace}"
end

private def bw_app(format : String, body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plain first", "text", format: "markdown")
        note = notes.create(nil, format == "plain" ? BW : "Bytes", body, format: format)
        notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, BW)
        notes.attachments.add(note.id, "#{BW}.txt", "hi".to_slice)
        db.save
        yield notes, db, note
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a note holding a line that is not UTF-8" do
  it "is drawn, whichever kind it is" do
    failed = [] of String
    BW_NOTES.each_with_index do |(format, body), i|
      bw_app(format, body) do |notes, db, note|
        {"", "tasks", "search"}.each do |step|
          bw_try(failed, "#{i} #{format} not shown #{step}") do
            Burl::UI::App.new(notes, db).spec_without_queue!.bw_frames!(step)
          end
        end
        bw_try(failed, "#{i} #{format} shown") do
          app = Burl::UI::App.new(notes, db).spec_without_queue!
          app.bw_select!(note.id)
          app.bw_frames!
        end
        notes.find(note.id).not_nil!.body.to_slice.should eq(body.to_slice)
      end
    end
    failed.should eq([] of String)
  end
end
