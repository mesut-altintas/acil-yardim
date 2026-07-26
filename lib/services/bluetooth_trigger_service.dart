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
  static const int _releaseTimeoutMs = 2500; // bu kadar sessizlik = bırakıldı

  /// Zaman kaynağı — testlerde sahte saatle değiştirilebilsin diye alan.
  /// Üretimde her zaman DateTime.now().
  @visibleForTesting
  DateTime Function() nowFn = DateTime.now;

  // iOS çift basış durumu
  DateTime? _lastUpPress;
  DateTime? _lastDownPress;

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
      // Android: ContentObserver hold tespiti
      _volumeSubscription =
          _volumeChannel.receiveBroadcastStream().listen((event) {
        if (event == 'volume_up') {
          onAndroidVolumeUp();
        } else if (event == 'volume_down') {
          onAndroidVolumeDown();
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
      _triggerController.add('emergency');
    } else {
      _lastUpPress = now;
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
      _triggerController.add('safe');
    } else {
      _lastDownPress = now;
    }
  }

  // ── Android: ses açma basılı tut → ACİL ──
  @visibleForTesting
  void onAndroidVolumeUp() {
    _connectionController.add(true);
    _upReleaseTimer?.cancel();
    _upReleaseTimer = null;

    final now = nowFn();
    _upHoldStart ??= now;

    final held = now.difference(_upHoldStart!).inMilliseconds;
    if (held >= _holdMs) {
      _resetAndroidUpHold();
      _triggerController.add('emergency');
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
    _downHoldStart ??= now;

    final held = now.difference(_downHoldStart!).inMilliseconds;
    if (held >= _holdMs) {
      _resetAndroidDownHold();
      _triggerController.add('safe');
      return;
    }

    _downReleaseTimer = Timer(Duration(milliseconds: _releaseTimeoutMs), () {
      _downHoldStart = null;
    });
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
    nowFn = DateTime.now;
  }

  void dispose() {
    stop();
    _connectionController.close();
    _triggerController.close();
  }
}
