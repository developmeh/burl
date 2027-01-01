require "./spec_helper"
require "../src/burl_ui/write_reason"

# Plan 3242 (REASONS): one error of each class and code, and the reason it
# gives. A class listed after its parent in `write_reason` would answer the
# parent's reason here.

# A plain database error with the code SQLite gave it.
private class Coded < SQLite3::Exception
  def initialize(code : Int32)
    @message = "coded"
    @code = code
  end
end

private def reason_of(ex : SQLite3::Exception) : Burl::UI::WriteReason
  Burl::UI.write_reason(ex)
end

describe "Burl::UI.write_reason" do
  it "names each of burl's refusals" do
    cause = Coded.new(5)
    {
      Burl::Identity::SignRefused.new("no agent")        => "NotSigned",
      Burl::NoFileHeldError.new("/n.burl")               => "NoFile",
      Burl::Database::CheckpointBusy.new("/n.burl")      => "Busy",
      Burl::Database::OpenBusy.new("/n.burl")            => "Busy",
      Burl::Queued.new(1_i64, "Note", cause)             => "Queued",
      Burl::QueueAhead.new                               => "QueueAhead",
      Burl::KeptInLog.new(1_i64, "Note", cause, false)   => "KeptInLog",
      Burl::NewerFileRefused.new                         => "NewerFile",
      Burl::NewerFormatRefused.new(99_i64)               => "NewerFile",
      Burl::NewerTagRefused.new                          => "NewerFile",
      Burl::UnknownSchemaRefused.new(["mystery_table"])  => "UnknownSchema",
      Burl::DamagedRefused.new("a bad page")             => "Damaged",
      Burl::UnwritableRefused.new                        => "Unwritable",
      Burl::HeldElsewhereRefused.new                     => "HeldElsewhere",
      Burl::ReplacedRefused.new                          => "Replaced",
      Burl::PathEmptyRefused.new("/n.burl")              => "NotAtPath",
      Burl::ReadOnly::Refused.new(1_i64, "Note", nil)    => "ArchivedNote",
      Burl::ReadOnly::FromHomeRefused.new(1_i64, "Note") => "FromHome",
    }.each do |ex, name|
      {ex.class.name, reason_of(ex).to_s}.should eq({ex.class.name, name})
    end
  end

  it "reads a refused BEGIN or COMMIT by its code" do
    {5 => "Busy", 6 => "Busy", 517 => "Busy", 13 => "RefusedOther", 10 => "RefusedOther"}.each do |code, name|
      {code, reason_of(Burl::WriteRefused.new(Coded.new(code))).to_s}.should eq({code, name})
    end
  end

  it "reads a plain error by its code, extended codes too" do
    {
      5 => "Busy", 6 => "Busy", 262 => "Busy", 9 => "Interrupted", 13 => "DiskFull", 10 => "DiskError",
      778 => "DiskError", 11 => "Corrupt", 26 => "Corrupt", 1 => "Other", 19 => "Other",
    }.each do |code, name|
      {code, reason_of(Coded.new(code)).to_s}.should eq({code, name})
    end
  end
end
