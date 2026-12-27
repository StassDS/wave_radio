// Общее для всех сцен. Порядок uniform совпадает с SceneRenderer в
// lib/visualizer/scenes/scene_renderer.dart: менять только вместе.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;    // секунды
uniform float uTravel;  // пройденный путь: быстрее на громкой музыке
uniform float uSpin;    // накопленный поворот, подталкивается ударами
uniform vec4 uSound;    // басы, середина, верха, удар (0…1)
uniform float uLevel;   // общая громкость
uniform vec3 uA;        // цвета сцены
uniform vec3 uB;
uniform vec3 uC;
uniform float uLite;    // 1 — облегчённый расчёт для слабых видеочипов
uniform sampler2D uBands;  // спектр: x от низких частот к высоким

out vec4 fragColor;

#define BASS uSound.x
#define MID uSound.y
#define TREBLE uSound.z
#define BEAT uSound.w

// Громкость частоты x (0 — басы, 1 — самые высокие).
float band(float x) { return texture(uBands, vec2(clamp(x, 0.01, 0.99), 0.5)).r; }

mat2 rot(float a) {
  float c = cos(a), s = sin(a);
  return mat2(c, -s, s, c);
}

// Случайные числа без синуса: они нужны на каждом шаге луча, а синус дорогой.
float hash1(float n) {
  n = fract(n * 0.1031);
  n *= n + 33.33;
  return fract(n * (n + n));
}
float hash2(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}
float hash3(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.zyx + 31.32);
  return fract((p.x + p.y) * p.z);
}

// Плавный переход по трём цветам сцены.
vec3 ramp(float x) {
  x = fract(x) * 3.0;
  vec3 c = mix(uA, uB, smoothstep(0.0, 1.0, x));
  c = mix(c, uC, smoothstep(1.0, 2.0, x));
  return mix(c, uA, smoothstep(2.0, 3.0, x));
}

float sdBox(vec3 p, vec3 b) {
  vec3 q = abs(p) - b;
  return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0);
}

float sdOcta(vec3 p, float s) {
  p = abs(p);
  return (p.x + p.y + p.z - s) * 0.57735;
}

// Координаты с центром в середине экрана; короткая сторона — от -1 до 1.
vec2 centered() {
  vec2 p = FlutterFragCoord().xy * 2.0 - uSize;
  return vec2(p.x, -p.y) / min(uSize.x, uSize.y);
}

// Мягко ограничивает яркость и затемняет углы.
vec4 finish(vec3 c) {
  vec2 v = FlutterFragCoord().xy / uSize - 0.5;
  c *= 1.0 - dot(v, v) * 0.9;
  c = c / (1.0 + max(c.r, max(c.g, c.b)) * 0.35);
  // шум прячет полосы на тёмных переходах
  c += (hash2(FlutterFragCoord().xy + fract(uTime)) - 0.5) / 160.0;
  return vec4(clamp(c, 0.0, 1.0), 1.0);
}
