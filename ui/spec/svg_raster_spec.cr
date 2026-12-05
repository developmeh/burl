require "./spec_helper"
require "../src/burl_ui/svg_raster"
require "base64"
require "file_utils"
require "uri"
require "digest/crc32"

# Plan 418: SVG attachments rasterised by resvg, linked statically. The
# raylib-free half: parse, size, render, and what is refused.
module SvgRasterSpec
  def self.fonts(paths = [] of String) : Burl::UI::SvgRaster::Fonts
    Burl::UI::SvgRaster::Fonts.new(paths, system: false)
  end

  def self.burl_font : String
    ENV["BURL_UI_FONT_PATH"]? || raise "BURL_UI_FONT_PATH is unset: the text examples need burl's own face"
  end

  def self.svg(body : String, w = 20, h = 20) : Bytes
    %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="#{w}" height="#{h}">#{body}</svg>).to_slice
  end

  def self.pixel(r : Burl::UI::SvgRaster::Raster, x : Int32, y : Int32) : Array(UInt8)
    r.pixels[(y * r.width + x) * 4, 4].to_a
  end

  # Pixels with any alpha: how much the raster drew.
  def self.ink(r : Burl::UI::SvgRaster::Raster) : Int32
    (0...r.width * r.height).count { |i| r.pixels[i * 4 + 3] > 0 }
  end

  # A 2x2 red PNG, as a data URI and as a file, for the reference examples.
  RED_PNG = Base64.decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVQI12P8z8DAwMDAxMDAwMDAAAANHQEDK+mmyAAAAABJRU5ErkJggg==")
end

