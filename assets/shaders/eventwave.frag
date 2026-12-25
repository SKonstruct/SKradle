#version 440
// The launch card's backdrop: one closed round of six colours, each over the same width, bent into waves that travel
// from right to left. Compile with scripts/shaders.sh.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float phase;        // 0 to 1, one seamless round: it is only ever multiplied by whole numbers
    float brightest;    // the lightest a colour may get (OKLab L), so text on top stays readable
    float topRadius;
    float bottomRadius;
    vec2 size;
    vec4 c0;
    vec4 c1;
    vec4 c2;
    vec4 c3;
    vec4 c4;
    vec4 c5;
};
const float TAU = 6.28318530718;

vec3 toLab(vec3 c) {
    c = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
    float l = dot(c, vec3(0.4122215, 0.5363325, 0.0514460));
    float m = dot(c, vec3(0.2119035, 0.6806995, 0.1073970));
    float s = dot(c, vec3(0.0883025, 0.2817188, 0.6299787));
    vec3 k = pow(max(vec3(l, m, s), vec3(0.0)), vec3(1.0 / 3.0));
    vec3 lab = vec3(dot(k, vec3(0.2104543, 0.7936178, -0.0040720)),
                    dot(k, vec3(1.9779985, -2.4285922, 0.4505937)),
                    dot(k, vec3(0.0259040, 0.7827718, -0.8086758)));
    return vec3(min(lab.x, brightest), lab.yz);
}

vec3 toRgb(vec3 lab) {
    vec3 k = vec3(lab.x + 0.3963378 * lab.y + 0.2158038 * lab.z,
                  lab.x - 0.1055613 * lab.y - 0.0638542 * lab.z,
                  lab.x - 0.0894842 * lab.y - 1.2914855 * lab.z);
    k = k * k * k;
    vec3 c = vec3(dot(k, vec3(4.0767417, -3.3077116, 0.2309699)),
                  dot(k, vec3(-1.2684380, 2.6097574, -0.3413194)),
                  dot(k, vec3(-0.0041961, -0.7034186, 1.7076147)));
    c = clamp(c, 0.0, 1.0);
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec3 color(float i) {
    if (i < 0.5) return c0.rgb;
    if (i < 1.5) return c1.rgb;
    if (i < 2.5) return c2.rgb;
    if (i < 3.5) return c3.rgb;
    if (i < 4.5) return c4.rgb;
    return c5.rgb;
}

float inside(vec2 p) {
    float r = p.y < size.y * 0.5 ? topRadius : bottomRadius;
    vec2 q = abs(p - size * 0.5) - size * 0.5 + r;
    return 1.0 - smoothstep(-0.5, 0.5, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r);
}

void main() {
    vec2 uv = qt_TexCoord0;
    float bend = 0.085 * sin(TAU * (uv.y * 0.70 + uv.x * 0.50 + phase))
               + 0.050 * sin(TAU * (uv.y * 1.30 - uv.x * 0.90 - 2.0 * phase))
               + 0.025 * sin(TAU * (uv.y * 2.10 + uv.x * 1.70 + 3.0 * phase));
    float at = fract(uv.x + 0.22 * uv.y + bend + phase) * 6.0;
    float i = floor(at);
    vec3 lab = mix(toLab(color(i)), toLab(color(mod(i + 1.0, 6.0))), smoothstep(0.0, 1.0, at - i));
    // A soft sheen along the waves, light and dark in equal parts.
    lab.x += 0.030 * sin(TAU * (3.0 * (uv.x + bend) + 0.8 * uv.y + 2.0 * phase));
    vec3 rgb = toRgb(lab);
    // Less than one step of noise: wide gradients would show bands.
    rgb += (fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
    fragColor = vec4(rgb, 1.0) * inside(uv * size) * qt_Opacity;
}
