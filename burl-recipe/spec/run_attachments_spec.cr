require "./spec_helper"

# Plan 430, RL8 unit 5: `Attachments of {n: note}` gives a note's attached
# files as a list, each carrying the note it is on, so a person's own verb
# goes through them one at a time (slice example 3, AC 11). Each example
# says what was predicted.
#
# Notes by id, each with its files in the order the note lists them, and
# one built-in, attachment.move, which moves a file from one note to the
# end of another's list. A file whose name holds "stuck" cannot move. A
# write window puts every note's files back when its block raises, as the
# backend's does.
private class FilesHost < BurlRecipe::Run::Host
  getter titles = {} of Int64 => String
  getter files = {} of Int64 => Array(String)
  getter windows = 0

  def initialize(notes : Hash(String, {Int64, Array(String)}))
    notes.each do |title, (id, names)|
      @titles[id] = title
      @files[id] = names
    end
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    raise BurlRecipe::Refused.new("#{title(note)} cannot be read as #{kind}") unless kind.attachments?
    BurlRecipe::Attachments.new(@files[note].map { |name| BurlRecipe::Run::Attached.new(note, name) })
  end

  def verb?(verb : String) : Bool
    verb == "attachment.move"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    file, from, to = args["file"].as_s, args["note"].as_i64, args["to"].as_i64
    raise BurlRecipe::Refused.new("#{file} cannot move") if file.includes?("stuck")
    raise BurlRecipe::Refused.new("#{title(from)} has no #{file}") unless @files[from].includes?(file)
    BurlRecipe::Preview.new([BurlRecipe::Change.new(to, "attachment", nil, file)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    file, from, to = args["file"].as_s, args["note"].as_i64, args["to"].as_i64
    raise BurlRecipe::Refused.new("#{file} cannot move") if file.includes?("stuck")
    raise BurlRecipe::Refused.new("#{title(from)} has no #{file}") unless @files[from].includes?(file)
    @files[from].delete(file)
    @files[to] << file
    data = {"file" => file, "from" => from, "to" => to}
    BurlRecipe::Done.new(to, JSON.parse({"wrote" => {to.to_s => "h"}, "data" => data}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    data = undo["data"]
    file, from, to = data["file"].as_s, data["from"].as_i64, data["to"].as_i64
    @files[to].delete(file)
    @files[from] << file
    @files[from].sort!
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    @windows += 1
    saved = @files.transform_values(&.dup)
    begin
      yield
    rescue ex
      @files = saved
      raise ex
    end
  end

  def result_slot(verb : String) : String?
    nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    @titles.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    @titles[note]?
  end

  def child(parent : Int64?, title : String) : Int64?
    nil
  end

  def attachment_slots(verb : String) : {String, String}?
    {"note", "to"}
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def files_host(inbox = ["a.png", "b.png"]) : FilesHost
  FilesHost.new({"Inbox" => {1_i64, inbox}, "Screenshots" => {2_i64, [] of String}})
end

private def files_vocabulary(host : FilesHost, verbs : Array({Int64, String, String})) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  move = BurlRecipe::Signature.new("Move attachment {file: attachment} of {note: note} to {to: note}",
    "attachment.move", BurlRecipe::Kind::Attachment, BurlRecipe::Origin::BuiltIn)
  BurlRecipe::Vocabulary.new(verbs, resolve, [move])
end

private def files_run(host : FilesHost, verbs : Array({Int64, String, String}), body : String) : BurlRecipe::Run
  vocabulary = files_vocabulary(host, verbs)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  steps = BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil)
  BurlRecipe::Run.new(host, steps, Time.utc(2026, 12, 20))
end

# Slice example 3's verb, as written there.
private FILES_MOVE_EACH = {
  7_i64, "Move each of",
  "Verb: Move each of {file: attachment} to {dest: note}\n" \
  "  Doc: Moves one file to a note.\n" \
  "  file: the file, with the note it is on\n" \
  "  dest: where it goes\n" \
  "  Move attachment file of [[Inbox]] to dest\n" \
  "\n" \
  "Verb: Move each of {files: attachments} to {dest: note}\n" \
  "  Doc: Moves the first file, then goes on with the rest.\n" \
  "  files: the files left\n" \
  "  dest: where they go\n" \
  "  Decompose files as file and others\n" \
  "  Move each of file to dest\n" \
  "  Move each of others to dest\n" \
  "\n" \
  "Verb: Move each of {files: no attachments} to {dest: note}\n" \
  "  Doc: No file is left.\n" \
  "  files: the empty list\n" \
  "  dest: unused",
}

private FILES_RECIPE = "Recipe: Clear the inbox files\n  Attachments of [[Inbox]] as files\n  Move each of files to [[Screenshots]]"

describe "BurlRecipe, a note's attachments as a list (RL8 unit 5)" do
  # Predicted: Inbox's two files, in its order, each on Inbox, counted in
  # files (W2: "2 files"), and nothing written.
  it "binds a note's files as a list" do
    host = files_host
    run = files_run(host, [] of {Int64, String, String}, "Recipe: R\n  Attachments of [[Inbox]] as files")
    run.run!
    run.status.done?.should be_true
    run.records[0].outcome.read?.should be_true
    files = run.bindings["files"].as(BurlRecipe::Attachments)
    files.noun.should eq "2 files"
    files.item_labels.should eq ["a.png", "b.png"]
    files.items.map(&.note).uniq.should eq [1_i64]
    host.files[1_i64].should eq ["a.png", "b.png"]
  end

  it "counts one file as a file" do
    host = files_host(["a.png"])
    run = files_run(host, [] of {Int64, String, String}, "Recipe: R\n  Attachments of [[Inbox]] as files")
    run.run!
    run.bindings["files"].as(BurlRecipe::Attachments).noun.should eq "1 file"
  end

  # Predicted: Decompose splits the list as it splits tasks, the first file
  # carrying its note, the rest still a list of files.
  it "decomposes a list of files into the first and the rest" do
    host = files_host
    run = files_run(host, [] of {Int64, String, String},
      "Recipe: R\n  Attachments of [[Inbox]] as files\n  Decompose files as file and others")
    run.run!
    run.status.done?.should be_true
    run.bindings["file"].should eq BurlRecipe::Run::Attached.new(1_i64, "a.png")
    run.bindings["others"].as(BurlRecipe::Attachments).item_labels.should eq ["b.png"]
  end

  # AC 11: every file on Inbox moves to Screenshots, in order, in one write.
  it "moves every file through a person's own verb" do
    host = files_host
    run = files_run(host, [FILES_MOVE_EACH], FILES_RECIPE)
    run.run!
    run.status.done?.should be_true
    host.files[1_i64].should be_empty
    host.files[2_i64].should eq ["a.png", "b.png"]
  end

  # Predicted: the list call previews as one group, a pass per file
  # labeled by its name and counted in files, and writes nothing.
  it "previews the call as one pass per file, writing nothing" do
    host = files_host
    sight = files_run(host, [FILES_MOVE_EACH], FILES_RECIPE).preview[1]
    sight.reason.should be_nil
    sight.list_call.should be_true
    sight.passes.map(&.label).should eq ["a.png", "b.png"]
    sight.passes.map(&.word).uniq.should eq ["file"]
    host.files[2_i64].should be_empty
  end

  # Predicted (REVIEW 2468 item 4, (b)): a file that cannot move fails the
  # call, and neither file has moved.
  it "moves all of the files or none" do
    host = files_host(["a.png", "stuck.png"])
    run = files_run(host, [FILES_MOVE_EACH], FILES_RECIPE)
    run.run!
    run.status.failed?.should be_true
    host.files[1_i64].should eq ["a.png", "stuck.png"]
    host.files[2_i64].should be_empty
  end

  it "undoes every move in one undo" do
    host = files_host
    run = files_run(host, [FILES_MOVE_EACH], FILES_RECIPE)
    run.run!
    run.undo!
    host.files[1_i64].should eq ["a.png", "b.png"]
    host.files[2_i64].should be_empty
  end

  # AC 5's shape for files: a note with none gives an empty list, and the
  # empty clause runs, changing nothing.
  it "runs the empty clause for a note with no files" do
    host = files_host([] of String)
    run = files_run(host, [FILES_MOVE_EACH], FILES_RECIPE)
    run.run!
    run.status.done?.should be_true
    run.bindings["files"].as(BurlRecipe::Attachments).noun.should eq "0 files"
    run.records[1].outcome.already_done?.should be_true
    host.files[2_i64].should be_empty
  end
end
