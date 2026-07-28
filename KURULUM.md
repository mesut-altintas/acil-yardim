# AcilYardım — Kurulum ve Kullanım Kılavuzu

Bu belge iki kısımdan oluşur: **geliştirici kurulumu** (1-6) ve **cihazda
kullanım** (7-9). Uygulamayı bir telefona kurup kullanacaksan doğrudan
7. bölümden başlayabilirsin — oradaki izinler verilmeden acil tetikleyici
çalışmaz.

## Ön Gereksinimler
- Flutter SDK 3.32+ (geliştirmede 3.44.8 kullanılıyor)
- Node.js 22 (Cloud Functions çalışma zamanı)
- Firebase CLI (`npm install -g firebase-tools`)
- Twilio hesabı (trial veya paid)
- iOS derlemesi için Xcode'lu bir Mac

---

## 1. Firebase Projesi

```bash
firebase login
cd AcilYardım
firebase init
```

Seçenekler:
- ✅ Firestore
- ✅ Functions (Node.js, JavaScript)
- ✅ Emulators (Functions, Firestore, Auth)

---

## 2. Twilio Yapılandırması

Cloud Functions kimlik bilgilerini **`functions/.env` dosyasından**
`process.env` ile okur. `firebase functions:config:set` **kullanılmıyor** —
o yöntemle ayarlanan değerler koda hiç ulaşmaz.

`functions/.env` dosyası oluştur (asla commit etme):

```bash
TWILIO_SID=ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
TWILIO_TOKEN=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
TWILIO_WHATSAPP=whatsapp:+14155238886
```

> `TWILIO_WHATSAPP` değeri Twilio Sandbox için `whatsapp:+14155238886`
> şeklindedir. Production'da kendi onaylı WhatsApp numaranı kullan.

---

## 3. Cloud Functions Deploy

```bash
cd functions
npm install
cd ..
firebase deploy --only functions
```

Yerel test için: `firebase emulators:start --only functions,firestore`

---

## 4. Flutter Yapılandırması

### google-services.json (Android)
Firebase Console → Proje Ayarları → Android uygulaması ekle
- Package name: **`com.MesutAltintas.AcilYardim`**
- Dosyayı `android/app/` klasörüne koy

### GoogleService-Info.plist (iOS)
Firebase Console → Proje Ayarları → iOS uygulaması ekle
- Bundle ID: **`com.MesutAltintas.AcilYardim`**
- Dosyayı Xcode'da `Runner/` klasörüne sürükle

### Bağımlılıklar
```bash
flutter pub get
```

---

## 5. Derleme ve Kurulum

```bash
# Android
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk

# iOS (imzalı kurulum için Xcode gerekir)
flutter build ios --release
```

