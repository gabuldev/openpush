import 'dart:convert';

/// Encodes [value] as JSON with map keys sorted and no whitespace.
///
/// The signature in a [SignedEnvelope] covers these bytes, so the CLI and the
/// device must produce exactly the same string for the same data. Only JSON
/// scalars, lists and string-keyed maps are allowed; doubles are rejected
/// because their text form is not stable across platforms.
String canonicalJson(Object? value) {
  final buffer = StringBuffer();
  _write(value, buffer);
  return buffer.toString();
}

void _write(Object? value, StringBuffer out) {
  switch (value) {
    case null:
      out.write('null');
    case bool() || int() || String():
      out.write(jsonEncode(value));
    case double():
      throw ArgumentError('doubles are not allowed in canonical JSON: $value');
    case List():
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _write(value[i], out);
      }
      out.write(']');
    case Map():
      final keys = value.keys.cast<String>().toList()..sort();
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        out.write(jsonEncode(keys[i]));
        out.write(':');
        _write(value[keys[i]], out);
      }
      out.write('}');
    default:
      throw ArgumentError('unsupported type in canonical JSON: ${value.runtimeType}');
  }
}
