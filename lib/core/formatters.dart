/// Formatea un monto en pesos, p. ej. `$1,234.50`.
String formatoMoneda(double valor) {
  final partes = valor.toStringAsFixed(2).split('.');
  final entero = partes[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '\$$entero.${partes[1]}';
}

/// Formatea una fecha local como `DD/MM/AAAA HH:MM`.
String formatoFecha(DateTime fecha) {
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year} '
      '${dos(fecha.hour)}:${dos(fecha.minute)}';
}

/// Devuelve un código corto seguro (hasta 8 caracteres en mayúsculas) de un ID.
String codigoCorto(String id) =>
    (id.length >= 8 ? id.substring(0, 8) : id).toUpperCase();
