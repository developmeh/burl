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
// A still wash: dawn peach at the top easing into lavender, a soft light
// from the upper left, and paper grain. Reads no clock, so it never redraws.
float easeInOutCubic(float x) { return x < 0.5 ? 4.0*x*x*x : 1.0 - pow(-2.0*x + 2.0, 3.0) / 2.0; }
void main() {
    vec2 uv = fragTexCoord;                       // 0..1, y down
    vec2 px = uv * resolution;
    float t = easeInOutCubic(clamp(uv.y, 0.0, 1.0));
    vec3 top = vec3(0.995, 0.93, 0.86);           // peach
    vec3 mid = vec3(0.97, 0.92, 0.95);            // rose mist
    vec3 bot = vec3(0.90, 0.90, 0.985);           // lavender
    vec3 col = t < 0.5 ? mix(top, mid, t * 2.0) : mix(mid, bot, t * 2.0 - 1.0);
    // light pooling from the upper left, eased falloff
    float d = length((px - vec2(0.0, 0.0)) / max(resolution.x, resolution.y));
    col += vec3(0.03, 0.025, 0.0) * (1.0 - smoothstep(0.0, 0.9, d));
    // paper grain, one pixel
    col += (hash2(floor(px)) - 0.5) * 0.012;
    finalColor = vec4(col, 1.0);
}
