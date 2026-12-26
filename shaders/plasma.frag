#version 460 core
precision highp float;
#include "common.glsl"

// В духе MilkDrop: прошлый кадр искривляется, гаснет и служит фоном для нового.
uniform sampler2D uPrev;

vec3 previous(vec2 uv) {
  return texture(uPrev, clamp(uv, 0.002, 0.998)).rgb;
}

void main() {
  vec2 p = centered();
  float r = length(p);
  float a = atan(p.y, p.x);

  // поле искривления: спираль, наезд и волны
  vec2 w = p;
  w *= 0.982 - 0.028 * BASS - 0.03 * BEAT + 0.008 * sin(r * 5.0 - uTime * 0.9);
  w = rot(0.012 * sin(uTime * 0.23) + 0.022 * MID * sin(uTime * 0.31 + r * 2.0)) * w;
  w += 0.006 * vec2(sin(p.y * 4.0 + uTime * 0.7), cos(p.x * 4.0 - uTime * 0.6)) * (0.6 + 1.6 * MID);
  vec2 uv = vec2(w.x, -w.y) * min(uSize.x, uSize.y) / uSize * 0.5 + 0.5;

  vec3 old = previous(uv);
  // цвет медленно перетекает, яркость гаснет
  old = mix(old, old.gbr, 0.012 + 0.02 * TREBLE);
  old = max(old * (0.962 - 0.05 * uLevel) - 0.004, 0.0);

  // кольцо спектра
  float side = abs(a) / 3.14159;
  float v = band(side);
  float breathe = 0.34 + 0.14 * BASS + 0.07 * BEAT + 0.03 * sin(uTime * 0.5);
  float line = abs(r - breathe - 0.42 * v * v * (0.7 + 0.3 * sin(a * 9.0 + uTime)));
  vec3 col = ramp(side * 0.5 + uTime * 0.04) * (0.0045 + 0.0065 * v) / (line + 0.009);

  // летающие огни на фигурах Лиссажу
  for (int i = 0; i < 5; i++) {
    float k = float(i);
    float e = band(0.1 + k * 0.19);
    vec2 c = vec2(sin(uTime * (0.31 + 0.07 * k) + k * 1.7 + uSpin),
                  cos(uTime * (0.27 + 0.05 * k) + k * 2.3 - uSpin * 0.7)) * (0.55 + 0.35 * e);
    col += ramp(k * 0.21 + uTime * 0.03) * 0.0035 * e * e / (dot(p - c, p - c) + 0.0025);
  }

  col = old + col * (0.45 + 0.4 * uLevel) * smoothstep(2.6, 0.6, r);
  // насыщенность: без неё смешанные цвета выцветают в белый
  float grey = dot(col, vec3(0.333));
  col = max(mix(vec3(grey), col, 1.05), 0.0);
  col /= 1.0 + max(max(col.r, max(col.g, col.b)) - 0.85, 0.0);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
