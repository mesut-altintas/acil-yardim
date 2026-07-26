// Telefon numarası normalizasyonu — tek kaynak.
//
// Numara üç yerde kullanılıyor ve hepsinin aynı formatı görmesi şart:
//   • contact.phone  → Twilio WhatsApp, tel: URI, SMS, Android dial kanalı
//   • phoneRegistry doküman anahtarı → FCM token araması
//   • functions/index.js:normalizePhone → aynı mantığın JS kopyası
// İkisi ayrışırsa alarm "gönderildi" görünür ama karşı tarafa ulaşmaz.

/// Telefon numarasını E.164 formatına (`+905XXXXXXXXX`) çevirir.
///
/// Rakam dışındaki her karakteri atar — kırılmaz boşluk (U+00A0) dahil.
/// iOS rehberi numaraları sık sık NBSP ile sakladığı için bu kritik.
/// Boş veya rakam içermeyen girdide boş string döner.
String normalizePhone(String? input) {
  if (input == null) return '';

  final hasPlus = input.trimLeft().startsWith('+');
  final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';

  // Zaten uluslararası biçimde
  if (hasPlus) return '+$digits';

  // 0090... → +90...
  if (digits.startsWith('00')) return '+${digits.substring(2)}';

  // 0532... → +90532...
  if (digits.startsWith('0')) return '+90${digits.substring(1)}';

  // 905321234567 (12 hane) → +905321234567
  // TR numaraları 5/2/3/4 ile başladığı için baştaki 90 ülke kodudur.
  if (digits.startsWith('90') && digits.length == 12) return '+$digits';

  // 5321234567 → +905321234567
  return '+90$digits';
}
