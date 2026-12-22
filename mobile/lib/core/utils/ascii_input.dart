import 'package:flutter/services.dart';

/// Input formatters that keep full-width characters produced by a Japanese IME
/// out of URL and numeric fields.
class AsciiInput {
  AsciiInput._();

  /// Converts full-width ASCII (U+FF01-FF5E) to half-width and the ideographic
  /// space (U+3000) to a normal space. Other text is left untouched.
  static String normalize(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buf.writeCharCode(rune - 0xFEE0);
      } else if (rune == 0x3000) {
        buf.write(' ');
      } else {
        buf.writeCharCode(rune);
      }
    }
    return buf.toString();
  }

  /// Normalizes full-width characters only (keeps whitespace/newlines).
  static final List<TextInputFormatter> text = [_NormalizeFormatter()];

  /// For URL / host fields: normalize, then drop whitespace.
  static final List<TextInputFormatter> url = [
    _NormalizeFormatter(),
    FilteringTextInputFormatter.deny(RegExp(r'\s')),
  ];

  /// For integer fields: normalize full-width digits, then keep 0-9 only.
  static final List<TextInputFormatter> digits = [
    _NormalizeFormatter(),
    FilteringTextInputFormatter.digitsOnly,
  ];
}

class _NormalizeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = AsciiInput.normalize(newValue.text);
    if (normalized == newValue.text) return newValue;
    // Normalization is 1:1 per code point, so selection offsets stay valid.
    return newValue.copyWith(text: normalized);
  }
}
