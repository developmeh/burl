require "./spec_helper"

# Plan 2184 RECORDS-9a (ADR-0069, records decided R1): the stamp asks
# `Attachments.embedded_on_note?` whether a note already holds a picture's
# bytes, rather than reading `sqlar` itself. `attachments_stamp_spec.cr`
# in backend holds what that method answers.
STPS_SOURCE = {{ read_file("#{__DIR__}/../src/burl_ui/app_stamp_pictures.cr") }}

STPS_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:sqlar|note_files|files|file_chunks|shortcuts)\b/

describe "the stamp's pictures reach attachments through Attachments (plan 2184, RECORDS-9a)" do
  it "names no attachment table in app_stamp_pictures.cr" do
    STPS_SOURCE.lines.select { |line| line =~ STPS_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip).should eq([] of String)
  end
end
