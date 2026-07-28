// Bluetooth HID tetikleme servisi
// AB Shutter 3, telefona Bluetooth klavye olarak görünür.
//
// iOS davranışı (AB Shutter tek event gönderir, hold tespit edilemez):
//   Ses açma (+) 2x kısa sürede bas → ACİL
//   Ses kapatma (−) 2x kısa sürede bas → GÜVENDEYİM
//   Pencere: 2 saniye
//
// Android davranışı (ContentObserver sürekli event üretir, hold tespit edilebilir):
//   Ses açma (+) 3 saniye basılı tut → ACİL
//   Ses kapatma (−) 3 saniye basılı tut → GÜVENDEYİM
//   Tetiklemeden sonra 30 sn cooldown (yanlışlık önleme)

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class BluetoothTriggerService {
  static final BluetoothTriggerService _instance =
      BluetoothTriggerService._internal();
  factory BluetoothTriggerService() => _instance;
  BluetoothTriggerService._internal();

  static const EventChannel _volumeChannel =
      EventChannel('com.acilyardim/volume_button');

  // ── iOS: çift basış ──
  static const int _doublePressWindowMs = 2000;

  // ── Android: basılı tut ──
  static const int _holdMs = 3000;       // tetikleme eşiği
  // Bu kadar sessizlik = bırakıldı. Sahada ölçülen gerçek AB Shutter temposu
  // 2628 ve 3187 ms; eski 2500 ms değeri bunun altında kaldığı için cihazın
  // asıl tetikleyicisi kıl payı çalışmıyordu. ASLA 3200 ms'nin altına
  // düşürülmemeli — düşerse AB Shutter basılı tutulurken bırakılmış sanılır.
  static const int _releaseTimeoutMs = 4000;

  // Aynı türden tetiklemeler bu aralıkta yinelenmez (çift alarm koruması)
  static const int _triggerDebounceMs = 5000;

  /// Zaman kaynağı — testlerde sahte saatle değiştirilebilsin diye alan.
  /// Üretimde her zaman DateTime.now().
  @visibleForTesting
  DateTime Function() nowFn = DateTime.now;

  // iOS çift basış durumu
  DateTime? _lastUpPress;
  DateTime? _lastDownPress;

  // Tür bazında son tetikleme anı — çift alarm bastırması için
  final Map<String, DateTime> _lastTriggerAt = {};

  // Android hold durumu
  DateTime? _upHoldStart;
  DateTime? _downHoldStart;
  Timer? _upReleaseTimer;
  Timer? _downReleaseTimer;

  bool _isListening = false;
  bool get isListening => _isListening;

  StreamSubscription? _volumeSubscription;

  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();
  Stream<bool> get connectionStream => _connectionController.stream;

  final StreamController<String> _triggerController =
      StreamController<String>.broadcast();
  Stream<String> get triggerStream => _triggerController.stream;

  /// Basılı tutma serisi başladığında haber verir. Kilitli ekranda hiçbir
  /// görsel geri bildirim yok; kullanıcı sistemin basışını kaydettiğini
  /// ancak titreşimle anlayabiliyor. Bu sinyal olmadan birkaç basıştan
  /// sonra "çalışmıyor" sanılıp bırakılıyor.
  final StreamController<String> _holdFeedbackController =
      StreamController<String>.broadcast();
  Stream<String> get holdFeedbackStream => _holdFeedbackController.stream;

  Future<void> start() async {
    if (_isListening) return;

    if (Platform.isIOS) {
      _volumeSubscription =
          _volumeChannel.receiveBroadcastStream().listen((event) {
        if (event == 'volume_up') {
          onIosVolumeUp();
        } else if (event == 'volume_down') {
          onIosVolumeDown();
        }
      });
    } else {
      // Android: ContentObserver hold tespiti + native gerçek hold ölçümü
      _volumeSubscription =
          _volumeChannel.receiveBroadcastStream().listen((event) {
        if (event == 'volume_up') {
          onAndroidVolumeUp();
        } else if (event == 'volume_down') {
          onAndroidVolumeDown();
        } else if (event == 'volume_up_hold') {
          onAndroidHoldComplete(isUp: true);
        } else if (event == 'volume_down_hold') {
          onAndroidHoldComplete(isUp: false);
        }
      });
    }

    _isListening = true;
  }

  Future<void> stop() async {
    await _volumeSubscription?.cancel();
    _volumeSubscription = null;
    _resetAndroidUpHold();
    _resetAndroidDownHold();
    _lastUpPress = null;
    _lastDownPress = null;
    _isListening = false;
  }

  // ── iOS: ses açma 2x → ACİL ──
  @visibleForTesting
  void onIosVolumeUp() {
    _connectionController.add(true);
    final now = nowFn();
    if (_lastUpPress != null &&
        now.difference(_lastUpPress!).inMilliseconds <= _doublePressWindowMs) {
      _lastUpPress = null;
      _emitTrigger('emergency');
    } else {
      _lastUpPress = now;
      // Pencere yalnızca 2 sn; ilk basışın kaydedildiğini bilmeden
      // ikincisini zamanlamak mümkün değil
      _holdFeedbackController.add('up_started');
    }
  }

  // ── iOS: ses kapatma 2x → GÜVENDEYİM ──
  @visibleForTesting
  void onIosVolumeDown() {
    _connectionController.add(true);
    final now = nowFn();
    if (_lastDownPress != null &&
        now.difference(_lastDownPress!).inMilliseconds <= _doublePressWindowMs) {
      _lastDownPress = null;
      _emitTrigger('safe');
    } else {
      _lastDownPress = now;
      _holdFeedbackController.add('down_started');
    }
  }

  // ── Android: ses açma basılı tut → ACİL ──
  @visibleForTesting
  void onAndroidVolumeUp() {
    _connectionController.add(true);
    _upReleaseTimer?.cancel();
    _upReleaseTimer = null;

    final now = nowFn();
    if (_upHoldStart == null) {
      _upHoldStart = now;
      _holdFeedbackController.add('up_started');
    }

    final held = now.difference(_upHoldStart!).inMilliseconds;
    if (held >= _holdMs) {
      _resetAndroidUpHold();
      _emitTrigger('emergency');
      return;
    }

    // Bırakıldı mı kontrol et
    _upReleaseTimer = Timer(Duration(milliseconds: _releaseTimeoutMs), () {
      _upHoldStart = null;
    });
  }

  // ── Android: ses kapatma basılı tut → GÜVENDEYİM ──
  @visibleForTesting
  void onAndroidVolumeDown() {
    _connectionController.add(true);
    _downReleaseTimer?.cancel();
    _downReleaseTimer = null;

    final now = nowFn();
    if (_downHoldStart == null) {
      _downHoldStart = now;
      _holdFeedbackController.add('down_started');
    }

    final held = now.difference(_downHoldStart!).inMilliseconds;
    if (held >= _holdMs) {
      _resetAndroidDownHold();
      _emitTrigger('safe');
      return;
    }

    _downReleaseTimer = Timer(Duration(milliseconds: _releaseTimeoutMs), () {
      _downHoldStart = null;
    });
  }

  /// Native taraf `KeyEvent` üzerinden gerçek basılı tutma süresini ölçtü
  /// ve eşiği doldurdu. Ses seviyesi değişimine dayanan sayaçtan bağımsız
  /// çalışır — ses sonuna gelmişse veya sistem tekrar olayı üretmiyorsa
  /// tetiklemenin gerçekleşmesini sağlayan yol budur.
  @visibleForTesting
  void onAndroidHoldComplete({required bool isUp}) {
    _connectionController.add(true);
    if (isUp) {
      _resetAndroidUpHold();
      _emitTrigger('emergency');
    } else {
      _resetAndroidDownHold();
      _emitTrigger('safe');
    }
  }

  /// Aynı basıştan hem native hold ölçümü hem birikimli sayaç tetikleyebilir.
  /// Çift alarm = çift WhatsApp + çift arama demek, o yüzden aynı türden
  /// tetiklemeler kısa aralıkta bastırılıyor. Farklı türler (emergency/safe)
  /// birbirini etkilemez.
  void _emitTrigger(String kind) {
    final now = nowFn();
    final last = _lastTriggerAt[kind];
    if (last != null &&
        now.difference(last).inMilliseconds < _triggerDebounceMs) {
      return;
    }
    _lastTriggerAt[kind] = now;
    _triggerController.add(kind);
  }

  void _resetAndroidUpHold() {
    _upReleaseTimer?.cancel();
    _upReleaseTimer = null;
    _upHoldStart = null;
  }

  void _resetAndroidDownHold() {
    _downReleaseTimer?.cancel();
    _downReleaseTimer = null;
    _downHoldStart = null;
  }

  /// Singleton olduğu için testler arasında durum sızmasın diye.
  /// Stream controller'lara dokunmaz — dispose() onları kapatır ve
  /// kapanmış bir controller sonraki testlerde kullanılamaz.
  @visibleForTesting
  void resetForTesting() {
    _resetAndroidUpHold();
    _resetAndroidDownHold();
    _lastUpPress = null;
    _lastDownPress = null;
    _lastTriggerAt.clear();
    nowFn = DateTime.now;
  }

  void dispose() {
    stop();
    _connectionController.close();
    _triggerController.close();
  }
}
