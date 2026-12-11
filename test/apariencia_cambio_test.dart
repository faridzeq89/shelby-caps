import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/app.dart';
import 'package:pos_boutique/core/palette.dart';
import 'package:pos_boutique/core/theme.dart';
import 'package:pos_boutique/features/auth/pin_pad.dart';
import 'package:pos_boutique/data/local/database.dart';
import 'package:pos_boutique/services/auth_controller.dart';
import 'package:pos_boutique/services/palette_settings.dart';

import 'widget_test.dart' show seedUser;

/// Cambiar la apariencia con la app abierta (o que el teléfono pase a modo
/// oscuro de noche, con "Igual que el teléfono") tiene que repintar TODO, no
/// solo lo que depende del tema. Las pestañas `const` (Más, Pedidos) y los
/// renglones que leen `AppColors` directo se quedaban con el color viejo:
/// texto negro sobre tarjeta casi negra.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await seedUser(db, name: 'Dueño', role: UserRole.admin, pin: '5678');
  });
  tearDown(() => db.close());

  Color colorDe(WidgetTester tester, String texto) =>
      tester.widget<Text>(find.text(texto).last).style!.color!;

  testWidgets('pasar a oscuro con Más abierta repinta sus renglones',
      (tester) async {
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final paleta = PaletteSettings(db);
    await paleta.setMode(AppearanceMode.light);
    final auth = AuthController(db);
    await auth.loginWithPin('5678');
    await tester.pumpWidget(BoutiquePosApp(auth: auth, db: db, paleta: paleta));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Más').last);
    await tester.pumpAndSettle();
    expect(colorDe(tester, 'Corte de caja'), Palette.light.ink);

    await paleta.setMode(AppearanceMode.dark);
    await tester.pumpAndSettle();
    expect(colorDe(tester, 'Corte de caja'), Palette.dark.ink);

    await paleta.setMode(AppearanceMode.light);
    await tester.pumpAndSettle();
    expect(colorDe(tester, 'Corte de caja'), Palette.light.ink);
  });

  // El ↵ del teclado PIN va sobre el relleno principal, que en oscuro es
  // blanco: un ícono blanco fijo desaparecía en la pantalla de entrada.
  for (final p in [Palette.light, Palette.dark]) {
    testWidgets('el ↵ del PIN se ve (${p.isDark ? 'oscuro' : 'claro'})',
        (tester) async {
      tester.view.physicalSize = const Size(700, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(p),
        home: Scaffold(
            body: PinPad(title: 'PIN', onSubmit: (_) async => null)),
      ));
      final icono =
          tester.widget<Icon>(find.byIcon(Icons.arrow_forward_rounded));
      expect(icono.color, p.onAccent);
    });
  }
}