Android'de release imzası `android/key.properties` üzerinden çözülür.
Bu dosya yoksa release derlemesi debug anahtarıyla imzalanır ve mevcut
kurulumun üzerine yazılamaz (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`).

---

## 6. Twilio WhatsApp Sandbox Aktivasyonu

Her acil kişi şu adımı bir kez tamamlamalı:
1. WhatsApp'ı aç
2. `+1 415 523 8886` numarasına mesaj at
3. Mesaj içeriği: `join [sandbox-kelimesi]`
   (Twilio Console → Messaging → Try it out → Send a WhatsApp message)

> **Sandbox sınırı: günde 50 mesaj.** TSİ 03:00'te (UTC 00:00) sıfırlanır.
> Test ederken bu kotayı hızla tüketebilirsin.

---

## 7. Telefonda Verilmesi Gereken İzinler

**Bu bölüm atlanırsa uygulama açılır, giriş yapılır, her şey normal görünür
— ama acil tetikleyici çalışmaz.** İzinlerin eksikliği çoğu durumda hata
mesajı üretmez.

### Android — zorunlu izinler

| İzin | Nerede | Neden |
|---|---|---|
| Konum: **Her zaman izin ver** | İlk açılışta sorulur | Arka planda GPS |
| Bildirimler | İlk açılışta sorulur | FCM uyarıları |
| **Telefon araması** | İlk açılışta sorulur | Otomatik arama |
| SMS | Ayarlar ekranından | Cihazdan SMS |
| **Diğer uygulamaların üzerinde göster** | İlk açılışta sorulur | **Otomatik arama bunsuz çalışmaz** |
| Pil optimizasyonundan muafiyet | Uygulama sorar | Arka planda hayatta kalma |

"Diğer uygulamaların üzerinde göster" izni şaşırtıcı görünebilir ama
zorunludur: Android 10+ arka plandan ekran açmayı engeller ve aramayı
sessizce iptal eder. Bu izin, engelin belgelenmiş muafiyetlerinden biridir.

### Android — Erişilebilirlik Servisi (kilitli ekran için)

**Ayarlar → Erişilebilirlik → İndirilen uygulamalar → AcilYardım Ses Tuşu → Aç**

⚠️ **Her APK kurulumundan sonra yeniden açılmalı.** Android güvenlik gereği
bu servisi her kurulumda kapatır. Servis kapalıyken ekran kilitliyken
tuş basışları uygulamaya hiç ulaşmaz.

### Xiaomi / MIUI — ek adımlar

MIUI'de standart izinler yetmez:

- **Ayarlar → Uygulamalar → Uygulamaları yönet → AcilYardım → Diğer izinler**
  - **Arka planda çalışırken açılır pencere göster** → aç
  - **Diğer uygulamaların üzerinde göster** → aç
- **Otomatik başlatma** → aç
- Geliştirici seçenekleri → **Varsayılan USB yapılandırması → Dosya aktarımı**
  (yalnızca USB ile geliştirme yapıyorsan; MIUI aksi halde ADB bağlantısını
  sürekli düşürür)

### iOS

- Konum: **Always** seçilmeli
- Bildirimler: izin verilmeli
- **Otomatik arama iOS'ta mümkün değil.** iOS uygulamaların programatik
  olarak arama başlatmasına izin vermez. Uygulama numarayı çeviricide açar,
  arama tuşuna kullanıcının basması gerekir. Bu bir eksiklik değil,
  platform kısıtıdır.

---

## 8. Tetikleme Nasıl Çalışır

Tetikleme yöntemi platforma göre değişir.

### Ekrandan (her iki platform)

Ana ekranda **ACİL** ve **GÜVENDEYİM** butonlarını **3 saniye basılı tut**.
Erken bırakırsan iptal olur.

### Android — ses tuşunu basılı tut

Ses **açma** → **ACİL** · Ses **kapatma** → **GÜVENDEYİM**

Eşik **3 saniye**. Sistem, olaylar arasında 4 saniyeden uzun sessizlik
olursa "bırakıldı" sayar ve sayacı sıfırlar.

### Android — AB Shutter 3

AB Shutter basılı tutmaz, her basış anlık bir tıktır. Bu yüzden:

**Normal temponla, 3-4 kez üst üste bas.**

Kural şu: ilk basıştan itibaren **toplam 3 saniye** geçmeli ve iki basış
arası **4 saniyeyi aşmamalı**. Yani ~1-2 saniye arayla 3 basış yeterli;
acele etmene gerek yok. Tek bir basış ya da uzun aralıklarla basmak
tetiklemez — bu kasıtlıdır, yanlış alarmı önler.

İlk basışta **hafif bir titreşim** hissedersin; bu "sistem seni duydu"
demektir, basmaya devam et. Eşik dolduğunda titreşim güçlenir.

⚠️ **Uzun süre kullanılmadıysa ilk basış yutulur.** AB Shutter pil tasarrufu
için Bluetooth bağlantısını kendisi keser. İlk basış yalnızca cihazı
uyandırır ve olaya dönüşmez; uyanma 1,5-3 saniye sürer. Titreşim
gelmiyorsa bir kez daha bas.

### iOS — çift basış

**2 saniye içinde** ses tuşuna iki kez bas.
Ses açma → ACİL · Ses kapatma → GÜVENDEYİM

İlk basışta titreşim gelir; pencere kısa olduğu için ikinciyi ona göre
zamanla.

### Apple Watch

Watch uygulamasından da tetiklenebilir; komut `WCSession` üzerinden
telefona iletilir.

---

## 9. Kurulum Sonrası Doğrulama

Sırayla:

1. Uygulamayı **en az bir kez aç** — kurulum sonrası açılmadan kilitli
   ekran tetiklemesi çalışmaz (olay kanalı ancak uygulama açılınca kurulur)
2. Google/Apple/e-posta ile giriş yap
3. Ayarlar ekranından acil kişi ekle, WhatsApp sandbox onayını aldığından
   emin ol
4. Ana ekrandaki **ACİL** butonunu 3 saniye basılı tutarak dene
   (ekranda "3 sn basılı tut" yazar; erken bırakırsan iptal olur)
5. Ekranı kilitle ve gerçek tetikleyiciyle (ses tuşu / AB Shutter) dene
6. Android'de erişilebilirlik servisinin hâlâ açık olduğunu kontrol et

### Sorun giderme

| Belirti | Muhtemel sebep |
|---|---|
| Kilitli ekranda hiç tetiklenmiyor | Erişilebilirlik servisi kapalı (kurulumdan sonra sıfırlanır) veya uygulama kurulumdan beri hiç açılmadı |
| Tetikleniyor, mesaj gidiyor, **arama olmuyor** | "Diğer uygulamaların üzerinde göster" izni yok (Android), veya MIUI'de arka plan açılır pencere izni kapalı |
| Mesaj gitmiyor | `functions/.env` eksik/yanlış, ya da Twilio sandbox 50 mesaj kotası dolmuş |
| Kişi mesaj almıyor | O kişi sandbox `join` adımını yapmamış |
| AB Shutter tepki vermiyor | Uzun boştalıktan sonra ilk basış yutulur — tekrar bas; ya da basışlar arası 4 sn'yi aşıyor (sayaç sıfırlanır) |
| iOS'ta arama otomatik başlamıyor | Beklenen davranış — iOS platform kısıtı |

---

## Firestore Güvenlik Kuralları

```bash
firebase deploy --only firestore:rules
```

---

## Geliştirici Notları

Mimari, Firestore şeması ve tasarım kararları için
[CLAUDE.md](CLAUDE.md) ve
[.claude/docs/architectural_patterns.md](.claude/docs/architectural_patterns.md).

- Cloud Function timeout: çok kişi varsa `timeoutSeconds: 120`
  (`functions/index.js` içinde ayarlı)
- Twilio Trial: yalnızca doğrulanmış numaralara arama yapılabilir
