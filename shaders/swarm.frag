#version 460 core
precision highp float;
#include "common.glsl"

// Полёт сквозь бесконечный рой: кубы и восьмигранники вращаются и растут под
// свою частоту.

const float CELL = 3.2;

vec4 cellInfo(float h) {
  return vec4(h, fract(h * 17.3), fract(h * 91.7), band(fract(h * 5.1)));
}

vec2 center(float z) { return vec2(sin(z * 0.06) * 2.6, cos(z * 0.047) * 2.0); }

// Расстояние до ближайшей фигуры; info — клетка, в которой точка.
float map(vec3 p, out vec4 info) {
  p.xy -= center(p.z);
  vec3 id = floor(p / CELL);
  vec3 q = p - (id + 0.5) * CELL;
  // коридор, по которому летит камера
  float axis = length((id.xy + 0.5) * CELL);
  info = vec4(0.0);
  if (axis < 2.8) return CELL * 0.45;
  float h = hash3(id);
  if (h < 0.42) return CELL * 0.45;
  vec4 c = cellInfo(h);
  info = c;
  float s = 0.3 + 0.62 * c.w * c.w + 0.1 * BEAT;
  // вдали от фигуры хватает шара вокруг неё, поворот считать незачем
  float ball = length(q) - s * 1.2;
  if (ball > 0.5) return ball;
  float a = uTime * (0.4 + c.y) + uSpin * (c.z - 0.5) * 2.0 + c.x * 6.28;
  q.xy = rot(a) * q.xy;
  q.yz = rot(a * 0.7) * q.yz;
  float d = c.z < 0.5 ? sdBox(q, vec3(s * 0.68)) : sdOcta(q, s * 1.15);
  return d;
}

void main() {
  vec2 uv = centered();
  float z0 = uTravel * 2.6;
  vec3 ro = vec3(center(z0), z0);
  vec3 fw = normalize(vec3(center(z0 + 5.0), z0 + 5.0) - ro);
  vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
  vec3 up = cross(fw, rt);
  uv = rot(sin(uTime * 0.11) * 0.9 + uSpin * 0.2) * uv;
  vec3 rd = normalize(fw * (1.0 - 0.08 * BEAT) + rt * uv.x + up * uv.y);

  float t = 0.3 + hash2(uv + fract(uTime)) * 0.25, d = 0.0;
  float far = mix(48.0, 25.0, uLite), stride = mix(0.72, 0.95, uLite);
  float limit = mix(62.0, 28.0, uLite);
  vec3 glow = vec3(0.0);
  vec4 c = vec4(0.0);
  bool hit = false;
  for (int i = 0; i < 62; i++) {
    vec3 p = ro + rd * t;
    d = map(p, c);
    if (d < 0.0025 * t) { hit = true; break; }
    if (d < 0.5) {
      glow += ramp(c.y) * c.w * c.w * 0.028 / (0.05 + d) * exp(-t * 0.06);
    }
    t += d * stride;
    if (t > far || float(i) >= limit) break;
  }

  vec3 back = mix(uA * 0.05, uC * 0.14, smoothstep(-0.8, 0.9, uv.y)) * (0.7 + 1.1 * BASS);
  vec3 col = back;
  if (hit) {
    vec3 p = ro + rd * t;
    vec2 e = vec2(0.012, 0.0);
    vec4 o;
    vec3 n = normalize(vec3(map(p + e.xyy, o), map(p + e.yxy, o), map(p + e.yyx, o)) - map(p, c));
    vec3 tint = ramp(c.y + uTime * 0.01);
    float dif = max(dot(n, normalize(vec3(0.5, 0.8, -0.6))), 0.0);
    float fres = pow(1.0 - max(dot(n, -rd), 0.0), 3.0);
    col = tint * (0.07 + 0.6 * dif + 1.6 * c.w * c.w) + tint * fres * (0.5 + MID);
    col += pow(max(dot(reflect(rd, n), normalize(vec3(0.3, 0.9, -0.3))), 0.0), 30.0) * 0.6;
    col = mix(back, col, exp(-t * 0.055));
  }
  col += glow * (0.6 + 0.9 * TREBLE + 0.8 * uLevel);
  fragColor = finish(col);
}
