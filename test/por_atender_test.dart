import 'package:flutter_test/flutter_test.dart';

import 'package:pos_boutique/features/home/por_atender.dart';

/// "Por atender" en Inicio: avisos que llevan directo a su pantalla. Vacío no
/// se esconde, dice "Todo al día" (eso lo pinta la pantalla).
void main() {
  final ahora = DateTime(2026, 12, 11, 10);

  group('contarApartados', () {
    test('vencido = ya pasó; por vencer = dentro de 2 días', () {
      final c = contarApartados([
        DateTime(2026, 12, 10, 18), // ayer: vencido
        DateTime(2026, 12, 11, 9), // hoy a las 9, ya pasó: vencido
        DateTime(2026, 12, 11, 20), // hoy más tarde: por vencer
        DateTime(2026, 12, 13, 23), // en 2 días: por vencer
        DateTime(2026, 12, 14, 0, 1), // en 3 días: todavía no
      ], ahora);
      expect(c.vencidos, 2);
      expect(c.porVencer, 2);
    });

    test('sin apartados no hay nada', () {
      final c = contarApartados(const [], ahora);
      expect(c.vencidos, 0);
      expect(c.porVencer, 0);
    });
  });

  group('avisosPorAtender', () {
    test('todo en cero = lista vacía', () {
      expect(avisosPorAtender(const PorAtenderConteos()), isEmpty);
    });

    test('lo urgente va primero y cada aviso sabe a dónde lleva', () {
      final avisos = avisosPorAtender(const PorAtenderConteos(
        recoleccionesNuevas: 2,
        apartadosVencidos: 1,
        apartadosPorVencer: 3,
        stockBajo: 5,
        notasPendientes: 4,
      ));
      expect(avisos.map((a) => a.destino), [
        AvisoDestino.apartados, // vencidos
        AvisoDestino.recolecciones,
        AvisoDestino.apartados, // por vencer
        AvisoDestino.notas,
        AvisoDestino.stockBajo,
      ]);
      expect(avisos.first.tono, AvisoTono.urgente);
      expect(avisos[1].tono, AvisoTono.nuevo);
    });

    test('singular y plural en el texto', () {
      final uno = avisosPorAtender(
          const PorAtenderConteos(recoleccionesNuevas: 1, stockBajo: 1));
      expect(uno.map((a) => a.titulo),
          ['1 recolección nueva', '1 producto con poco stock']);
      final varios = avisosPorAtender(
          const PorAtenderConteos(recoleccionesNuevas: 3, stockBajo: 7));
      expect(varios.map((a) => a.titulo),
          ['3 recolecciones nuevas', '7 productos con poco stock']);
    });
  });
}
