/// Русские станции часто передают названия треков в windows-1251, а libmpv
/// трактует не-UTF-8 как latin-1 — получается «Êèíî» вместо «Кино».
/// Возвращает исправленный текст; обычные строки не меняет.
String fixIcyEncoding(String s) {
  var high = 0;
  var letters = 0;
  for (final c in s.codeUnits) {
    if (c > 0xFF) return s; // уже настоящий Unicode
    if (c >= 0xC0 || c == 0xA8 || c == 0xB8) {
      high++;
      letters++;
    } else if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
      letters++;
    }
  }
  if (high < 2) return s;
  // У кириллицы в cp1251 слова целиком из «верхних» букв, а в европейских
  // языках (Beyoncé, Señorita) они встречаются поодиночке среди латиницы.
  final words = s.split(RegExp(r'[^A-Za-z\u00A8\u00B8\u00C0-\u00FF]+'));
  final cyrillic = words.any(
    (w) => w.length >= 2 && w.codeUnits.every((c) => c >= 0xA8),
  );
  if (!cyrillic || high * 3 < letters) return s;
  return String.fromCharCodes(s.codeUnits.map(_cp1251));
}

int _cp1251(int c) {
  if (c >= 0xC0) return c - 0xC0 + 0x410;
  return switch (c) {
    0xA8 => 0x401, // Ё
    0xB8 => 0x451, // ё
    0xB9 => 0x2116, // №
    0xAA => 0x404, // Є
    0xBA => 0x454, // є
    0xAF => 0x407, // Ї
    0xBF => 0x457, // ї
    0xB2 => 0x406, // І
    0xB3 => 0x456, // і
    0x96 => 0x2013,
    0x97 => 0x2014,
    0x91 => 0x2018,
    0x92 => 0x2019,
    0x93 => 0x201C,
    0x94 => 0x201D,
    0x85 => 0x2026,
    _ => c,
  };
}
