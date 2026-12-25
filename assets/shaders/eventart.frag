#version 440
// The event's picture, its side towards the text melted away, and the change to the next one: a soft wave runs across,
// pushes the old picture ahead of it and lets the new one settle behind it. Compile with scripts/shaders.sh.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float progress;     // 0: only the old picture, 1: only the new one
    float way;          // 1: the wave runs from right to left, -1: from left to right
    float hasOld;       // 0 when there is no picture on that side: the backdrop shows
    float hasNew;
    float oldRatio;     // width / height of the picture itself, for the crop
    float newRatio;
    float textSide;     // 0: the text is at the left, 1: at the right
    float topRadius;
    float bottomRadius;
    vec2 size;
};
layout(binding = 1) uniform sampler2D oldPicture;
layout(binding = 2) uniform sampler2D newPicture;
const float TAU = 6.28318530718;
const float SOFT = 0.34;
const float SWING = 0.10;

// Fills the box with the picture, cropped, never stretched.
vec2 cover(vec2 uv, float ratio, float zoom) {
    float box = size.x / size.y;
    vec2 part = box > ratio ? vec2(1.0, ratio / box) : vec2(box / ratio, 1.0);
    return (uv - 0.5) * part / zoom + 0.5;
}

float inside(vec2 p) {
    float r = p.y < size.y * 0.5 ? topRadius : bottomRadius;
    vec2 q = abs(p - size * 0.5) - size * 0.5 + r;
    // Only the corners at the card's edge are round.
    if ((p.x < size.x * 0.5) == (textSide < 0.5)) return 1.0;
    return 1.0 - smoothstep(-0.5, 0.5, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r);
}

void main() {
    vec2 uv = qt_TexCoord0;
    float along = way > 0.0 ? 1.0 - uv.x : uv.x;
    float swing = 0.065 * sin(TAU * (uv.y * 0.80 + progress * 0.70)) + 0.035 * sin(TAU * (uv.y * 1.90 - progress * 1.10));
    float front = mix(-SOFT - SWING, 1.0 + SWING, progress);
    float passed = 1.0 - smoothstep(front, front + SOFT, along + swing);
    float crest = 4.0 * passed * (1.0 - passed);

    vec2 ripple = vec2(0.0, 0.018 * crest * sin(TAU * (uv.x * 1.5 + uv.y + progress)));
    vec2 oldUv = cover(uv + vec2(way * 0.16 * passed, 0.0) + ripple, oldRatio, 1.0 + 0.06 * passed);
    vec2 newUv = cover(uv - vec2(way * 0.16 * (1.0 - passed), 0.0) + ripple, newRatio, 1.0 + 0.12 * (1.0 - passed));
    vec4 before = texture(oldPicture, clamp(oldUv, 0.002, 0.998)) * hasOld;
    vec4 after = texture(newPicture, clamp(newUv, 0.002, 0.998)) * hasNew;
    vec4 c = mix(before, after, passed);
    c.rgb += c.a * 0.10 * crest * (1.0 - c.rgb);

    float melt = smoothstep(0.0, 0.42, textSide < 0.5 ? uv.x : 1.0 - uv.x);
    fragColor = c * melt * inside(uv * size) * qt_Opacity;
}
