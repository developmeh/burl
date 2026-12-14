require "./spec_helper"

describe "Burl::PrivateTemp.dir" do
  it "makes a directory under its parent for a prefix of letters, digits, _ and -" do
    dir = Burl::PrivateTemp.dir(Dir.tempdir, "burl-ptp_1")
    begin
      Dir.exists?(dir).should be_true
      File.basename(dir).starts_with?("burl-ptp_1-").should be_true
    ensure
      Burl::PrivateTemp.remove_dir(dir)
    end
  end

  it "refuses a prefix that could climb out of its parent" do
    ["../x", "a/b", "..", ""].each do |prefix|
      expect_raises(ArgumentError, "prefix is letters, digits") do
        Burl::PrivateTemp.dir(Dir.tempdir, prefix)
      end
    end
  end
end
