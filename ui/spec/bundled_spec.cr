require "./spec_helper"
require "../src/burl_ui/bundled"

# Plan 282 slice A: data shipped beside the executable. The executable
# path is passed in, so each layout is built in a temp dir rather than
# depending on where the spec binary itself happens to live.

private def touch(path : String) : Nil
  Dir.mkdir_p(File.dirname(path))
  File.write(path, "")
end

describe Burl::UI::Bundled do
  it "finds the Linux layout: <root>/libexec/burl/<exe> -> <root>/share/burl/<sub>" do
    with_test_dir do |root|
      touch(File.join(root, "share/burl/fonts/DejaVuSans.ttf"))
      exe = File.join(root, "libexec/burl/burl-ui")
      touch(exe)
      Burl::UI::Bundled.file("fonts", "DejaVuSans.ttf", exe)
        .should eq(File.join(root, "share/burl/fonts/DejaVuSans.ttf"))
    end
  end

  it "finds the macOS layout: Contents/MacOS/<exe> -> Contents/Resources/<sub>" do
    with_test_dir do |root|
      touch(File.join(root, "burl.app/Contents/Resources/hunspell/en_US.dic"))
      exe = File.join(root, "burl.app/Contents/MacOS/burl-ui")
      touch(exe)
      Burl::UI::Bundled.file("hunspell", "en_US.dic", exe)
        .should eq(File.join(root, "burl.app/Contents/Resources/hunspell/en_US.dic"))
    end
  end

  it "answers nil where neither layout exists, as under nix" do
    with_test_dir do |root|
      # A share/ that is NOT where the layout puts it: one level too
      # shallow for libexec/burl/.
      touch(File.join(root, "libexec/share/burl/fonts/DejaVuSans.ttf"))
      exe = File.join(root, "libexec/burl/burl-ui")
      touch(exe)
      Burl::UI::Bundled.dir("fonts", exe).should be_nil
      Burl::UI::Bundled.file("fonts", "DejaVuSans.ttf", exe).should be_nil
    end
  end

  it "answers nil for a file the bundled directory does not hold" do
    with_test_dir do |root|
      touch(File.join(root, "share/burl/fonts/DejaVuSans.ttf"))
      exe = File.join(root, "libexec/burl/burl-ui")
      touch(exe)
      Burl::UI::Bundled.dir("fonts", exe).should_not be_nil
      Burl::UI::Bundled.file("fonts", "ipaexg.ttf", exe).should be_nil
    end
  end

  it "answers nil when the platform cannot name the executable" do
    Burl::UI::Bundled.dir("fonts", nil).should be_nil
  end
end
