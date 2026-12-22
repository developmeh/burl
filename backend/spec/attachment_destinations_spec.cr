require "./spec_helper"

# Plan 430, S1-1 (Paul, 2026-11-18: "Rewrite the references"): renaming
# an attachment points every markdown destination naming it at the new
# name, by the app's own resolution rule, and nothing else in the body
# changes. Each case's prediction is written beside it, before the first
# run.

private def ad_files(*names : String) : Array(Burl::Attachment)
  names.to_a.map do |name|
    Burl::Attachment.new(Burl::Attachment::Kind::Sqlar, 1_i64, name, nil, nil, "")
  end
end

private def ad_rewrite(body : String, files : Array(Burl::Attachment), old : String, name : String)
  Burl::AttachmentDestinations.rewrite(body, files, files.find! { |a| a.filename == old }, name)
end

describe Burl::AttachmentDestinations do
  it "rewrites inline images and links, keeping label and title" do
    # Predicted: both destinations become beach.png; the label with
    # emphasis and the title are untouched; line 0 is the one changed.
    r = ad_rewrite(%(See ![a *b*](shot.png "t") and [x](shot.png).), ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq(%(See ![a *b*](beach.png "t") and [x](beach.png).))
    r.edits.map(&.number).should eq([0])
    r.missed.should be_empty
  end

  it "keeps a destination's spelling: angle brackets, percent-escapes, a folder" do
    # Predicted: <...> stays <...>; %20 is written for a space where the
    # original was bare; img/ keeps its folder.
    files = ad_files("my shot.png", "pic.png")
    ad_rewrite("[x](<my shot.png>)", files, "my shot.png", "my beach.png").body.should eq("[x](<my beach.png>)")
    ad_rewrite("![](my%20shot.png)", files, "my shot.png", "my beach.png").body.should eq("![](my%20beach.png)")
    ad_rewrite("![](img/pic.png)", files, "pic.png", "photo.png").body.should eq("![](img/photo.png)")
  end

  it "percent-encodes a new name that would otherwise end or escape the destination" do
    # Predicted: space, parens and % are encoded, and the result resolves
    # back to exactly the new name (missed is empty).
    r = ad_rewrite("![](shot.png)", ad_files("shot.png"), "shot.png", "a (1) 50%.png")
    r.body.should eq("![](a%20%281%29%2050%25.png)")
    r.missed.should be_empty
  end

  it "follows the app's resolution order: exact first, then basename, then any case" do
    # Predicted: with Shot.png and shot.png both attached, `Shot.png`
    # resolves exactly to Shot.png and is left; `SHOT.PNG` resolves
    # case-insensitively to the first in list order, Shot.png, and is left
    # too; `shot.png` is rewritten.
    files = ad_files("Shot.png", "shot.png")
    r = ad_rewrite("![](Shot.png) ![](SHOT.PNG) ![](shot.png)", files, "shot.png", "beach.png")
    r.body.should eq("![](Shot.png) ![](SHOT.PNG) ![](beach.png)")
  end

  it "rewrites a case-insensitive match to the new name as given" do
    # Predicted: Shot.PNG resolved to shot.png, so it becomes beach.png.
    ad_rewrite("![](Shot.PNG)", ad_files("shot.png"), "shot.png", "beach.png").body.should eq("![](beach.png)")
  end

  it "leaves code spans, code blocks, other files, schemes and absolute paths alone" do
    # Predicted: only the one real image on line 0 changes.
    body = "![](shot.png) `![](shot.png)` ![](talk.pdf) ![](https://x.org/shot.png) ![](/tmp/shot.png)\n\n" \
           "```\n![](shot.png)\n```"
    r = ad_rewrite(body, ad_files("shot.png", "talk.pdf"), "shot.png", "beach.png")
    r.body.should eq(body.sub("![](shot.png) `", "![](beach.png) `"))
    r.edits.map(&.number).should eq([0])
  end

  it "rewrites a reference definition, and not one inside a code block" do
    # Predicted: line 2's definition is rewritten; the fenced copy on
    # line 5 is not; the reference link itself on line 0 is unchanged
    # text.
    body = "See [r][ref].\n\n[ref]: shot.png\n\n```\n[ref]: shot.png\n```"
    r = ad_rewrite(body, ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("See [r][ref].\n\n[ref]: beach.png\n\n```\n[ref]: shot.png\n```")
    r.edits.map(&.number).should eq([2])
    r.missed.should be_empty
  end

  it "finds a link after multibyte text, in a quote, a list and a table" do
    # Predicted: byte columns are honoured after é; all three change.
    body = "> - é ![](shot.png)\n\n| a | b |\n|---|---|\n| ![](shot.png) | c |"
    r = ad_rewrite(body, ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq(body.gsub("shot.png", "beach.png"))
    r.edits.map(&.number).should eq([0, 4])
  end

  it "says so when a reference that resolved to nothing now resolves to the renamed file" do
    # Predicted: beach.png was dangling and now names the renamed file,
    # so missed carries one sentence naming link 2; the body changes only
    # line 0.
    r = ad_rewrite("![](shot.png)\n![](beach.png)", ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("![](beach.png)\n![](beach.png)")
    r.missed.size.should eq(1)
    r.missed.first.should contain("would name it as \"beach.png\"")
  end

  it "changes nothing in a body that does not name the file" do
    r = ad_rewrite("No pictures here.", ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("No pictures here.")
    r.edits.should be_empty
    r.missed.should be_empty
  end

  # burl-support's break pass on b07eb957, one example per finding.
  it "skips a code span in a label, so a ] or ( inside one is not the link's (F1)" do
    # Predicted: before the fix the first wrote into the code span and the
    # second was left alone; now both rewrite only the real destination.
    files = ad_files("shot.png", "x.png")
    r = ad_rewrite("[a `](x.png)` b](shot.png)", files, "shot.png", "beach.png")
    r.body.should eq("[a `](x.png)` b](beach.png)")
    r.missed.should be_empty
    ad_rewrite("[a `]` b](shot.png)", files, "shot.png", "beach.png").body.should eq("[a `]` b](beach.png)")
  end

  it "finds a link on an indented continuation line (F2)" do
    # Predicted: rewritten, with the indentation kept.
    r = ad_rewrite("para\n   [a](shot.png)", ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("para\n   [a](beach.png)")
    r.missed.should be_empty
  end

  it "names a link whose label spans lines in missed, rather than guessing where it starts (F2)" do
    # Measured, against a prediction that it would be rewritten: the
    # parser reports this link as starting on its SECOND line (L2:1, the
    # `b`), so its `[` cannot be found from the position. It is named in
    # missed, which the verb refuses on, and the body is left alone.
    r = ad_rewrite("[a\nb](\nshot.png)", ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("[a\nb](\nshot.png)")
    r.missed.should eq(["link 1 (\"shot.png\") names \"shot.png\" and could not be rewritten"])
  end

  it "rewrites definitions that open a paragraph, and not the paragraph's text (F5)" do
    # Predicted: the parser counts line 0 in the paragraph; it is a
    # definition at the paragraph's top, so it is rewritten.
    r = ad_rewrite("[r]: shot.png\nSome text [r]", ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("[r]: beach.png\nSome text [r]")
    r.missed.should be_empty
  end

  it "checks link by link, so a miss cannot cancel a new match (F3)" do
    # Predicted: the first link is rewritten; Beach.png, which named
    # nothing, would name the renamed file: one sentence, link 2.
    r = ad_rewrite("[a](shot.png)\n\n[c](Beach.png)", ad_files("shot.png"), "shot.png", "beach.png")
    r.missed.size.should eq(1)
    r.missed.first.should contain("link 2")
  end

  it "does not rewrite paragraph text that looks like a definition (F5)" do
    # Predicted: line 3 is paragraph text and stays; line 5, the real
    # definition, is rewritten.
    body = "[r]\n\nfoo\n[r]: shot.png\n\n[r]: shot.png"
    r = ad_rewrite(body, ad_files("shot.png"), "shot.png", "beach.png")
    r.body.should eq("[r]\n\nfoo\n[r]: shot.png\n\n[r]: beach.png")
    r.edits.map(&.number).should eq([5])
  end

  it "names the other two shapes the verb's doc says refuse, writing nothing" do
    # Measured by burl-support at df50070a: an entity-escaped definition,
    # and a link right after a bracketed word on an indented continuation
    # line. Each is a miss (so the verb refuses) with the body unchanged.
    files = ad_files("shot.png")
    {"See [x][r].\n\n[r]: shot&#46;png", "para\n   [q][a](shot.png)"}.each do |body|
      r = ad_rewrite(body, files, "shot.png", "beach.png")
      r.missed.size.should eq(1)
      r.body.should eq(body)
    end
  end

  # Such a name is no longer given to a file, but one stored earlier can
  # still arrive in a copy.
  it "percent-encodes a control character in a new name, in either form, and the link finds the file" do
    {"a\tb.png" => "a%09b.png", "a\rb.png" => "a%0Db.png", "a\eb.png" => "a%1Bb.png",
     "a\u0085b.png" => "a%C2%85b.png"}.each do |name, written|
      {"![](shot.png)", "![](<shot.png>)"}.each do |body|
        r = ad_rewrite(body, ad_files("shot.png"), "shot.png", name)
        r.body.should eq("![](#{written})")
        r.missed.should be_empty
        Burl::AttachmentDestinations.resolve(ad_files(name), written).try(&.filename).should eq(name)
      end
    end
  end

  it "percent-encodes a control character in a destination `.map` is given" do
    Burl::AttachmentDestinations.map("![](x.png)") { "a\tb.png" }.should eq("![](a%09b.png)")
    Burl::AttachmentDestinations.map("![](x.png)") { "a b.png" }.should eq("![](<a b.png>)")
  end

  it "leaves a link to a file stored with a control character as written when another file is renamed" do
    files = ad_files("a\tb.png", "shot.png")
    body = "![](<a\tb.png>) and ![](a%09b.png)\n\n![](shot.png)"
    r = ad_rewrite(body, files, "shot.png", "beach.png")
    r.body.should eq("![](<a\tb.png>) and ![](a%09b.png)\n\n![](beach.png)")
    r.missed.should be_empty
    Burl::AttachmentDestinations.find(r.body, files, files[0]).size.should eq(2)
  end
end
