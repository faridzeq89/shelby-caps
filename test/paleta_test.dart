import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/core/palette.dart';
import 'package:pos_boutique/core/theme.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/services/palette_settings.dart';

/// La app es blanco y negro, con verde, rojo y azul solo como señal. El riesgo
/// es que algo "se vea bonito" pero no se lea en el mostrador con luz encima,
/// así que aquí el contraste se mide, no se opina.
///
/// Referencia WCAG: 4.5:1 para texto normal, 7:1 para AAA.
void main() {
  double contraste(Color a, Color b) => Palette.contrast(a, b);

  for (final p in [Palette.light, Palette.dark]) {
    final modo = p.isDark ? 'oscuro' : 'claro';
    group('paleta $modo', () {
      test('el texto principal se lee de sobra', () {
        expect(contraste(p.ink, p.bg), greaterThan(7));
        expect(contraste(p.ink, p.surface), greaterThan(7));
      });

      test('el texto secundario cumple para texto normal', () {
        expect(contraste(p.inkMuted, p.bg), greaterThan(4.5));
        expect(contraste(p.inkMuted, p.surface), greaterThan(4.5));
      });

      test('los botones y las barras se leen', () {
        expect(contraste(p.onAccent, p.brand), greaterThan(7));
        expect(contraste(p.onBar, p.bar), greaterThan(7));
      });

      test('verde, rojo y azul se leen sobre fondo y tarjeta', () {
        for (final c in [p.success, p.danger, p.info]) {
          expect(contraste(c, p.bg), greaterThan(4.5));
          expect(contraste(c, p.surface), greaterThan(4.5));
        }
      });

      test('la tarjeta se separa del fondo sin depender de la sombra', () {
        expect(contraste(p.border, p.bg), greaterThan(1.1));
      });

      test('el tema sigue a la paleta', () {
        final t = buildAppTheme(p);
        expect(t.colorScheme.brightness,
            p.isDark ? Brightness.dark : Brightness.light);
        expect(t.scaffoldBackgroundColor, p.bg);
        expect(t.colorScheme.primary, p.brand);
      });

      test('el icono de un menú se lee sobre la tarjeta y el fondo', () {
        final iconos = buildAppTheme(p).iconTheme.color!;
        expect(contraste(iconos, p.surface), greaterThan(3));
        expect(contraste(iconos, p.bg), greaterThan(3));
      });
    });
  }

  group('PaletteSettings', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> guardar(String key, String value) => db
        .into(db.appSettings)
        .insertOnConflictUpdate(
            AppSettingsCompanion.insert(key: key, value: value));

    Future<PaletteSettings> cargar() async {
      final s = PaletteSettings(db);
      await s.load();
      return s;
    }

    test('de fábrica sigue al teléfono', () async {
      final s = await cargar();
      expect(s.mode, AppearanceMode.system);
      expect(s.themeMode, ThemeMode.system);
    });

    test('respeta el theme_dark viejo', () async {
      await guardar('theme_dark', 'false');
      expect((await cargar()).mode, AppearanceMode.light);
      await guardar('theme_dark', 'true');
      expect((await cargar()).mode, AppearanceMode.dark);
    });

    test('theme_mode gana sobre theme_dark', () async {
      await guardar('theme_mode', 'dark');
      await guardar('theme_dark', 'false');
      expect((await cargar()).mode, AppearanceMode.dark);
    });

    test('un valor basura cae a automático', () async {
      await guardar('theme_mode', 'azul');
      expect((await cargar()).mode, AppearanceMode.system);
    });

    test('setMode persiste', () async {
      final s = await cargar();
      await s.setMode(AppearanceMode.light);
      expect(s.themeMode, ThemeMode.light);
      expect((await cargar()).mode, AppearanceMode.light);
    });
  });

  // La tarjeta destacada de Inicio (InverseCard): negra en claro, un escalón
  // más clara que el fondo en oscuro. Texto y botón tienen que leerse.
  test('la tarjeta destacada se lee en claro y en oscuro', () {
    const l = Palette.light;
    expect(contraste(l.bg, l.ink), greaterThanOrEqualTo(7));
    expect(contraste(l.ink, l.surface), greaterThanOrEqualTo(7),
        reason: 'botón blanco con texto negro');
    const d = Palette.dark;
    expect(contraste(d.ink, d.raised), greaterThanOrEqualTo(7));
    expect(contraste(d.inkMuted, d.raised), greaterThanOrEqualTo(4.5));
    expect(contraste(d.onAccent, d.accent), greaterThanOrEqualTo(7));
  });
}
