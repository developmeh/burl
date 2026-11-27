require "./spec_helper"

# Plan 430 slice 6 (coordinator ruling 2026-11-26): `identity_missing_rows`
# asks "does home hold this row" by a table's own key when one is named,
# and by every non-time column (today's rule) when none is. Predicted:
# with no key named, two rows that differ only in `detail` are two rows
# (the default, unchanged); with the key named, they are one.

COLUMNS = %w[recipe device detail ran_at]

private def one_row(*cells : String) : Burl::Import::IdentityRows
  row = [] of DB::Any
  cells.each { |c| row << c }
  rows = Burl::Import::IdentityRows.new
  rows["zz_runs"] = {COLUMNS, [row]}
  rows
end

describe "Burl::Import.identity_missing_rows" do
  it "keeps asking by every non-time column when no key is named, and by the key when one is" do
    with_test_db do |home|
      home.db.exec "CREATE TABLE zz_runs (recipe TEXT NOT NULL, device TEXT NOT NULL, detail TEXT, ran_at TEXT, PRIMARY KEY (recipe, device))"
      home.db.exec "INSERT INTO zz_runs VALUES ('r', 'd1', 'ok', '2026-11-26T07:00')"
      key = {"zz_runs" => %w[recipe device]}
      home.db.using_connection do |conn|
        failed = one_row("r", "d1", "failed: line 5", "2026-11-26T07:01")
        # No key named: `detail` is part of the row, so home lacks this one.
        Burl::Import.identity_missing_rows(conn, failed, {} of String => Array(String)).keys.should eq(["zz_runs"])
        # Key named: (recipe, device) is held, whatever `detail` and `ran_at` say.
        Burl::Import.identity_missing_rows(conn, failed, key).should be_empty
        # A different device under the key is genuinely missing.
        Burl::Import.identity_missing_rows(conn, one_row("r", "d2", "ok", "x"), key).keys.should eq(["zz_runs"])
      end
    end
  end
end
