module Burl
  module UI
    # The reference icon: a spinning three-dimensional diamond
    # (ADR-0023 §3, ticket #122).
    #
    # This is the shape the whole feature was asked for, and it is here
    # to prove the uniform contract is *sufficient* rather than merely
    # written down. Every claim §3 makes about what an icon may know is
    # exercised below by something that would look wrong without it:
    # `phase` seeds the rotation so a column of them is not a
    # screensaver, `open` scales the rotation *rate* so a row that
    # expands reads as the thing speeding up, `resolution` sets the
    # antialias width so the same source is clean in a 20px slot and a
    # 200px one, and `fg`/`bg`/`accent` are the only colours it has.
    #
    # **`time` is declared and deliberately unused.** §3 offers both
    # clocks and the diamond wants the reproducible one, so `frame` is
    # what drives the spin. Leaving `time` declared costs nothing and
    # buys the live proof of the other half of the contract: GLSL
    # optimises an unused uniform away, `GetShaderLocation` answers -1
    # for it, and `SetShaderValue` skips it — so an icon using seven of
    # the eight pays one no-op rather than one error.
    #
    # ## It is a source string, not an installed icon
    #
    # ADR-0023 §1 is emphatic that the `.burl` is a shader's only home,
    # and this does not weaken that: what is here is the *text*, which
    # has to be copied into a file's `shaders` table before any note can
    # wear it. **The icon picker is what copies it** (ticket #133): a
    # `LIBRARY` row is offered beside the file's own shaders, and
    # picking one `INSERT`s these bytes into the open `.burl` before it
    # writes the `notes.icon` that names them. So they land in the file,
    # travel with it and hash into it, exactly as a shader an assistant
    # wrote through `burl-mcp` does, and nothing burl renders is ever
    # anything but a row of the open file.
    #
    # That was not true until #133. `Burl::Shaders#create` had two
    # callers and both were specs, so wearing this diamond meant an
    # `INSERT` at the `sqlite3` shell against a file burl did not have
    # open — which is what #122's own live verification had to do.
    #
    # Raylib-free on purpose (the `icon.cr`/`icon_picker.cr` precedent):
    # this is a string, and `icon_shader_spec.cr` asserts the contract
    # against it without a GPU, a display or a window.
    module IconShaders
      # The name the diamond is expected to be installed under, and so
      # the `notes.icon` that reaches it: `shader:diamond`.
      DIAMOND_NAME = "diamond"

      # ADR-0023 §3's fixed set, in the order the renderer pushes it.
      #
      # Here rather than beside the code that pushes it because it is
      # the *contract*, not an implementation detail of one renderer:
      # this is the list an icon author writes against, and it needs to
      # be readable — and assertable — without a GPU, a window or
      # raylib. `app_icon_paint.cr` looks its locations up from this
      # array, and `icon_shaders_spec.cr` checks the shipped diamond
      # declares every name in it.
      #
      # Adding to the end is the additive change: a uniform a shader
      # does not declare resolves to location -1 and is skipped, so a
      # ninth name breaks nothing written against the first eight.
      UNIFORMS = %w[frame time resolution open phase fg bg accent]

      # ## How the solid is drawn
      #
      # An honest octahedron, solved per pixel rather than faked with a
      # rotating rhombus. The gem is `|x|/RX + |y|/ry + |z|/RX <= 1` in
      # its own space, spun about the vertical axis; for a screen pixel
      # the shader solves the four candidate faces for the front-most
      # `z` and shades that face's real normal. That is four divisions
      # and no loop over depth — cheap enough for the per-row draw
      # #125 priced, and it is what makes the facets swing across the
      # silhouette the way a solid's do rather than sliding like a
      # texture.
      #
      # **`RY_TOP` and `RY_BOT` differ, and that is not decoration.**
      # A brilliant cut has a squat crown over a long pavilion, which is
      # what makes this read as a gem — and it is also the only reason
      # the icon can catch a vertical flip. The prototype's scar (a
      # whole frame of flames pouring down from the ceiling, found by
      # rendering it rather than by reasoning about it) applies to every
      # icon that is not vertically symmetric, and a symmetric test
      # shape would have proved nothing about which way `fragTexCoord.y`
      # runs. It runs *down*, verified by looking: the crown is at the
      # top of the slot, and it takes the `p.y = -p.y` below to put it
      # there.
      DIAMOND = <<-GLSL
      #version 330

      // raylib's own fragment contract, from `rlgl`'s default vertex
      // stage. `#version 330` is line 1 because raylib prepends nothing
      // and this build is GRAPHICS_API_OPENGL_33.
      in vec2 fragTexCoord;
      in vec4 fragColor;
      out vec4 finalColor;
      uniform sampler2D texture0;
      uniform vec4 colDiffuse;

      // ADR-0023 §3, the whole set. `time` is declared and unused: see
      // the comment on this constant.
      uniform float frame;
      uniform float time;
      uniform vec2 resolution;
      uniform float open;
      uniform float phase;
      uniform vec4 fg;
      uniform vec4 bg;
      uniform vec4 accent;

      // The gem, in its own units: half-width (and half-depth), then the
      // crown and the pavilion. The pavilion is more than twice the
      // crown, which is what a brilliant cut looks like and what makes
      // this shape catch a vertical flip.
      const float RX     = 0.62;
      const float RY_TOP = 0.45;
      const float RY_BOT = 1.15;
      // Air around it, so the gem does not touch the row above.
      const float FIT    = 0.90;

      // Radians per frame. The first term is the resting spin; the
      // second is what `open` buys, and it is a rate rather than a
      // switch because the uniform arrives smoothed -- a row that
      // expands accelerates over the ramp instead of snapping.
      const float SPIN_IDLE = 0.013;
      const float SPIN_OPEN = 0.047;

      void main() {
          // 0..1 across the quad, y running down the screen, so the
          // flip is what puts the crown at the top.
          vec2 p = fragTexCoord * 2.0 - 1.0;
          p.y = -p.y;

          // **`resolution` is a vec2 for this.** The slot is not square,
          // and worse, its shape depends on the row: the marker it
          // replaces is `"v "` where the row has children and `"  "`
          // where it does not, and a space is narrower than a chevron.
          // An icon that ignored the rectangle it was given would be
          // stretched differently on every other row. So the gem's own
          // bounding box is fitted into the rect -- limited by width or
          // by height, whichever binds -- and centred in what is left.
          // `s` is pixels per gem unit and everything below is in gem
          // units, which is also what makes the antialias width one
          // real pixel at any slot size.
          //
          // (`half` is a reserved word in GLSL, rejected by name alone.
          // Hence `hs`.)
          vec2 hs = max(resolution, vec2(1.0)) * 0.5;
          float s = FIT * min(hs.x / RX, hs.y / ((RY_TOP + RY_BOT) * 0.5));
          p *= hs / max(s, 0.001);
          // The gem is taller below the girdle than above it, so its
          // centre is not the rect's centre.
          p.y += (RY_TOP - RY_BOT) * 0.5;

          float a  = phase + frame * (SPIN_IDLE + SPIN_OPEN * open);
          float ca = cos(a);
          float sa = sin(a);

          // The cross-section at this height, in the gem's own units.
          float ry = p.y > 0.0 ? RY_TOP : RY_BOT;
          float R  = 1.0 - abs(p.y) / ry;

          // The silhouette is exact: a square cross-section rotated by
          // `a` projects to a half-width of max(|cos a|, |sin a|), so
          // the outline is a rhombus that breathes between 0.707 and 1
          // of the full width as it turns. One smoothstep antialiases
          // it, and `resolution` is what makes that one pixel wide in
          // the slot burl actually gave us.
          float m  = max(abs(ca), abs(sa));
          float aa = 1.0 / max(RX * s, 0.5);
          float e  = abs(p.x) / (RX * m) + abs(p.y) / ry - 1.0;
          float cov = smoothstep(aa, -aa, e);
          if (cov <= 0.0) {
              finalColor = vec4(0.0);
              return;
          }

          // Front-most face. Each face is a sign triple; the y sign is
          // decided by the pixel, so only the four (x, z) combinations
          // are candidates, and the one with the largest z is the one
          // facing us.
          float X = p.x / RX;
          float best = -1e9;
          float bsx = 1.0;
          float bsz = 1.0;
          for (int i = 0; i < 4; i++) {
              float sx = (i < 2) ? 1.0 : -1.0;
              float sz = (i - 2 * (i / 2) == 0) ? 1.0 : -1.0;
              float den = sx * sa + sz * ca;
              if (abs(den) < 1e-5) continue;
              float Z  = (R - X * (sx * ca - sz * sa)) / den;
              float xw =  X * ca + Z * sa;
              float zw = -X * sa + Z * ca;
              // The face is a plane; only the octant it bounds is
              // actually the solid's surface.
              if (xw * sx < -1e-3 || zw * sz < -1e-3) continue;
              if (Z > best) { best = Z; bsx = sx; bsz = sz; }
          }

          vec3 col;
          if (best < -1e8) {
              // Inside the antialias band and outside every face -- one
              // pixel of edge. Shading it as a face would flicker.
              col = mix(fg.rgb, accent.rgb, 0.5);
          } else {
              float sy = p.y > 0.0 ? 1.0 : -1.0;
              vec3 nw = normalize(vec3(bsx / RX, sy / ry, bsz / RX));
              vec3 n  = normalize(vec3(nw.x * ca - nw.z * sa, nw.y,
                                       nw.x * sa + nw.z * ca));
              vec3 L  = normalize(vec3(-0.45, 0.75, 0.55));
              float diff = max(dot(n, L), 0.0);
              // The gem is the theme's ink lit toward its accent, so an
              // icon belongs to the theme rather than to whoever wrote
              // it. `bg` is what is actually behind this row -- the
              // page, or the selection band -- which is what lets the
              // facets fall away at the silhouette instead of ending on
              // a hard rim.
              col = mix(fg.rgb, accent.rgb, 0.30 + 0.70 * diff);
              col += vec3(1.0) * pow(diff, 20.0) * 0.65;
              col = mix(col, bg.rgb, 0.12 * pow(1.0 - max(n.z, 0.0), 3.0));
          }
          finalColor = vec4(col, cov);
      }
      GLSL

      # One shader burl ships, ready to be copied into a `.burl`.
      #
      # `name` is what it is installed *as* — the `shaders.name` primary
      # key, and therefore the `shader:<name>` a `notes.icon` spells —
      # while `label` is only ever drawn. Two fields rather than one
      # because the picker lists the file's own shaders by their bare
      # names, and a library row that read `diamond` in the same column
      # would be indistinguishable from one already in the file.
      record Library,
        name : String,
        label : String,
        source : String

      # **burl's built-in shader library** — what the icon picker offers
      # to install, and the only path to wearing one of these for a user
      # with no assistant (ticket #133).
      #
      # Deliberately not a set the app can grow at runtime and
      # deliberately not searched by name: the picker offers a library
      # row only where the open file has *no* shader under that name, so
      # picking one can never overwrite somebody's own `diamond` with
      # burl's. Editing a document to satisfy a menu is not a thing a
      # picker gets to do, and it is the same restraint `Shaders#delete`
      # shows in leaving a `notes.icon` naming what it just removed.
      LIBRARY = [
        Library.new(name: DIAMOND_NAME, label: "Diamond", source: DIAMOND),
      ]
    end
  end
end
