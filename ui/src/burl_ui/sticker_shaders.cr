module Burl
  module UI
    # The first stickers burl ships (plan 1857 STAMPS S1c; Paul's list of
    # 2026-11-26, narrowed by the coordinator to the four whose look is
    # motion and math): fire, a bin on fire, a party popper and an hourglass.
    # Original drawings, one fragment shader each, to the frames Paul
    # approved ("stamp-stickers-sheet", "stamp-more-stickers").
    #
    # Each follows the stamp contract (ADR-0062): it draws alpha over the
    # note's text, transparent where it paints nothing; it reads `time`,
    # which the stamp clock wraps at `duration`; and it declares that
    # duration in a `// burl: duration N` line of its own. The two that keep
    # going (fire and the bin) use only whole-number multiples of 2 pi per
    # `duration` of 2 pi seconds, so the wrap is invisible; the two that rest
    # or restart (party, wait) are drawn from `time / duration`.
    #
    # Each also says what it is for, `// burl: for stickers` (review 2045
    # item 3 B, `ShaderPragmas`), so an edge's bind panel does not offer
    # it as a border. A file holding a copy from before that line lists it
    # in both panels, and as an edited copy under STARTER-VANISHES, until
    # the copy is replaced.
    #
    # The faces, the rocket, the mug and the tick are pictures, not math,
    # and land with plan 1857's S1d (GIF and caption stickers).
    module StickerShaders
      # Shared by every sticker below: the uniforms the icon path pushes
      # (a shader reads what it wants), the canvas as `p` with y up in
      # -1..1, and `over` for straight-alpha compositing.
      HEADER = <<-GLSL
      #version 330

      in vec2 fragTexCoord;
      in vec4 fragColor;
      out vec4 finalColor;
      uniform sampler2D texture0;
      uniform vec4 colDiffuse;

      uniform float frame;
      uniform float time;
      uniform vec2 resolution;
      uniform float open;
      uniform float phase;
      uniform vec4 fg;
      uniform vec4 bg;
      uniform vec4 accent;
      uniform float duration;

      vec4 over(vec4 top, vec4 under) {
          float a = top.a + under.a * (1.0 - top.a);
          vec3 rgb = (top.rgb * top.a + under.rgb * under.a * (1.0 - top.a)) / max(a, 0.00001);
          return vec4(rgb, a);
      }

      float cover(float d) {
          float aa = 3.0 / resolution.y;
          return 1.0 - smoothstep(-aa, aa, d);
      }

      float hash(float n) {
          return fract(sin(n * 12.9898) * 43758.5453);
      }
      GLSL

      # One flame tongue: base at `base`, `tall` high, `wid` half-wide at its
      # belly, swaying by `ph`. Returns coverage.
      FLAME = <<-GLSL

      float flame(vec2 p, float cx, float base, float tall, float wid, float ph) {
          float t = (p.y - base) / tall;
          if (t < 0.0 || t > 1.0) return 0.0;
          float sway = 0.10 * sin(time * 8.0 + ph + t * 6.0) * t * t
                     + 0.04 * sin(time * 13.0 + ph * 2.0 + t * 9.0) * t;
          float w = wid * pow(max(sin(3.14159 * pow(t, 0.7)), 0.0), 0.85) * (1.0 + 0.08 * sin(time * 11.0 + ph + t * 14.0));
          return cover(abs(p.x - cx - sway) - w);
      }
      GLSL

      FIRE_NAME = "fire"

      FIRE = HEADER + FLAME + <<-GLSL

      // burl: duration 6.28319
      // burl: for stickers
      void main() {
          vec2 p = (fragTexCoord * 2.0 - 1.0) * vec2(1.0, -1.0);
          float outer = flame(p, 0.0, -0.85, 1.7, 0.55, 0.0);
          float rim = clamp(outer - flame(p, 0.0, -0.84, 1.62, 0.5, 0.0), 0.0, 1.0);
          float inner = flame(p, 0.0, -0.85, 0.9, 0.28, 1.3);
          vec3 rgb = mix(vec3(0.97, 0.52, 0.03), vec3(1.0, 0.84, 0.18), inner);
          rgb = mix(rgb, vec3(0.74, 0.30, 0.0), rim);
          finalColor = vec4(rgb, outer);
      }
      GLSL

      BIN_NAME = "bin-on-fire"

      BIN = HEADER + FLAME + <<-GLSL

      float box(vec2 p, vec2 c, vec2 h) {
          vec2 d = abs(p - c) - h;
          return max(d.x, d.y);
      }

      // burl: duration 6.28319
      // burl: for stickers
      void main() {
          vec2 p = (fragTexCoord * 2.0 - 1.0) * vec2(1.0, -1.0);
          float fo = max(max(flame(p, -0.16, -0.2, 1.0, 0.28, 0.0), flame(p, 0.17, -0.2, 0.85, 0.22, 2.1)),
                         flame(p, 0.0, -0.2, 1.15, 0.3, 4.0));
          float fi = max(flame(p, -0.16, -0.2, 0.5, 0.14, 0.4), flame(p, 0.0, -0.2, 0.7, 0.17, 4.4));
          vec4 col = vec4(mix(vec3(0.97, 0.52, 0.03), vec3(1.0, 0.84, 0.18), fi), fo);
          float body = box(p, vec2(0.0, -0.55), vec2(0.42, 0.30));
          float lid = box(p, vec2(0.0, -0.22), vec2(0.5, 0.07));
          vec3 green = vec3(0.31, 0.50, 0.38);
          vec3 edge = vec3(0.17, 0.30, 0.22);
          col = over(vec4(mix(green, edge, smoothstep(-0.05, -0.02, body)), cover(body)), col);
          col = over(vec4(mix(vec3(0.38, 0.60, 0.45), edge, smoothstep(-0.05, -0.02, lid)), cover(lid)), col);
          finalColor = col;
      }
      GLSL

      PARTY_NAME = "party"

      PARTY = HEADER + <<-GLSL

      // The largest signed distance over a triangle's three edges (a, b, c
      // counter-clockwise, y up): negative
      // inside, and it is the distance to the nearest edge near them.
      float tri(vec2 p, vec2 a, vec2 b, vec2 c) {
          vec2 e0 = normalize(vec2(b.y - a.y, a.x - b.x));
          vec2 e1 = normalize(vec2(c.y - b.y, b.x - c.x));
          vec2 e2 = normalize(vec2(a.y - c.y, c.x - a.x));
          return max(max(dot(p - a, e0), dot(p - b, e1)), dot(p - c, e2));
      }

      // burl: duration 1.4
      // burl: for stickers
      void main() {
          vec2 p = (fragTexCoord * 2.0 - 1.0) * vec2(1.0, -1.0);
          float T = clamp(time / duration, 0.0, 1.0);
          float burst = 1.0 - (1.0 - T) * (1.0 - T) * (1.0 - T);
          vec2 a = vec2(-0.82, -0.82);
          vec2 b = vec2(-0.62, -0.12);
          vec2 c = vec2(0.08, -0.58);
          vec2 mouth = 0.5 * (b + c);
          vec4 col = vec4(0.0);
          for (int i = 0; i < 14; i++) {
              float n = float(i);
              float ang = 0.785 + (hash(n + 1.0) - 0.5) * 1.5;
              float speed = 0.5 + 0.7 * hash(n + 17.0);
              vec2 pos = mouth + vec2(cos(ang), sin(ang)) * speed * burst + vec2(0.0, -0.35) * T * T;
              float rot = hash(n + 33.0) * 6.28319 + T * 5.0 * (hash(n + 5.0) - 0.5);
              vec2 q = p - pos;
              q = vec2(cos(rot) * q.x + sin(rot) * q.y, -sin(rot) * q.x + cos(rot) * q.y);
              float d = max(abs(q.x), abs(q.y)) - 0.045;
              int k = i - (i / 5) * 5;
              vec3 rgb = k == 0 ? vec3(0.15, 0.75, 0.80) : k == 1 ? vec3(1.0, 0.85, 0.20)
                       : k == 2 ? vec3(0.65, 0.40, 0.85) : k == 3 ? vec3(1.0, 0.40, 0.50) : vec3(0.40, 0.85, 0.50);
              col = over(vec4(rgb, cover(d) * smoothstep(0.0, 0.08, T)), col);
          }
          float cone = tri(p, a, c, b);
          vec3 pink = vec3(1.0, 0.38, 0.50);
          col = over(vec4(mix(pink, vec3(0.85, 0.20, 0.30), smoothstep(-0.06, -0.02, cone)), cover(cone)), col);
          finalColor = col;
      }
      GLSL

      WAIT_NAME = "wait"

      WAIT = HEADER + <<-GLSL

      // burl: duration 3.0
      // burl: for stickers
      void main() {
          vec2 p = (fragTexCoord * 2.0 - 1.0) * vec2(1.0, -1.0);
          vec2 q = p - vec2(-0.2, 0.0);
          float u = clamp(time / duration, 0.0, 1.0);
          float hy = abs(q.y);
          float gw = 0.07 + 0.38 * clamp(hy / 0.78, 0.0, 1.0);
          float glass = max(abs(q.x) - gw, hy - 0.78);
          vec3 slate = vec3(0.36, 0.41, 0.50);
          vec3 sand = vec3(0.89, 0.69, 0.20);
          vec4 col = vec4(0.0);
          col = over(vec4(vec3(0.90, 0.93, 0.97), 0.9 * cover(glass)), col);
          float inset = glass + 0.04;
          float top = max(inset, max(0.04 - q.y, q.y - (0.04 + 0.66 * (1.0 - u))));
          float bottom = max(inset, max(-0.76 - q.y, q.y - (-0.76 + 0.66 * u)));
          col = over(vec4(sand, cover(top)), col);
          col = over(vec4(sand, cover(bottom)), col);
          float stream = (u > 0.0 && u < 1.0) ? max(abs(q.x) - 0.012, max(-0.76 + 0.66 * u - q.y, q.y - 0.04)) : 1.0;
          col = over(vec4(sand, cover(stream)), col);
          col = over(vec4(slate, cover(glass) * smoothstep(-0.035, -0.015, glass)), col);
          float caps = min(max(abs(q.y - 0.8) - 0.04, abs(q.x) - 0.5), max(abs(q.y + 0.8) - 0.04, abs(q.x) - 0.5));
          col = over(vec4(slate, cover(caps)), col);
          for (int i = 0; i < 3; i++) {
              float n = float(i);
              float k = 0.5 + 0.5 * sin(6.28319 * time / duration * 3.0 - n * 1.5);
              float d = length(p - vec2(0.52 + 0.18 * n, -0.4)) - 0.05;
              col = over(vec4(vec3(0.40, 0.45, 0.55), cover(d) * (0.3 + 0.7 * k)), col);
          }
          finalColor = col;
      }
      GLSL

      # name => GLSL source, in the order the panel lists them.
      ALL = {
        PARTY_NAME => PARTY,
        FIRE_NAME  => FIRE,
        BIN_NAME   => BIN,
        WAIT_NAME  => WAIT,
      }

      # How each plays and what the tile says, as the approved sheet words
      # them: {label, feeling, how it moves, animation}.
      META = {
        PARTY_NAME => {"party", "joy, a win", "confetti pops; rests", "once"},
        FIRE_NAME  => {"fire", "on fire, thrilled", "flickers, keeps going", "perpetual"},
        BIN_NAME   => {"bin on fire", "things go badly", "flickers, keeps going", "perpetual"},
        WAIT_NAME  => {"wait", "still loading", "sand runs, keeps going", "perpetual"},
      }
    end
  end
end
