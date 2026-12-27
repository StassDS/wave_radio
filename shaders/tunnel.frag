#version 460 core
precision highp float;
#include "common.glsl"

// Полёт по извилистому тоннелю. Стены из плит: каждая плита по окружности —
// своя частота, на громком звуке она выдвигается внутрь и светится.

vec2 bend(float z) {
  return vec2(sin(z * 0.13) * 1.7 + sin(z * 0.051) * 2.2,
              cos(z * 0.11) * 1.4 + sin(z * 0.073) * 1.2);
}

const float SECTORS = 20.0;

// Номер плиты и её громкость.
vec3 plate(vec3 p, vec2 q) {
  float a = atan(q.x, -q.y) / 6.28318 + 0.5 + p.z * 0.004;
  float s = floor(a * SECTORS);
  float row = floor(p.z / 1.1);
  float side = abs(fract((s + 0.5) / SECTORS) * 2.0 - 1.0);
  float v = band(side * 0.9 + 0.05 * hash2(vec2(s, row)));
  return vec3(fract(a * SECTORS), row, v * v * (0.45 + 0.55 * hash2(vec2(row, s))));
}

float map(vec3 p) {
  vec2 q = p.xy - bend(p.z);
  // дальше этой границы плиты не выдвигаются: их можно не считать
  float room = 2.35 - 0.85 - length(q);
  if (room > 0.12) return room;
  vec3 k = plate(p, q);
  float gapA = min(k.x, 1.0 - k.x);
  float gapZ = fract(p.z / 1.1);
  gapZ = min(gapZ, 1.0 - gapZ);
  float raise = smoothstep(0.03, 0.12, min(gapA, gapZ));
  return 2.35 - length(q) - raise * (0.1 + 0.75 * k.z);
}

void main() {
  vec2 uv = centered();
  float z0 = uTravel * 2.2;
  vec3 ro = vec3(bend(z0), z0);
  vec3 fw = normalize(vec3(bend(z0 + 2.2), z0 + 2.2) - ro);
  vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
  vec3 up = cross(fw, rt);
  uv = rot(uSpin * 0.35 + sin(uTime * 0.17) * 0.4) * uv;
  vec3 rd = normalize(fw * (1.05 - 0.09 * BEAT) + rt * uv.x + up * uv.y);

  float t = 0.4, d = 0.0;
  // облегчённо: короче тоннель, шаги крупнее и их меньше
  float far = mix(46.0, 30.0, uLite), stride = mix(0.62, 0.86, uLite);
  float limit = mix(56.0, 26.0, uLite);
  vec3 glow = vec3(0.0);
  for (int i = 0; i < 56; i++) {
    vec3 p = ro + rd * t;
    d = map(p);
    if (d < 0.004 * t || t > far || float(i) >= limit) break;
    // световые кольца летят навстречу
    float ring = abs(fract((p.z - uTime * 6.0) / 16.0) - 0.5) * 16.0;
    glow += ramp(floor((p.z - uTime * 6.0) / 16.0) * 0.27) * 0.02 *
            (0.4 + 1.5 * BEAT) / (0.25 + ring * ring * 0.8 + d * 2.0);
    t += d * stride;
  }

  vec3 p = ro + rd * t;
  vec3 k = plate(p, p.xy - bend(p.z));
  vec2 e = vec2(0.02, 0.0);
  vec3 n = normalize(vec3(map(p + e.xyy), map(p + e.yxy), map(p + e.yyx)) - map(p));
  float fog = exp(-t * 0.075);
  vec3 tint = ramp(k.y * 0.055 + hash1(k.y) * 0.12 + uTime * 0.015);

  float head = max(dot(n, -rd), 0.0);
  float edge = 1.0 - smoothstep(0.02, 0.09, min(k.x, 1.0 - k.x));
  vec3 col = tint * (0.04 + 0.28 * head * head);
  col += tint * k.z * k.z * 3.2;
  col += pow(head, 24.0) * 0.35;
  col += tint * edge * (0.25 + 0.9 * TREBLE);
  col *= fog;

  // свет в конце тоннеля
  col += mix(uB, uC, 0.5 + 0.5 * sin(uTime * 0.3)) * (1.0 - fog) * (0.05 + 0.4 * BASS + 0.2 * BEAT);
  col += glow * (0.6 + 0.6 * uLevel);
  fragColor = finish(col);
}
