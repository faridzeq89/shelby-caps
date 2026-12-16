import 'package:flutter_test/flutter_test.dart';
import 'package:pos_boutique/features/sales/discount_input.dart';

void main() {
  const total = 85000; // $850.00

  test('en pesos el descuento es lo escrito', () {
    expect(
      discountCentsFromInput('85', percent: false, grossCents: total),
      8500,
    );
    expect(
      discountCentsFromInput('12.50', percent: false, grossCents: total),
      1250,
    );
  });

  test('en % se calcula sobre el total y se redondea al centavo', () {
    expect(
      discountCentsFromInput('10', percent: true, grossCents: total),
      8500,
    );
    expect(discountCentsFromInput('7.5', percent: true, grossCents: 9999), 750);
  });

  test('acepta coma decimal', () {
    expect(
      discountCentsFromInput('2,5', percent: true, grossCents: 10000),
      250,
    );
  });

  test('nunca pasa del total ni baja de cero', () {
    expect(
      discountCentsFromInput('150', percent: true, grossCents: total),
      total,
    );
    expect(
      discountCentsFromInput('2000', percent: false, grossCents: total),
      total,
    );
    expect(discountCentsFromInput('-5', percent: true, grossCents: total), 0);
    expect(discountCentsFromInput('', percent: true, grossCents: total), 0);
    expect(discountCentsFromInput('abc', percent: false, grossCents: total), 0);
  });

  test('avisa cuando lo escrito se pasa', () {
    expect(
      discountInputError('101', percent: true, grossCents: total),
      isNotNull,
    );
    expect(discountInputError('100', percent: true, grossCents: total), isNull);
    expect(
      discountInputError('851', percent: false, grossCents: total),
      isNotNull,
    );
    expect(
      discountInputError('850', percent: false, grossCents: total),
      isNull,
    );
  });
}
