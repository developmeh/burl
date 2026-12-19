require "./spec_helper"

# PrivateTemp.create takes only a prefix of letters, digits, _ and -, and
# an extension that is empty or a dot and letters or digits, so the file
# name it joins is one component of its own folder. Anything else raises
# ArgumentError before the folder is made, so a refused create leaves
# nothing behind.

# A prefix no other example uses, so the folders it would make can be
# counted in the temp folder.
private def ptcc_prefix : String
  "burl-ptcc-#{Random::Secure.hex(4)}"
end

# The folders under the temp folder whose name starts with `prefix`.
private def ptcc_folders(prefix : String) : Array(String)
  Dir.children(Dir.tempdir).select(&.starts_with?("#{prefix}-"))
end

describe "Burl::PrivateTemp.create's prefix and extension" do
  it "refuses an extension that holds a / or is not a dot and letters or digits, and makes no folder" do
    ["/x", "a/b", "/../x", "..", ".", ".b/c", "burl"].each do |extension|
      prefix = ptcc_prefix
      expect_raises(ArgumentError, "extension") do
        Burl::PrivateTemp.create(prefix, extension)
      end
      ptcc_folders(prefix).should be_empty
    end
  end

  it "refuses a prefix outside letters, digits, _ and -, and makes no folder" do
    ["../x", "a/b", "..", "a.b", ""].each do |prefix|
      expect_raises(ArgumentError, "prefix") do
        Burl::PrivateTemp.create(prefix, ".burl")
      end
    end
    Dir.children(Dir.tempdir).none?(&.starts_with?("a.b-")).should be_true
  end

  it "takes .burl and an empty extension" do
    {".burl", ""}.each do |extension|
      prefix = ptcc_prefix
      path = Burl::PrivateTemp.create(prefix, extension)
      begin
        File.basename(path).should eq("#{prefix}#{extension}")
        File.exists?(path).should be_true
      ensure
        Burl::PrivateTemp.discard(path)
      end
    end
  end

  it "takes what its two callers pass, as before" do
    {"burl-dry-run", "burl-import"}.each do |prefix|
      path = Burl::PrivateTemp.create(prefix, ".burl")
      begin
        File.basename(path).should eq("#{prefix}.burl")
        File.basename(File.dirname(path)).should start_with("#{prefix}-")
      ensure
        Burl::PrivateTemp.discard(path)
      end
    end
  end
end