describe Burl::UI::SvgRaster do
  it "parses an SVG's natural size and draws it at a given width, aspect kept" do
    tree = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(%(<rect width="40" height="20" fill="#ff0000"/>), 40, 20), SvgRasterSpec.fonts).not_nil!
    {tree.natural_w, tree.natural_h}.should eq({40.0, 20.0})
    r = tree.render(64).not_nil!
    {r.width, r.height}.should eq({64, 32})
    SvgRasterSpec.pixel(r, 32, 16).should eq([255, 0, 0, 255])
    tree.destroy
  end

  # resvg writes premultiplied RGBA and raylib blends straight alpha.
  # The control is the opaque fill, which both forms write alike.
  it "un-premultiplies: a half-transparent red is red at half alpha, not dark red" do
    tree = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(%(<rect width="20" height="20" fill="#ff0000" fill-opacity="0.5"/>)), SvgRasterSpec.fonts).not_nil!
    px = SvgRasterSpec.pixel(tree.render(20).not_nil!, 10, 10)
    px[0].should eq(255)
    px[1, 2].should eq([0, 0])
    px[3].should be_close(128, 1)
    tree.destroy
  end

  it "refuses what resvg will not read as a drawable SVG, and draws the well-formed control" do
    [
      "".to_slice,
      "not an svg at all".to_slice,
      %(<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"><rect).to_slice,
      %(<html><body>hi</body></html>).to_slice,
      SvgRasterSpec.svg(""),
      SvgRasterSpec.svg(%(<rect width="5" height="5"/>), 0, 0),
      Bytes[0x1f, 0x8b, 0, 1, 2, 3],
    ].each do |bytes|
      Burl::UI::SvgRaster.parse(bytes, SvgRasterSpec.fonts).should be_nil, String.new(bytes).inspect
    end
    Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(%(<rect width="5" height="5"/>)), SvgRasterSpec.fonts).should_not be_nil
  end

  # The hostile-input bound: a raster is sized from the source's own
  # numbers, so a source claiming to be enormously tall is refused at
  # render, never allocated.
  it "refuses a raster past MAX_PIXELS, and draws one under it" do
    Burl::UI::SvgRaster.raster_height(1.0, 1e6, 64).should be_nil
    Burl::UI::SvgRaster.raster_height(1.0, 1.0, 4097).should be_nil
    Burl::UI::SvgRaster.raster_height(1.0, 1.0, 4096).should eq(4096)
    Burl::UI::SvgRaster.raster_height(Float64::NAN, 1.0, 64).should be_nil
    tall = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(%(<rect width="1" height="1"/>), 1, 1_000_000), SvgRasterSpec.fonts).not_nil!
    tall.render(64).should be_nil
    tall.render(1).should_not be_nil
    tall.destroy
  end

  it "rounds a raster width up to WIDTH_STEP, so a drag re-rasterises once per step" do
    step = Burl::UI::SvgRaster::WIDTH_STEP
    {0 => step, 1 => step, step => step, step + 1 => 2 * step, 800 => 832}.each do |fitted, raster|
      Burl::UI::SvgRaster.raster_width(fitted).should eq(raster)
    end
  end

  # burl's own face is what an SVG naming DejaVu Sans is drawn in. The
  # absence control is the same text with no font loaded at all, which
  # draws nothing: so the ink is the face's, not a fallback's.
  it "draws text in burl's own face, and nothing with no face at all" do
    body = %(<rect width="200" height="40" fill="white"/><text x="4" y="28" font-family="DejaVu Sans" font-size="24">Hello</text>)
    bare = SvgRasterSpec.svg(%(<rect width="200" height="40" fill="white"/>), 200, 40)
    with_text = SvgRasterSpec.svg(body, 200, 40)
    dark = ->(bytes : Bytes, fonts : Burl::UI::SvgRaster::Fonts) {
      r = Burl::UI::SvgRaster.parse(bytes, fonts).not_nil!.render(200).not_nil!
      (0...r.width * r.height).count { |i| r.pixels[i * 4] < 128 }
    }
    dark.call(with_text, SvgRasterSpec.fonts([SvgRasterSpec.burl_font])).should be > 100
    dark.call(with_text, SvgRasterSpec.fonts).should eq(0)
    dark.call(bare, SvgRasterSpec.fonts([SvgRasterSpec.burl_font])).should eq(0)
  end

  # Plan 1591: burl's PlantUML shard names `sans-serif` on every label.
  # resvg's own default for it is Arial, which nothing here loads, and a
  # family nothing matches draws no text. burl's face is the generic one.
  it "draws text that names only sans-serif in burl's own face" do
    body = %(<rect width="200" height="40" fill="white"/><text x="4" y="28" font-family="sans-serif" font-size="24">Hello</text>)
    r = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(body, 200, 40), SvgRasterSpec.fonts([SvgRasterSpec.burl_font])).not_nil!.render(200).not_nil!
    (0...r.width * r.height).count { |i| r.pixels[i * 4] < 128 }.should be > 100
  end

  # Measured 2026-10-14: with no resources directory resvg still drew an
  # absolute `href` off disk, and a relative one against the working
  # directory. Each form here drew a red square before `.local_only`;
  # the controls are the document's own references, a `data:` URI and a
  # `#fragment`, which still draw.
  it "draws no file an href names, in any spelling, and still draws the document's own references" do
    dir = File.tempname("svg-href")
    Dir.mkdir(dir)
    begin
      png = File.join(dir, "red.png")
      File.write(png, SvgRasterSpec::RED_PNG)
      image = ->(href : String, attr : String) { %(<image #{attr}="#{href}" width="20" height="20"/>) }
      external = [
        image.call(png, "href"),
        image.call(png, "xlink:href"),
        %(<image xlink:href = '#{png}' width="20" height="20"/>),
        image.call("&#47;" + png.lchop('/'), "href"),
        image.call("file://" + png, "href"),
        image.call(" #{png}", "href"),
      ]
      Dir.cd(dir) do
        (external + [image.call("red.png", "href")]).each do |body|
          tree = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(body), SvgRasterSpec.fonts)
          (tree.nil? || SvgRasterSpec.ink(tree.render(20).not_nil!) == 0).should be_true, body
        end
        gz = IO::Memory.new
        Compress::Gzip::Writer.open(gz) { |w| w.write(SvgRasterSpec.svg(image.call(png, "href"))) }
        Burl::UI::SvgRaster.parse(gz.to_slice, SvgRasterSpec.fonts).should be_nil
      end
      data = image.call("data:image/png;base64,#{Base64.strict_encode(SvgRasterSpec::RED_PNG)}", "href")
      frag = %(<defs><rect id="r" width="20" height="20" fill="#ff0000"/></defs><use href="#r"/>)
      [data, frag].each do |body|
        tree = Burl::UI::SvgRaster.parse(SvgRasterSpec.svg(body), SvgRasterSpec.fonts).not_nil!
        SvgRasterSpec.pixel(tree.render(20).not_nil!, 10, 10).should eq([255, 0, 0, 255]), body
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "passes a document with no external reference through byte for byte" do
    src = SvgRasterSpec.svg(%(<!-- href="/x" --><defs><marker id="ar"><path d="M0,0"/></marker></defs><line marker-end="url(#ar)" x2="5" y2="5" stroke="black"/><text x="1" y="9">a &gt; b href="/y"</text><![CDATA[ href="/z" ]]>))
    Burl::UI::SvgRaster.local_only(src).should eq(src)
  end

  it "refuses a DOCTYPE that declares attribute defaults" do
    doc = %(<!DOCTYPE svg [<!ATTLIST image href CDATA "/etc/x.png">]>) + String.new(SvgRasterSpec.svg(%(<image width="5" height="5"/>)))
    Burl::UI::SvgRaster.local_only(doc.to_slice).should be_nil
  end
end

# A size resvg reports is the source's own numbers, so `natural` is the
# guard between them and the layout. NaN and infinity cannot be spelled
# in an SVG resvg accepts, which is why they are asserted here directly.
describe "Burl::UI::SvgRaster.natural" do
  it "keeps a positive finite size, and refuses zero, negative and non-finite ones" do
    size = ->(w : Float32, h : Float32) { Burl::UI::LibResvg::Size.new(width: w, height: h) }
    Burl::UI::SvgRaster.natural(size.call(1280_f32, 860_f32)).should eq({1280.0, 860.0})
    [{0_f32, 1_f32}, {1_f32, -1_f32}, {Float32::NAN, 1_f32}, {1_f32, Float32::INFINITY}].each do |(w, h)|
      Burl::UI::SvgRaster.natural(size.call(w, h)).should be_nil, "#{w}x#{h}"
    end
  end
end

# burl-ff, 2026-10-14 (S1): an internal entity whose text is markup put
# an external `<image>` past `.local_only`'s scan, and resvg drew the
# file. Each row drew red before the refusal; the control is a DOCTYPE
# with no internal subset, which still draws.
describe "Burl::UI::SvgRaster.local_only and DTD declarations" do
  it "refuses every entity and attribute-list declaration, and draws a bare DOCTYPE" do
    dir = File.tempname("svg-dtd")
    Dir.mkdir(dir)
    begin
      png = File.join(dir, "red.png")
      File.write(png, SvgRasterSpec::RED_PNG)
      open = %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="20" height="20">)
      image = "<image xmlns='http://www.w3.org/2000/svg' href='#{png}' width='20' height='20'/>"
      [
        %(<!DOCTYPE svg [<!ENTITY e "#{image}">]>#{open}&e;</svg>),
        %(<!DOCTYPE svg [<!ENTITY e "#{image.sub("href", "xlink:href")}">]>#{open}&e;</svg>),
        %(<!DOCTYPE svg[<!ENTITY e "#{image}">]>#{open}&e;</svg>),
        %(<!DOCTYPE svg [<!ENTITY d "/">]>#{open}<image href="&d;#{png.lchop('/')}" width="20" height="20"/></svg>),
        %(<!DOCTYPE svg [<!ENTITY p "#{png}"><!ENTITY e "<image xmlns='http://www.w3.org/2000/svg' href='&p;' width='20' height='20'/>">]>#{open}&e;</svg>),
        %(<!DOCTYPE svg [<!ENTITY e "<filter xmlns='http://www.w3.org/2000/svg' id='f'><feImage href='#{png}'/></filter>">]>#{open}&e;<rect width="20" height="20" filter="url(#f)"/></svg>),
        %(<!DOCTYPE svg [<!-- ] > --><!ENTITY e "#{image}">]>#{open}&e;</svg>),
        %(<!DOCTYPE svg [<!ATTLIST image href CDATA "#{png}">]>#{open}<image width="20" height="20"/></svg>),
      ].each do |doc|
        Burl::UI::SvgRaster.local_only(doc.to_slice).should be_nil, doc
        Burl::UI::SvgRaster.parse(doc.to_slice, SvgRasterSpec.fonts).should be_nil, doc
      end
      bare = %(<!DOCTYPE svg>#{open}<rect width="20" height="20" fill="#ff0000"/></svg>)
      tree = Burl::UI::SvgRaster.parse(bare.to_slice, SvgRasterSpec.fonts).not_nil!
      SvgRasterSpec.pixel(tree.render(20).not_nil!, 10, 10).should eq([255, 0, 0, 255])
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end

# burl-ff, 2026-10-14 (S2): 15,000 nested groups overflowed resvg's stack
# (SIGSEGV) inside parse, on the main thread. `MAX_DEPTH` refuses before
# resvg sees it; at the cap it still draws.
describe "Burl::UI::SvgRaster.local_only and nesting" do
  nested = ->(depth : Int32) {
    String.new(SvgRasterSpec.svg(("<g>" * (depth - 1)) + %(<rect width="20" height="20" fill="#ff0000"/>) + ("</g>" * (depth - 1)))).to_slice
  }
  cap = Burl::UI::SvgRaster::MAX_DEPTH

  it "draws nesting at MAX_DEPTH, counting the root svg and the self-closing rect as one level" do
    tree = Burl::UI::SvgRaster.parse(nested.call(cap), SvgRasterSpec.fonts).not_nil!
    SvgRasterSpec.pixel(tree.render(20).not_nil!, 10, 10).should eq([255, 0, 0, 255])
    tree.destroy
  end

  it "refuses nesting one past MAX_DEPTH, and the depth that crashed resvg" do
    Burl::UI::SvgRaster.local_only(nested.call(cap + 1)).should be_nil
    Burl::UI::SvgRaster.parse(nested.call(15_000), SvgRasterSpec.fonts).should be_nil
  end

  # The coordinator's review (2026-10-14): stray end tags first must not
  # bank credit for the nesting after them. The strays sit inside `<svg>`,
  # so the first one closes the root's own level and the groups after
  # them count from zero: `deep(cap + 2)` nests `cap + 1` groups, which
  # reach `cap + 1` and are refused, where unclamped the 50 strays would
  # have taken the count to -49 and let them through. The control,
  # `deep(cap)`, nests `cap - 1` after the same strays and passes.
  it "refuses nesting past MAX_DEPTH even after stray end tags" do
    strays = "</g>" * 50
    deep = ->(depth : Int32) {
      String.new(SvgRasterSpec.svg(strays + ("<g>" * (depth - 1)) + %(<rect width="20" height="20"/>) + ("</g>" * (depth - 1)))).to_slice
    }
    Burl::UI::SvgRaster.local_only(deep.call(cap + 2)).should be_nil
    Burl::UI::SvgRaster.local_only(deep.call(cap)).should_not be_nil
  end
end

# burl-p8-svgreview, 2026-10-15 (plan 418, N1 and N2): usvg parses a
# `data:` payload as an SVG of its own -- `image/svg+xml`, and `text/plain`
# that is not a raster -- gzip included, and those bytes never passed
# `local_only`. 15,000 deep one level down crashed resvg exactly as at the
# top level, and a nested gzip bomb inflated with no cap. The hostile
# examples ask `local_only`, which on master returns the bytes (red)
# rather than crashing the run; the controls draw through `parse`.
describe "Burl::UI::SvgRaster.local_only and data: payloads" do
  cap = Burl::UI::SvgRaster::MAX_DEPTH
  rect = %(<rect width="20" height="20" fill="#ff0000"/>)
  deep = ->(depth : Int32) { SvgRasterSpec.svg(("<g>" * (depth - 1)) + rect + ("</g>" * (depth - 1))) }
  b64 = ->(mime : String, bytes : Bytes) { "data:#{mime};base64,#{Base64.strict_encode(bytes)}" }
  image = ->(href : String) { %(<image width="20" height="20" href="#{href}"/>) }
  in_image = ->(href : String) { SvgRasterSpec.svg(image.call(href)) }
  gz = ->(bytes : Bytes) {
    io = IO::Memory.new
    Compress::Gzip::Writer.open(io) { |w| w.write(bytes) }
    io.to_slice
  }
  red = ->(doc : Bytes) {
    tree = Burl::UI::SvgRaster.parse(doc, SvgRasterSpec.fonts)
    px = tree.try { |t| SvgRasterSpec.pixel(t.render(20).not_nil!, 10, 10) }
    tree.try(&.destroy)
    px == [255, 0, 0, 255]
  }

  it "refuses a tree nested past MAX_DEPTH inside a data: URI, in every form usvg parses as an SVG" do
    hostile = deep.call(15_000)
    {
      "image/svg+xml, base64"     => in_image.call(b64.call("image/svg+xml", hostile)),
      "no MIME type (text/plain)" => in_image.call("data:;base64,#{Base64.strict_encode(hostile)}"),
      "percent-encoded"           => in_image.call("data:image/svg+xml," + URI.encode_path_segment(String.new(hostile))),
      "feImage"                   => SvgRasterSpec.svg(%(<filter id="f"><feImage href="#{b64.call("image/svg+xml", hostile)}"/></filter><rect width="20" height="20" filter="url(#f)"/>)),
      "data: inside data:"        => in_image.call(b64.call("image/svg+xml", in_image.call(b64.call("image/svg+xml", hostile)))),
      "gzip inside data:"         => in_image.call(b64.call("image/svg+xml", gz.call(hostile))),
    }.each do |form, doc|
      Burl::UI::SvgRaster.local_only(doc).nil?.should be_true, form
    end
  end

  # One level down the count goes on from the <image>'s own depth (2: the
  # root svg, then the image), so the nested root is depth 3.
  it "counts depth across the levels as one document: draws at MAX_DEPTH, refuses one past it" do
    red.call(in_image.call(b64.call("image/svg+xml", deep.call(cap - 2)))).should be_true
    Burl::UI::SvgRaster.local_only(in_image.call(b64.call("image/svg+xml", deep.call(cap - 1)))).nil?.should be_true
  end

  it "refuses an entity declaration one level down" do
    inner = (%(<!DOCTYPE svg [<!ENTITY a "b">]>) + String.new(SvgRasterSpec.svg(rect))).to_slice
    Burl::UI::SvgRaster.local_only(in_image.call(b64.call("image/svg+xml", inner))).nil?.should be_true
  end

  it "refuses a nested gzip bomb, and charges every nested payload to one budget" do
    bomb = IO::Memory.new
    Compress::Gzip::Writer.open(bomb) do |w|
      w.write(%(<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">).to_slice)
      chunk = Bytes.new(1 << 20, ' '.ord.to_u8)
      (Burl::UI::SvgRaster::MAX_INFLATED_BYTES // chunk.size).times { w.write(chunk) }
      w.write("#{rect}</svg>".to_slice)
    end
    Burl::UI::SvgRaster.local_only(in_image.call(b64.call("image/svg+xml", bomb.to_slice))).nil?.should be_true
    # Shared: one payload fits the budget, two of them do not. A gzip
    # payload is charged once, as what it inflates to.
    inner = SvgRasterSpec.svg(rect)
    small = gz.call(inner)
    one = in_image.call(b64.call("image/svg+xml", small))
    two = SvgRasterSpec.svg(image.call(b64.call("image/svg+xml", small)) * 2)
    budget = inner.size + inner.size // 2
    Burl::UI::SvgRaster.local_only(one, Burl::UI::SvgRaster::Budget.new(budget)).nil?.should be_false
    Burl::UI::SvgRaster.local_only(two, Burl::UI::SvgRaster::Budget.new(budget)).nil?.should be_true
    red.call(one).should be_true
  end

  # burl-fb's ruling, 2026-10-15: each payload is charged once. Charging
  # the nested scan's output as well refused both of these, which master
  # drew: a 48 MiB SVG holding a 36 MiB nested one, and an .svgz inflating
  # to 53 MiB around a 40 MiB PNG (the document's own stream has its own
  # cap). Over 64 MiB of nested payload is still refused (the bomb above).
  it "draws a 36 MiB SVG nested in a 48 MiB one, charged once" do
    big = SvgRasterSpec.svg("<desc>#{"a" * (36 * 1024 * 1024)}</desc>#{rect}")
    doc = in_image.call(b64.call("image/svg+xml", big))
    (doc.size > 48 * 1024 * 1024).should be_true
    red.call(doc).should be_true
  end

  it "draws a 40 MiB PNG inside an .svgz that inflates to 53 MiB, the stream capped on its own" do
    # The 2x2 red PNG with a 40 MiB private ancillary chunk before IEND,
    # which a decoder skips: the same picture.
    png = SvgRasterSpec::RED_PNG
    iend = png.size - 12
    data = Bytes.new(40 * 1024 * 1024)
    crc = Digest::CRC32.update(data, Digest::CRC32.update("paDd".to_slice, Digest::CRC32.initial))
    padded = IO::Memory.new
    padded.write(png[0, iend])
    padded.write_bytes(data.size.to_u32, IO::ByteFormat::BigEndian)
    padded << "paDd"
    padded.write(data)
    padded.write_bytes(crc, IO::ByteFormat::BigEndian)
    padded.write(png[iend, 12])
    plain = in_image.call(b64.call("image/png", padded.to_slice))
    (plain.size > 53 * 1024 * 1024).should be_true
    red.call(gz.call(plain)).should be_true
  end

  # data-url drops a tab, CR or LF anywhere in the URI, so a `&#10;` (which
  # survives XML attribute normalisation as a real newline) inside a
  # colour is no part of it: usvg reads `#ff0000`, and so must the scan.
  it "drops a newline reference inside a plain data: body, as data-url does" do
    doc = in_image.call("data:image/svg+xml,&lt;svg xmlns='http://www.w3.org/2000/svg' width='20' height='20'&gt;&lt;rect width='20' height='20' fill='%23ff&#10;0000'/&gt;&lt;/svg&gt;")
    red.call(doc).should be_true
  end

  # burl-ff, 2026-10-15 (F1, BLOCKING): `xml_unescape` indexed and sliced
  # by character, and on a value that is not ASCII-only each of those
  # walks from the start, so its cost was entities x length: a payload of
  # 5,000 x "é&amp;amp;" (55 KB) took 4.9 s, 10,000 took 41 s, where resvg
  # needs 0.2 ms. The ASCII control is timed beside it, so a slow machine
  # is not mistaken for the bug.
  it "decodes a non-ASCII data: value in time linear in its length" do
    doc = ->(unit : String, n : Int32) {
      in_image.call("data:image/svg+xml,&lt;svg xmlns='http://www.w3.org/2000/svg' width='20' height='20'&gt;&lt;desc&gt;#{unit * n}&lt;/desc&gt;&lt;rect width='20' height='20' fill='%23ff0000'/&gt;&lt;/svg&gt;")
    }
    red.call(doc.call("é&amp;amp;", 2_500)).should be_true
    ascii = doc.call("e&amp;amp;", 5_000)
    t = Time.instant
    Burl::UI::SvgRaster.local_only(ascii).nil?.should be_false
    ascii_took = Time.instant - t
    utf8 = doc.call("é&amp;amp;", 5_000)
    t = Time.instant
    Burl::UI::SvgRaster.local_only(utf8).nil?.should be_false
    took = Time.instant - t
    (ascii_took < 500.milliseconds).should be_true, "the ASCII control took #{ascii_took.total_milliseconds} ms: the machine, not the code"
    (took < 500.milliseconds).should be_true, "5,000 x é&amp;amp; took #{took.total_milliseconds} ms (ASCII: #{ascii_took.total_milliseconds} ms)"
  end

  it "draws MAX_NESTING levels of SVG and refuses one more" do
    chain = ->(levels : Int32) {
      doc = SvgRasterSpec.svg(rect)
      (levels - 1).times { doc = in_image.call(b64.call("image/svg+xml", doc)) }
      doc
    }
    red.call(chain.call(Burl::UI::SvgRaster::MAX_NESTING)).should be_true
    Burl::UI::SvgRaster.local_only(chain.call(Burl::UI::SvgRaster::MAX_NESTING + 1)).nil?.should be_true
  end

  it "draws nested pictures in every spelling usvg reads, PNG included" do
    inner = SvgRasterSpec.svg(rect)
    escaped = String.new(SvgRasterSpec.svg(%(<rect width="20" height="20" fill="red"/>))).gsub('<', "&lt;").gsub('>', "&gt;").gsub('"', "'")
    {
      "svg, base64"              => in_image.call(b64.call("image/svg+xml", inner)),
      "svg, no MIME"             => in_image.call("data:;base64,#{Base64.strict_encode(inner)}"),
      "svg, percent-encoded"     => in_image.call("data:image/svg+xml," + URI.encode_path_segment(String.new(inner))),
      "svg, entity-escaped utf8" => in_image.call("data:image/svg+xml;utf8," + escaped),
      "svgz"                     => in_image.call(b64.call("image/svg+xml", gz.call(inner))),
      "svg in svg"               => in_image.call(b64.call("image/svg+xml", in_image.call(b64.call("image/svg+xml", inner)))),
      "png"                      => in_image.call(b64.call("image/png", SvgRasterSpec::RED_PNG)),
      "png, no MIME"             => in_image.call("data:;base64,#{Base64.strict_encode(SvgRasterSpec::RED_PNG)}"),
      "feImage"                  => SvgRasterSpec.svg(%(<filter id="f" x="0" y="0" width="1" height="1"><feImage href="#{b64.call("image/svg+xml", inner)}"/></filter><rect width="20" height="20" filter="url(#f)"/>)),
    }.each do |form, doc|
      red.call(doc).should be_true, form
    end
  end

  # What resvg is handed is what was checked: the payload re-encoded under
  # the type usvg will act on, and a type it draws nothing for blanked.
  it "hands resvg each payload re-encoded as base64, and blanks a type usvg ignores" do
    inner = SvgRasterSpec.svg(rect)
    out = String.new(Burl::UI::SvgRaster.local_only(in_image.call("data:image/svg+xml," + URI.encode_path_segment(String.new(inner)))).not_nil!)
    out.should contain(%(href="#{b64.call("image/svg+xml", inner)}"))
    out = String.new(Burl::UI::SvgRaster.local_only(in_image.call("data:;base64,#{Base64.strict_encode(SvgRasterSpec::RED_PNG)}")).not_nil!)
    out.should contain(%(href="#{b64.call("image/png", SvgRasterSpec::RED_PNG)}"))
    out = String.new(Burl::UI::SvgRaster.local_only(in_image.call(b64.call("application/xml", inner))).not_nil!)
    out.should contain(%(href=""))
  end

  # A payload with no type is a JPEG when it opens FF D8 FF, as usvg
  # sniffs it, and is labeled so. The bytes need not decode: what is
  # checked is the label resvg is handed. Bytes that differ only in the
  # first are not a JPEG, and go on to be read as an SVG, which they are
  # not, so the document is refused.
  it "labels a payload with no type that opens FF D8 FF as a JPEG, and only that" do
    jpeg = Bytes[0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46]
    out = Burl::UI::SvgRaster.local_only(in_image.call("data:;base64,#{Base64.strict_encode(jpeg)}")).try { |bytes| String.new(bytes) }
    out.to_s.should contain(%(href="#{b64.call("image/jpeg", jpeg)}"))
    near = Bytes[0x00, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46]
    Burl::UI::SvgRaster.local_only(in_image.call("data:;base64,#{Base64.strict_encode(near)}")).should be_nil
  end
end

# burl-ff, 2026-10-14 (S3): an expensive raster is reused across widths
# while it is held; a cheap one is made again at each width.
describe Burl::UI::SvgRaster::CostMemo do
  expensive = Burl::UI::SvgRaster::CostMemo::EXPENSIVE

  it "asks for the wanted width for a cheap raster" do
    memo = Burl::UI::SvgRaster::CostMemo(String).new
    memo.record("a", 448, expensive - 1.millisecond)
    memo.width_for("a", 512) { true }.should eq(512)
  end

  # Only as a reduction, which is what `WIDTH_STEP`'s comment promises
  # of every draw: burl-3a's S2 on slice 1 found this example asserting
  # the opposite (448 held, 512 wanted, 448 given: an enlargement), so an
  # expensive SVG first seen narrow stayed blurry for the session.
  it "reuses an expensive raster's width while it is held and at least as wide, and forgets it once it is not" do
    memo = Burl::UI::SvgRaster::CostMemo(String).new
    memo.record("a", 448, expensive)
    memo.width_for("a", 384) { |w| w == 448 }.should eq(448)
    memo.width_for("a", 448) { |w| w == 448 }.should eq(448)
    memo.width_for("b", 512) { true }.should eq(512)
    memo.width_for("a", 576) { false }.should eq(576)
    memo.width_for("a", 640) { true }.should eq(640)
  end

  # Wider than held: one raster at the new width, and the memo then holds
  # that width if it was expensive too. Held 448, wanted 512.
  it "re-rasterises once when the drawn box needs more than the held raster, and holds the new width" do
    memo = Burl::UI::SvgRaster::CostMemo(String).new
    memo.record("a", 448, expensive)
    memo.width_for("a", 512) { true }.should eq(512)
    memo.record("a", 512, expensive)
    memo.width_for("a", 448) { true }.should eq(512)
  end

  it "forgets everything on clear" do
    memo = Burl::UI::SvgRaster::CostMemo(String).new
    memo.record("a", 448, expensive)
    memo.clear
    memo.width_for("a", 512) { true }.should eq(512)
  end
end

# The structural half (`ui/resvg-refuse-external-images.patch`): with
# `.local_only` bypassed entirely, the raw bytes go straight to resvg,
# and the patched options still read no file. The control is resvg's own
# default options on the same bytes, which draw the file.
describe "Burl::UI::SvgRaster::Fonts and external images" do
  it "reads no file an href names even when the text scan is bypassed" do
    dir = File.tempname("svg-struct")
    Dir.mkdir(dir)
    begin
      png = File.join(dir, "red.png")
      File.write(png, SvgRasterSpec::RED_PNG)
      doc = %(<!DOCTYPE svg [<!ENTITY e "<image xmlns='http://www.w3.org/2000/svg' href='#{png}' width='20' height='20'/>">]>) +
            %(<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">&e;<image href="#{png}" width="20" height="20"/></svg>)
      raw = ->(options : Burl::UI::LibResvg::Options) {
        tree = uninitialized Burl::UI::LibResvg::RenderTree
        rc = Burl::UI::LibResvg.resvg_parse_tree_from_data(doc.to_unsafe.as(LibC::Char*), doc.bytesize, options, pointerof(tree))
        if rc == Burl::UI::LibResvg::RESVG_OK && !Burl::UI::LibResvg.resvg_is_image_empty(tree)
          SvgRasterSpec.ink(Burl::UI::SvgRaster::Tree.new(tree, 20.0, 20.0).render(20).not_nil!)
        else
          0
        end
      }
      raw.call(SvgRasterSpec.fonts.options).should eq(0)
      raw.call(Burl::UI::LibResvg.resvg_options_create).should eq(400)
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
