import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

TextEditingValue _run(List<TextInputFormatter> fs, String text) {
  var old = TextEditingValue.empty;
  var v = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
  for (final f in fs) {
    v = f.formatEditUpdate(old, v);
  }
  return v;
}

void main() {
  test('normalize converts full-width ASCII and ideographic space', () {
    expect(AsciiInput.normalize('ｈｔｔｐ：／／１９２．１６８．１．５０：８０８０'),
        'http://192.168.1.50:8080');
    expect(AsciiInput.normalize('あ　い'), 'あ い');
  });

  test('digits formatter turns full-width digits into ASCII digits', () {
    expect(_run(AsciiInput.digits, '２５５６５').text, '25565');
    expect(_run(AsciiInput.digits, '３０人').text, '30');
    expect(_run(AsciiInput.digits, 'abc').text, '');
  });

  test('url formatter normalizes and strips whitespace', () {
    expect(_run(AsciiInput.url, 'ｈｔｔｐ：／／ｈｏｓｔ：８０８０　').text,
        'http://host:8080');
  });

  test('text formatter keeps whitespace and newlines', () {
    expect(_run(AsciiInput.text, 'ａ\nｂ').text, 'a\nb');
  });
}
