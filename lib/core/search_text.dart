/// Búsqueda de texto tolerante, compartida por los buscadores de la app.
///
/// Reglas (30 nov 2026, el cliente reportó "el buscador no funciona"):
/// - Sin mayúsculas ni acentos: "bolso" encuentra "Bolsó", "nino" encuentra
///   "Niño". En el mostrador nadie teclea acentos en el teléfono.
/// - Cada palabra se busca por separado y TODAS deben aparecer, en el campo
///   que sea (nombre, marca, categoría, SKU, talla, color, código): "new era
///   rojo" encuentra la gorra "New Era 59Fifty" de color "Rojo". El orden de
///   las palabras no importa.
library;

const _from = 'áàäâãåéèëêíìïîóòöôõúùüûñç';
const _to = 'aaaaaaeeeeiiiiooooouuuunc';

/// Minúsculas, sin acentos y con los espacios colapsados.
String normalizeSearch(String text) {
  final buf = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = _from.indexOf(ch);
    buf.write(i >= 0 ? _to[i] : ch);
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// ¿El texto [haystack] (ya normalizado con [normalizeSearch]) contiene todas
/// las palabras de [query]? Una consulta vacía coincide con todo.
bool matchesSearch(String query, String haystack) {
  final words = normalizeSearch(query).split(' ').where((w) => w.isNotEmpty);
  for (final w in words) {
    if (!haystack.contains(w)) return false;
  }
  return true;
}
