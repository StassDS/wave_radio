#version 460 core
precision highp float;
#include "common.glsl"

// Кристалл в космосе: перетекает из одной формы в другую, бьётся в такт, а
// вокруг летит кольцо обломков — каждый слушает свою частоту.

float shape(vec3 p) {
  p.xz = rot(uSpin * 0.7 + uTime * 0.21) * p.xz;
  p.xy = rot(uTime * 0.17 + uSpin * 0.3) * p.xy;
  float size = 0.95 + 0.22 * BASS + 0.16 * BEAT;
  float octa = sdOcta(p, size * 1.35);
  float cube = sdBox(p, vec3(size * 0.62)) - 0.04;
  float ball = length(p) - size * 0.86;
  vec2 q = vec2(length(p.xz) - size * 0.75, p.y);
  float ring = length(q) - size * 0.3;
  float k = mod(uTime * 0.09, 4.0);
  float d = mix(octa, cube, smoothstep(0.55, 1.0, k));
  d = mix(d, ring, smoothstep(1.55, 2.0, k));
  d = mix(d, ball, smoothstep(2.55, 3.0, k));
  d = mix(d, octa, smoothstep(3.55, 4.0, k));
  // грани дрожат от середины и верхов
  float wave = sin(p.x * 7.0 + uTime * 1.3) * sin(p.y * 7.0 - uTime) * sin(p.z * 7.0 + uTime * 0.7);
  return d - wave * (0.03 + 0.10 * MID);
}

const float SHARDS = 18.0;

// Кольцо обломков; y — громкость ближайшего.
vec2 shards(vec3 p) {
  // кольцо лежит между двумя сферами: вне их точный расчёт не нужен
  float r = length(p);
  float away = max(1.85 - r, r - 3.55);
  if (away > 0.3) return vec2(away, 0.0);
  p.yz = rot(0.42 + 0.12 * sin(uTime * 0.2)) * p.yz;
  p.xz = rot(uTime * 0.18 + uSpin * 0.5) * p.xz;
  float a = atan(p.z, p.x) / 6.28318 * SHARDS;
  float id = floor(a + 0.5);
  float an = id / SHARDS * 6.28318;
  float side = abs(fract(id / SHARDS + 0.5) * 2.0 - 1.0);
  float v = band(side);
  p.xz = rot(an) * p.xz;
  p.x -= 2.35 + 0.35 * hash1(abs(id)) + 0.25 * v;
  p.y -= 0.18 * sin(uTime * 0.8 + id * 2.1);
  p.xy = rot(uTime * 0.6 + id) * p.xy;
  return vec2(sdBox(p, vec3(0.09, 0.08 + 0.55 * v * v, 0.09)), v);
}

float map(vec3 p, out float s) {
  s = shape(p);
  return min(s * 0.72, shards(p).x * 0.85);
}

// Звёзды и туманность в направлении d.
vec3 sky(vec3 d) {
  vec3 c = vec3(0.0);
  for (int i = 0; i < 3; i++) {
    float s = 18.0 + float(i) * 13.0;
    vec3 q = d * s + vec3(0.0, 0.0, uTravel * (0.35 + 0.2 * float(i)));
    vec3 id = floor(q);
    float h = hash3(id);
    float r = length(fract(q) - 0.5);
    c += mix(vec3(1.0), ramp(h * 7.0), 0.55) * step(0.93, h) *
         smoothstep(0.24, 0.0, r) * (0.5 + 1.2 * TREBLE);
  }
  float n = sin(d.x * 3.0 + uTime * 0.05) * sin(d.y * 4.0 - uTime * 0.04) * sin(d.z * 3.5 + 1.0);
  c += mix(uA, uC, 0.5 + 0.5 * n) * (0.05 + 0.10 * BASS) * (0.6 + 0.8 * n * n + 0.4 * n);
  return max(c, 0.0);
}

void main() {
  vec2 uv = centered();
  float a = uTime * 0.11;
  vec3 ro = vec3(sin(a) * 5.0, 1.1 * sin(uTime * 0.13), cos(a) * 5.0);
  vec3 fw = normalize(-ro);
  vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
  vec3 up = cross(fw, rt);
  vec3 rd = normalize(fw * 1.45 + rt * uv.x + up * uv.y);

  float t = 1.2, d = 0.0, s0 = 0.0, near = 9.0;
  float limit = mix(64.0, 30.0, uLite), eps = mix(0.0025, 0.006, uLite);
  bool hit = false;
  for (int i = 0; i < 64; i++) {
    d = map(ro + rd * t, s0);
    near = min(near, s0);
    if (d < eps * t) { hit = true; break; }
    t += d;
    if (t > mix(10.0, 8.5, uLite) || float(i) >= limit) break;
  }

  vec3 col = sky(rd);
  if (hit) {
    vec3 p = ro + rd * t;
    vec2 e = vec2(0.012, 0.0);
    vec3 n = normalize(vec3(map(p + e.xyy, s0), map(p + e.yxy, s0), map(p + e.yyx, s0)) - map(p, s0));
    float fres = pow(1.0 - max(dot(n, -rd), 0.0), 3.0);
    vec3 lig = normalize(vec3(0.6, 0.8, 0.3));
    float dif = max(dot(n, lig), 0.0);
    float spec = pow(max(dot(reflect(rd, n), lig), 0.0), 40.0);
    vec2 s = shards(p);
    if (s.x < shape(p)) {
      vec3 c = ramp(s.y * 0.35 + 0.15);
      col = c * (0.12 + 0.5 * dif + 1.7 * s.y * s.y) + spec * 0.5;
    } else {
      // тонкая плёнка: цвет зависит от угла
      vec3 film = ramp(dot(n, -rd) * 0.7 + p.y * 0.15 + uTime * 0.04);
      col = film * (0.10 + 0.55 * dif + 0.5 * BEAT) + sky(reflect(rd, n)) * 1.6;
      col += film * fres * (0.9 + 1.4 * BASS) + spec;
    }
  }
  // свечение вокруг кристалла
  col += mix(uA, uB, 0.5 + 0.5 * sin(uTime * 0.4)) * (0.02 + 0.16 * BASS + 0.22 * BEAT) /
         (0.25 + max(near, 0.0) * 2.2);
  fragColor = finish(col * (0.85 + 0.3 * uLevel));
}
