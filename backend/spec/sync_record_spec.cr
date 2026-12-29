require "./spec_helper"
require "../src/burl/serve"

# Which paired computers a notebook syncs with, and how the last sync ended
# (plan 411, SLICE SYNCBUTTON). Helpers are prefixed `syr_`.

private alias SyrEnded = Burl::Serve::SyncRecord::Ended

private def syr_record(&)
  dir = File.tempname("burl-sync-record")
  Dir.mkdir_p(dir)
  begin
    yield Burl::Serve::SyncRecord.new(File.join(dir, "config")), File.join(dir, "n.burl")
  ensure
    FileUtils.rm_rf(dir)
  end
end

private SYR_T = Time.utc(2026, 12, 22, 9, 0, 0)

describe Burl::Serve::SyncRecord do
  it "keeps the whole address, the last used computer first, for that notebook alone" do
    syr_record do |record, notebook|
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7374/n/plans/", SYR_T)
      record.used!(notebook, "SHA256:b", "Desk", "http://desk:7373", SYR_T + 1.hour)
      record.used!("#{notebook}-other", "SHA256:c", "Third", "http://third:7373", SYR_T + 2.hours)
      record.computers(notebook).map { |c| {c.name, c.url} }
        .should eq([{"Desk", "http://desk:7373"}, {"Studio Mac", "http://studio:7374/n/plans/"}])

      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:9000/n/plans/", SYR_T + 3.hours)
      record.computers(notebook).map(&.url).should eq(["http://studio:9000/n/plans/", "http://desk:7373"])
    end
  end

  it "keeps how a sync ended until the next sync, through a pull or a send by hand" do
    syr_record do |record, notebook|
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T)
      record.computers(notebook).first.ended.should eq(SyrEnded::Never)

      record.ended!(record.computers(notebook).first, SyrEnded::Half, cause: "it said no", theirs: "aa", at: SYR_T + 1.hour)
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T + 2.hours)
      entry = record.computers(notebook).first
      {entry.ended, entry.cause, entry.theirs}.should eq({SyrEnded::Half, "it said no", "aa"})

      record.ended!(entry, SyrEnded::Whole, at: SYR_T + 3.hours)
      entry = record.computers(notebook).first
      {entry.ended, entry.cause, entry.theirs}.should eq({SyrEnded::Whole, nil, "aa"})
    end
  end

  it "keeps the last signed transfer, its key and its address, through all that is not one" do
    syr_record do |record, notebook|
      url = "http://studio:7374/n/plans"
      record.used!(notebook, "SHA256:a", "Studio Mac", url, SYR_T)
      record.computers(notebook).first.signed.should be_nil
      record.signed!(notebook, "SHA256:a", "Studio Mac", url, "v2:key", SYR_T + 1.hour)
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:9000/n/plans", SYR_T + 2.hours)
      record.ended!(record.computers(notebook).first, SyrEnded::Failed, cause: "it said no", at: SYR_T + 3.hours)
      entry = record.computers(notebook).first
      entry.url.should eq("http://studio:9000/n/plans")
      entry.signed.not_nil!.try { |done| {done.key, done.url, done.at} }.should eq({"v2:key", url, SYR_T + 1.hour})
    end
  end

  it "keeps when the computer was paired, through every sync after it, and has no such time from an older burl" do
    syr_record do |record, notebook|
      url = "http://studio:7373"
      record.used!(notebook, "SHA256:a", "Studio Mac", url, SYR_T)
      record.ended!(record.computers(notebook).first, SyrEnded::Failed, cause: "it said no", at: SYR_T + 1.hour)
      record.signed!(notebook, "SHA256:a", "Studio Mac", url, "v2:key", SYR_T + 2.hours)
      entry = record.computers(notebook).first
      {entry.paired_at, entry.used_at}.should eq({SYR_T, SYR_T + 2.hours})
      record.used!(notebook, "SHA256:a", "Studio Mac", url, SYR_T + 3.hours)
      record.computers(notebook).first.paired_at.should eq(SYR_T + 3.hours)

      older = JSON.parse(File.read(record.path))
      older["computers"][0].as_h.delete("paired_at")
      File.write(record.path, older.to_json)
      entry = record.computers(notebook).first
      {entry.name, entry.paired_at}.should eq({"Studio Mac", nil})
      record.ended!(entry, SyrEnded::Failed, at: SYR_T + 4.hours)
      record.computers(notebook).first.paired_at.should be_nil
    end
  end

  it "is this user's file alone, and one it cannot read holds no computers" do
    syr_record do |record, notebook|
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T)
      File.info(record.path).permissions.value.should eq(0o600)
      File.write(record.path, "{ not json")
      record.computers(notebook).should be_empty
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T)
      record.computers(notebook).size.should eq(1)
    end
  end
end

# What the other computer calls the notebook (a link's 8 characters may be
# from its id, not this one's).
describe Burl::Serve::SyncRecord do
  it "keeps the id the other computer states, through a later sync or send that states none" do
    syr_record do |record, notebook|
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T)
      record.computers(notebook).first.their_notebook.should be_nil

      record.ended!(record.computers(notebook).first, SyrEnded::Whole, their_notebook: "ab" * 16, at: SYR_T + 1.hour)
      record.ended!(record.computers(notebook).first, SyrEnded::Failed, at: SYR_T + 2.hours)
      record.used!(notebook, "SHA256:a", "Studio Mac", "http://studio:7373", SYR_T + 3.hours)
      record.computers(notebook).first.their_notebook.should eq("ab" * 16)
    end
  end
end
