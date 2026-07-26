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

  group('Android — basılı tutma (eşik: 3000 ms, bırakma: 2500 ms)', () {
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
        // 2500 ms sessizlik → bırakıldı sayılır, sayaç sıfırlanır
        async.elapse(const Duration(milliseconds: 2600));
        service.onAndroidVolumeUp();
        async.elapse(const Duration(milliseconds: 2000));
        service.onAndroidVolumeUp(); // toplam 2000 ms, eşiğin altında
      });
      expect(t, isEmpty);
    });

    // ── REGRESYON KORUMASI ──
    // CLAUDE.md: "_releaseTimeoutMs = 2500 bridges AB Shutter's ~2.2 s
    // natural burst gap — do not lower this value."
    //
    // AB Shutter 3 sürekli event üretmez; ~2.2 saniyelik doğal boşluklar
    // bırakır. Bırakma zaman aşımı bu boşluktan kısa olursa cihaz basılı
    // tutulurken "bırakıldı" sanılır ve alarm HİÇ tetiklenmez.
    // Bu test 2500'ü 2200'ün altına düşüren her değişiklikte kırılır.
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
}
