# AcilYardım

Acil durum bildirim uygulaması. Bir düğmeye basıldığında, önceden
tanımlanmış acil kişilere **GPS konumu içeren** WhatsApp mesajı ve push
bildirimi gider; Android'de ayrıca SMS gönderilir ve otomatik arama
başlatılır.

Uygulamanın çıkış noktası şu: acil durumda telefonu açıp uygulamayı
bulup menüde gezinmek mümkün olmayabilir. Bu yüzden tetikleme, **ekran
kilitliyken ve uygulamaya hiç dokunmadan** çalışacak şekilde tasarlandı.

## Tetikleme yolları

| Yol | Nasıl | Platform |
|---|---|---|
| Ekran butonu | **ACİL** / **GÜVENDEYİM** butonunu 3 sn basılı tut | Android · iOS |
| Ses tuşu | Ses açma/kapatma tuşunu 3 sn basılı tut | Android |
| Ses tuşu | 2 sn içinde çift basış | iOS |
| AB Shutter 3 | Bluetooth deklanşör düğmesine üst üste bas | Android |
| Apple Watch | Watch uygulamasından | watchOS |

Ses açma → **acil alarm**. Ses kapatma → **"güvendeyim"** mesajı; yanlış
alarmı düzeltmek veya durum bildirmek için.

## Nasıl çalışır

```
Tetikleyici (ses tuşu / AB Shutter / Watch / ekran)
      ↓
GPS konumu alınır  (başarısızsa son bilinen konuma düşer)
      ↓
Cloud Function 'triggerEmergency'
      ↓
Her acil kişiye:  WhatsApp (Twilio)  +  FCM push
      ↓
Cihazdan:  SMS  +  otomatik arama   (yalnızca Android)
```

Cloud Function hata verirse uygulama `tel:` ile yedek aramaya düşer.
Tüm tetiklemeler Firestore'da `triggerLogs` altında konumuyla saklanır.

## Teknoloji

| Katman | Teknoloji |
|---|---|
| Uygulama | Flutter 3.32+ (Material 3, koyu tema) |
| Kimlik | Firebase Auth — Google, Apple, e-posta |
| Veritabanı | Cloud Firestore |
| Push | Firebase Cloud Messaging |
| Sunucu | Cloud Functions v2, Node.js 22 |
| WhatsApp | Twilio |
| Android native | Kotlin — `AccessibilityService`, ön plan `Service`, `ContentObserver` |
| iOS native | Swift — `AVAudioSession` KVO, sessiz `AVAudioEngine`, `WCSession` |

## Başlarken

Kurulum, cihazda verilmesi gereken izinler ve sorun giderme için:
**[KURULUM.md](KURULUM.md)**

İzin bölümünü atlama — eksik izinlerin çoğu hata mesajı üretmez,
uygulama sağlıklı görünürken tetikleyici sessizce çalışmaz.

```bash
flutter pub get
flutter build apk --release       # Android
flutter build ios --release       # iOS
```

## Bilinen kısıtlar

- **iOS'ta otomatik arama yapılamaz.** iOS uygulamaların programatik
  olarak arama başlatmasına izin vermez; numara çeviricide açılır,
  arama tuşuna kullanıcı basar.
- **Twilio Sandbox: günde 50 mesaj.** Her acil kişinin bir kez `join`
  ile sandbox'a katılması gerekir.
- **Erişilebilirlik servisi her APK kurulumundan sonra kapanır** —
  Android güvenlik kısıtı; kilitli ekran tetiklemesi buna bağlıdır.
- Android'de otomatik arama, **"diğer uygulamaların üzerinde göster"**
  izni verilmeden çalışmaz (Android 10+ arka plan kısıtının muafiyeti).

## Geliştiriciler için

Mimari, Firestore şeması, platform kısıtları ve tasarım kararları:
[CLAUDE.md](CLAUDE.md) ·
[.claude/docs/architectural_patterns.md](.claude/docs/architectural_patterns.md)

```bash
flutter test                                    # tetikleme zamanlaması regresyon testleri
firebase emulators:start --only functions,firestore
adb logcat -s AcilYardim                        # Android cihaz logları
```
