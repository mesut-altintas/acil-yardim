import 'package:flutter_test/flutter_test.dart';
import 'package:acil_yardim/utils/phone.dart';

void main() {
  const expected = '+905321234567';

  group('normalizePhone — yaygın girdi biçimleri', () {
    test('0 ile başlayan yerel biçim', () {
      expect(normalizePhone('0532 123 45 67'), expected);
    });

    test('+90 ile uluslararası biçim', () {
      expect(normalizePhone('+90 532 123 45 67'), expected);
    });

    test('0 olmadan', () {
      expect(normalizePhone('532 123 45 67'), expected);
    });

    test('parantez ve tire', () {
      expect(normalizePhone('+90 (532) 123-45 67'), expected);
    });

    test('boşluksuz', () {
      expect(normalizePhone('05321234567'), expected);
    });
  });

  group('normalizePhone — daha önce bozulan girdiler', () {
    // iOS rehberi numaraları kırılmaz boşlukla (U+00A0) saklıyor.
    // contact_service literal ' ' ile temizlediği için bunlar
    // '+90532 123 4567' olarak kaydediliyor ve Twilio/tel:/SMS kırılıyordu.
    test('kırılmaz boşluk (U+00A0) temizlenir', () {
      expect(normalizePhone('0532\u00A0123\u00A045\u00A067'), expected);
    });

    test('ince boşluk (U+2009) temizlenir', () {
      expect(normalizePhone('0532\u2009123\u200945\u200967'), expected);
    });

    test('00 uluslararası önek', () {
      expect(normalizePhone('0090 532 123 45 67'), expected);
    });

    test('+ olmadan başta 90', () {
      expect(normalizePhone('90 532 123 45 67'), expected);
    });

    test('nokta ile ayrılmış', () {
      expect(normalizePhone('0532.123.45.67'), expected);
    });
  });

  group('normalizePhone — sınır durumlar', () {
    test('null boş string döner', () {
      expect(normalizePhone(null), '');
    });

    test('boş string', () {
      expect(normalizePhone(''), '');
    });

    test('sadece boşluk', () {
      expect(normalizePhone('   '), '');
    });

    test('rakam içermeyen girdi', () {
      expect(normalizePhone('bilinmiyor'), '');
    });

    test('sabit hat da desteklenir', () {
      expect(normalizePhone('0212 123 45 67'), '+902121234567');
    });
  });

  group('normalizePhone — idempotent', () {
    test('normalize edilmiş numara değişmez', () {
      expect(normalizePhone(expected), expected);
    });

    test('iki kez uygulamak aynı sonucu verir', () {
      const messy = '0532 (123) 45-67';
      expect(normalizePhone(normalizePhone(messy)), normalizePhone(messy));
    });
  });
}
