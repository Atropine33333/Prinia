import 'package:flutter/services.dart';

/// 触感反馈。
///
/// 原生的「玻璃弹珠落地」是短促、带衰减回弹的波形；系统默认的
/// [HapticFeedback.vibrate] 在多数手机上是一声沉闷的长震，所以这里
/// 走单独的 MethodChannel，由 Android 侧用 VibrationEffect 播放。
class Haptics {
  static const _channel = MethodChannel('prinia/haptics');

  /// 玻璃弹珠落地：只弹一次，一记短促清脆的「哒」。
  ///
  /// 非 Android / 通道不可用时退化为一次系统最轻的 tick，
  /// 同样是单次短反馈，不会变成一声闷嗡。
  static Future<void> glassDrop() async {
    try {
      await _channel.invokeMethod<void>('glassDrop');
    } catch (_) {
      await HapticFeedback.selectionClick();
    }
  }
}
