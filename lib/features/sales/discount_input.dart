/// Convierte lo que el cajero escribió en el campo Descuento a centavos.
///
/// [percent]: el número es un porcentaje del total ([grossCents]); si no, son
/// pesos. Siempre devuelve centavos entre 0 y el total: la venta se guarda
/// igual que siempre (un descuento en pesos), sea cual sea el modo.
int discountCentsFromInput(
  String text, {
  required bool percent,
  required int grossCents,
}) {
  final n = double.tryParse(text.trim().replaceAll(',', '.')) ?? 0;
  if (n <= 0 || grossCents <= 0) return 0;
  final cents = percent
      ? (grossCents * (n > 100 ? 100 : n) / 100).round()
      : (n * 100).round();
  return cents.clamp(0, grossCents);
}

/// Aviso si lo escrito no se puede aplicar tal cual (se recorta al máximo).
String? discountInputError(
  String text, {
  required bool percent,
  required int grossCents,
}) {
  final n = double.tryParse(text.trim().replaceAll(',', '.')) ?? 0;
  if (percent && n > 100) return 'El porcentaje no puede pasar de 100.';
  if (!percent && (n * 100).round() > grossCents) {
    return 'El descuento no puede pasar del total.';
  }
  return null;
}
