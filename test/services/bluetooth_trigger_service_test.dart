import 'package:acil_yardim/services/bluetooth_trigger_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tetikleme zamanlaması regresyon testleri.
///
/// Servis singleton ve gerçek saati kullanıyor; testlerde `nowFn` sahte
/// saatle değiştirilip `FakeAsync` ile zaman ileri sarılıyor. Böylece
/// 3 saniyelik hold testi 3 saniye sürmüyor.
void main() {
  late BluetoothTriggerService service;

  setUp(() {
    service = BluetoothTriggerService();
    service.resetForTesting();
  });

  tearDown(() => service.resetForTesting());

  /// [body]'yi sahte saat altında çalıştırır ve yayılan tetiklemeleri döner.
  List<String> runWithFakeClock(void Function(FakeAsync async) body) {
    final triggers = <String>[];
    fakeAsync((async) {
      final base = DateTime(2026, 1, 1);
      service.nowFn = () => base.add(async.elapsed);
      final sub = service.triggerStream.listen(triggers.add);
      body(async);
      async.flushMicrotasks();
      sub.cancel();
      async.flushMicrotasks();
    });
    return triggers;
  }

  group('iOS — çift basış (pencere: 2000 ms)', () {
    test('pencere içinde 2 kez ses açma → emergency', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 1500));
        service.onIosVolumeUp();
      });
      expect(t, ['emergency']);
    });

    test('tam sınırda (2000 ms) hâlâ tetiklenir', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 2000));
        service.onIosVolumeUp();
      });
      expect(t, ['emergency']);
    });

    test('pencere aşılırsa (2001 ms) tetiklenmez', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 2001));
        service.onIosVolumeUp();
      });
      expect(t, isEmpty);
    });

    test('pencere içinde 2 kez ses kapatma → safe', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeDown();
        async.elapse(const Duration(milliseconds: 500));
        service.onIosVolumeDown();
      });
      expect(t, ['safe']);
    });

    test('ses açma + ses kapatma karışık → tetiklenmez', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 300));
        service.onIosVolumeDown();
      });
      expect(t, isEmpty);
    });

    test('tetikleme sonrası sayaç sıfırlanır — 3. basış tek başına tetiklemez',
        () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 500));
        service.onIosVolumeUp(); // → emergency
        async.elapse(const Duration(milliseconds: 500));
        service.onIosVolumeUp(); // yeni serinin ilki, tetiklememeli
      });
      expect(t, ['emergency']);
    });

    test('pencere aşıldıktan sonraki basış yeni serinin ilki sayılır', () {
      final t = runWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 3000)); // pencere kaçtı
        service.onIosVolumeUp(); // yeni seri başlar
        async.elapse(const Duration(milliseconds: 500));
        service.onIosVolumeUp(); // → emergency
      });
      expect(t, ['emergency']);
    });
  });

  group('Android — basılı tutma (eşik: 3000 ms, bırakma: 4000 ms)', () {
    test('3000 ms boyunca süren event akışı → emergency', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeUp();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
      });
      expect(t, ['emergency']);
    });

    test('eşiğe ulaşmadan biten akış tetiklemez', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms < 2500; ms += 500) {
          service.onAndroidVolumeUp();
          async.elapse(const Duration(milliseconds: 500));
        }
      });
      expect(t, isEmpty);
    });

    test('ses kapatma basılı tutma → safe', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeDown();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
      });
      expect(t, ['safe']);
    });

    test('bırakma zaman aşımı sonrası hold sıfırdan başlar', () {
      final t = runWithFakeClock((async) {
        service.onAndroidVolumeUp();
        // 4000 ms sessizlik → bırakıldı sayılır, sayaç sıfırlanır
        async.elapse(const Duration(milliseconds: 4100));
        service.onAndroidVolumeUp();
        async.elapse(const Duration(milliseconds: 2000));
        service.onAndroidVolumeUp(); // toplam 2000 ms, eşiğin altında
      });
      expect(t, isEmpty);
    });

    // ── REGRESYON KORUMASI ──
    // AB Shutter 3 sürekli event üretmez, doğal boşluklar bırakır. Bırakma
    // zaman aşımı bu boşluktan kısa olursa cihaz basılı tutulurken
    // "bırakıldı" sanılır ve alarm HİÇ tetiklenmez.
    //
    // 2026-07-28 saha ölçümü: gerçek cihazın ardışık basışları arasında
    // 2628 ve 3187 ms görüldü — dokümandaki ~2.2 sn varsayımından belirgin
    // biçimde yavaş. Eski 2500 ms değeri bu yüzden yetmiyordu.
    // Aşağıdaki iki test, eşiği 3200 ms'nin altına düşüren her değişiklikte
    // kırılır.
    test('AB Shutter ~2.2 sn burst boşluğu hold sayacını sıfırlamaz', () {
      final t = runWithFakeClock((async) {
        service.onAndroidVolumeUp(); // t=0
        async.elapse(const Duration(milliseconds: 2200));
        service.onAndroidVolumeUp(); // t=2200, henüz eşik altı
        async.elapse(const Duration(milliseconds: 2200));
        service.onAndroidVolumeUp(); // t=4400 → eşik aşıldı
      });
      expect(
        t,
        ['emergency'],
        reason: 'Bırakma zaman aşımı AB Shutter burst boşluğunun (~2.2 sn) '
            'altına düşürülmüş olabilir — cihaz basılı tutulurken bırakılmış '
            'sanılıyor ve alarm hiç tetiklenmiyor.',
      );
    });

    test('sahada ölçülen gerçek AB Shutter temposu tetikler', () {
      final t = runWithFakeClock((async) {
        service.onAndroidVolumeUp(); // t=0
        async.elapse(const Duration(milliseconds: 2628));
        service.onAndroidVolumeUp(); // t=2628, eşik altı
        async.elapse(const Duration(milliseconds: 3187));
        service.onAndroidVolumeUp(); // t=5815 → eşik aşıldı
      });
      expect(
        t,
        ['emergency'],
        reason: '2628 ve 3187 ms, 2026-07-28 tarihli logcat kaydından alınan '
            'gerçek basış aralıkları. Bu test kırılıyorsa bırakma zaman aşımı '
            'gerçek cihaz temposunun altına düşürülmüştür.',
      );
    });

    test('tetikleme sonrası sayaç sıfırlanır — hemen ikinci alarm olmaz', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeUp();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
        // Tetikledi; hemen gelen bir event yeniden tetiklememeli
        async.elapse(const Duration(milliseconds: 100));
        service.onAndroidVolumeUp();
      });
      expect(t, ['emergency']);
    });

    test('ses açma ve kapatma holdleri birbirinden bağımsız', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeUp();
          service.onAndroidVolumeDown();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
      });
      expect(t, ['emergency', 'safe']);
    });
  });

  group('Saha kaydı — Xiaomi 11T Pro, kilitli ekran', () {
    // 2026-07-28 16:08:43.479 → 16:08:52.913 arasında logcat'ten alınan
    // gerçek olay zamanlarının base'e göre ms cinsinden farkları.
    // Kullanıcı ses açma tuşunu kilitli ekranda ~9,4 sn basılı tuttu;
    // olayların tamamı EventSink.success ile Dart'a ulaştı ama alarm
    // tetiklenmedi. Bu test o diziyi birebir tekrar oynatır.
    const gercekOlaylarMs = <int>[
      0, 319, 902, 1094, 1504, 1549, 1820, 2342, 2542, 2743,
      2926, 2945, 3206, 3251, 4845, 5067, 5089, 7038, 7087,
      7139, 7189, 7242, 9434,
    ];

    test('gerçek olay dizisi emergency tetiklemeli', () {
      final t = runWithFakeClock((async) {
        var oncekiMs = 0;
        for (final ms in gercekOlaylarMs) {
          if (ms > oncekiMs) {
            async.elapse(Duration(milliseconds: ms - oncekiMs));
            oncekiMs = ms;
          }
          service.onAndroidVolumeUp();
        }
      });
      expect(
        t,
        contains('emergency'),
        reason:
            'Olaylar arası en büyük boşluk 600 ms (< 2500 ms release timeout) '
            've toplam süre 9,4 sn (> 3000 ms hold eşiği). Tetiklenmiyorsa '
            'hata Dart eşik mantığındadır.',
      );
    });

    // 16:39:43.133 → 16:39:56.708 arası ikinci saha kaydı. Ses seviyesi
    // ortaya sabitlendiği için basış başına tek olay üretildi; aralar
    // 2701/8043/2831 ms, yani hepsi release timeout'un üstünde.
    const seyrekOlaylarMs = <int>[0, 2701, 10744, 13575];

    test('seyrek olaylar birikimli sayaçla tetiklenemez', () {
      final t = runWithFakeClock((async) {
        var oncekiMs = 0;
        for (final ms in seyrekOlaylarMs) {
          if (ms > oncekiMs) {
            async.elapse(Duration(milliseconds: ms - oncekiMs));
            oncekiMs = ms;
          }
          service.onAndroidVolumeUp();
        }
      });
      expect(
        t,
        isEmpty,
        reason:
            'Her boşluk 2500 ms bırakma eşiğini aştığı için sayaç sürekli '
            'sıfırlanır. Ses seviyesine dayanan yolun yapısal sınırı budur.',
      );
    });
  });

  group('Native gerçek hold ölçümü', () {
    test('ses açma holdü → emergency', () {
      final t = runWithFakeClock((_) => service.onAndroidHoldComplete(isUp: true));
      expect(t, ['emergency']);
    });

    test('ses kapatma holdü → safe', () {
      final t = runWithFakeClock((_) => service.onAndroidHoldComplete(isUp: false));
      expect(t, ['safe']);
    });

    test('seyrek olaylara rağmen native hold tetikler', () {
      final t = runWithFakeClock((async) {
        // Ses seviyesi doymuş, birikimli sayaç ilerlemiyor
        service.onAndroidVolumeUp();
        async.elapse(const Duration(milliseconds: 3000));
        service.onAndroidVolumeUp();
        // Native taraf gerçek basılı tutmayı ölçüp bildiriyor
        service.onAndroidHoldComplete(isUp: true);
      });
      expect(t, ['emergency']);
    });

    test('native hold + birikimli sayaç aynı basışta çift alarm vermez', () {
      final t = runWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeUp();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
        // Birikimli sayaç tetikledi; native ölçüm de aynı basış için gelirse
        service.onAndroidHoldComplete(isUp: true);
      });
      expect(
        t,
        ['emergency'],
        reason: 'Çift alarm çift WhatsApp ve çift arama demek — bastırılmalı.',
      );
    });

    test('bastırma penceresi geçince yeni alarm verilebilir', () {
      final t = runWithFakeClock((async) {
        service.onAndroidHoldComplete(isUp: true);
        async.elapse(const Duration(milliseconds: 5000));
        service.onAndroidHoldComplete(isUp: true);
      });
      expect(t, ['emergency', 'emergency']);
    });
  });

  group('Basış geri bildirimi', () {
    /// [body]'yi sahte saat altında çalıştırır ve geri bildirim sinyallerini döner.
    List<String> feedbackWithFakeClock(void Function(FakeAsync async) body) {
      final events = <String>[];
      fakeAsync((async) {
        final base = DateTime(2026, 1, 1);
        service.nowFn = () => base.add(async.elapsed);
        final sub = service.holdFeedbackStream.listen(events.add);
        body(async);
        async.flushMicrotasks();
        sub.cancel();
        async.flushMicrotasks();
      });
      return events;
    }

    test('Android: seri başında bir kez sinyal verir, her basışta değil', () {
      final f = feedbackWithFakeClock((async) {
        service.onAndroidVolumeUp();
        async.elapse(const Duration(milliseconds: 500));
        service.onAndroidVolumeUp();
        async.elapse(const Duration(milliseconds: 500));
        service.onAndroidVolumeUp();
      });
      expect(f, ['up_started']);
    });

    test('iOS: ilk basışta sinyal verir, tetikleyen ikinci basışta vermez', () {
      final f = feedbackWithFakeClock((async) {
        service.onIosVolumeUp();
        async.elapse(const Duration(milliseconds: 500));
        service.onIosVolumeUp(); // pencere içinde → tetikler
      });
      expect(
        f,
        ['up_started'],
        reason: 'iOS penceresi 2 sn; ilk basışın kaydedildiği bilinmeden '
            'ikincisini zamanlamak mümkün değil.',
      );
    });

    test('tetikleme sonrası yeni seri yeniden sinyal verir', () {
      final f = feedbackWithFakeClock((async) {
        for (var ms = 0; ms <= 3000; ms += 500) {
          service.onAndroidVolumeUp();
          if (ms < 3000) async.elapse(const Duration(milliseconds: 500));
        }
        async.elapse(const Duration(milliseconds: 100));
        service.onAndroidVolumeUp(); // tetikleme sonrası yeni seri
      });
      expect(f, ['up_started', 'up_started']);
    });

    test('ses kapatma serisi kendi sinyalini verir', () {
      final f = feedbackWithFakeClock((_) => service.onAndroidVolumeDown());
      expect(f, ['down_started']);
    });
  });
}
