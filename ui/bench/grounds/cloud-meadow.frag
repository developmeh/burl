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
float hash2(vec2 v) { return fract(sin(dot(v, vec2(127.1, 311.7))) * 43758.5453); }
const float PI = 3.14159265;
// burl: for ground
// A pale sky scene: an eased breathing sun, two cloud decks drifting at
// different speeds (parallax), far and near hills, and grass that sways in
// gusts. Kept light so dark text stays readable over it.
float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash2(i), hash2(i + vec2(1, 0)), u.x),
               mix(hash2(i + vec2(0, 1)), hash2(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
    float s = 0.0, a = 0.5;
    mat2 r = mat2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < 5; i++) { s += a * vnoise(p); p = r * p * 2.03 + 11.7; a *= 0.5; }
    return s;
}
float easeInOutSine(float x) { return -(cos(PI * x) - 1.0) / 2.0; }
float gust(float t) {               // eased gusts, a few overlapping periods
    return 0.55 * easeInOutSine(fract(t * 0.11)) * sin(t * 0.7)
         + 0.30 * sin(t * 1.3 + 1.1) + 0.15 * sin(t * 2.9 + 0.4);
}
void main() {
    vec2 px = fragTexCoord * resolution;
    float s = 1.0 / 260.0;                       // scene units per px: same scale in any pane
    vec2 p = vec2(px.x, resolution.y - px.y) * s; // y up from the bottom
    float H = resolution.y * s;
    float y = p.y / H;
    // sky
    vec3 col = mix(vec3(0.99, 0.95, 0.89), vec3(0.86, 0.92, 0.985), smoothstep(0.15, 1.0, y));
    // sun, breathing on an eased curve
    vec2 sun = vec2(resolution.x * s * 0.78, H * 0.80);
    float breathe = easeInOutSine(fract(time * 0.125)) ;
    breathe = 0.5 - 0.5 * cos(2.0 * PI * fract(time * 0.125));
    float sd = length(p - sun);
    col = mix(col, vec3(1.0, 0.97, 0.88), (1.0 - smoothstep(0.0, 0.55 + 0.06 * breathe, sd)) * 0.55);
    col = mix(col, vec3(1.0, 0.985, 0.93), 1.0 - smoothstep(0.10, 0.13, sd));
    // two cloud decks, far slow, near faster
    float far  = fbm(vec2(p.x * 0.9 + time * 0.020, p.y * 2.2));
    float near = fbm(vec2(p.x * 0.6 + time * 0.055 + 7.0, p.y * 1.6 + 3.0));
    float band = smoothstep(0.35, 0.65, y) * (1.0 - smoothstep(0.92, 1.0, y));
    col = mix(col, vec3(1.0), smoothstep(0.52, 0.72, far) * 0.55 * band);
    float nc = smoothstep(0.55, 0.78, near) * smoothstep(0.45, 0.75, y);
    col = mix(col, vec3(0.93, 0.94, 0.97), nc * 0.35);   // cloud shade
    col = mix(col, vec3(1.0), nc * 0.55);
    // far hills
    float h1 = H * 0.24 + 0.10 * sin(p.x * 1.3 + 0.7) + 0.06 * fbm(vec2(p.x * 1.5, 0.0));
    col = mix(col, vec3(0.80, 0.88, 0.84), (1.0 - smoothstep(h1 - 0.004, h1 + 0.004, p.y)) * 0.85);
    // near hill with swaying grass on its crest
    float g = gust(time + p.x * 0.35);
    float h2 = H * 0.13 + 0.08 * sin(p.x * 0.8 + 2.0) + 0.03 * fbm(vec2(p.x * 3.0, 1.0));
    float blade = 0.018 * pow(abs(sin(p.x * 95.0 + 0.8 * g)), 6.0) * (0.6 + 0.4 * g);
    float crest = h2 + blade;
    col = mix(col, vec3(0.72, 0.84, 0.70), 1.0 - smoothstep(crest - 0.004, crest + 0.004, p.y));
    // a few drifting seeds caught in the gust, eased rise
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float life = fract(time * 0.07 + hash(fi * 3.1));
        float rise = easeInOutSine(life);
        vec2 seed = vec2(fract(hash(fi) + time * 0.03 + 0.15 * g) * resolution.x * s,
                         h2 + 0.05 + rise * H * 0.45);
        float a = sin(PI * life);
        col = mix(col, vec3(1.0, 0.99, 0.94), (1.0 - smoothstep(0.004, 0.012, length(p - seed))) * a * 0.9);
    }
    col += (hash2(floor(px)) - 0.5) * 0.008;
    finalColor = vec4(col, 1.0);
}
