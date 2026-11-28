import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/notifications/notification_service.dart';
import '../../core/platform/haptics.dart';

/// 护眼阶段：关闭 / 用眼计时 / 暂停 / 远眺中。
enum EyeCarePhase { off, working, paused, resting }

/// 20-20-20 法则：每用眼 20 分钟，看向 6 米（20 英尺）外 20 秒。
class EyeCareState {
  final EyeCarePhase phase;

  /// 当前阶段剩余秒数。
  final int remainingSeconds;

  /// 今天完成的远眺次数。
  final int todayCompleted;

  const EyeCareState({
    this.phase = EyeCarePhase.off,
    this.remainingSeconds = EyeCareController.workSeconds,
    this.todayCompleted = 0,
  });

  bool get enabled => phase != EyeCarePhase.off;
  bool get isWorking => phase == EyeCarePhase.working;
  bool get isPaused => phase == EyeCarePhase.paused;
  bool get isResting => phase == EyeCarePhase.resting;

  String get mmss {
    final m = remainingSeconds ~/ 60;
    final s = remainingSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  EyeCareState copyWith({
    EyeCarePhase? phase,
    int? remainingSeconds,
    int? todayCompleted,
  }) {
    return EyeCareState(
      phase: phase ?? this.phase,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
      todayCompleted: todayCompleted ?? this.todayCompleted,
    );
  }
}

/// 护眼提醒控制器：前台按墙钟倒计时，后台预约一条本地通知。
///
/// 与番茄钟一样使用「结束点 - 现在」，进程被系统冻结后回前台会自动校正。
class EyeCareController extends Notifier<EyeCareState> {
  static const workMinutes = 20;
  static const workSeconds = workMinutes * 60;
  static const restSeconds = 20;

  static const _countDateKey = 'eye_care_count_date';
  static const _countKey = 'eye_care_count';

  Timer? _ticker;
  DateTime? _phaseEndAt;
  AppLifecycleListener? _lifecycle;
  bool _loaded = false;

  @override
  EyeCareState build() {
    ref.onDispose(_teardown);
    _lifecycle ??= AppLifecycleListener(onHide: _onHide, onResume: _onResume);
    Future.microtask(_load);
    return const EyeCareState();
  }

  void _teardown() {
    _cancelTicker();
    _lifecycle?.dispose();
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final sp = await SharedPreferences.getInstance();
    final today = _todayKey();
    final count = sp.getString(_countDateKey) == today
        ? (sp.getInt(_countKey) ?? 0)
        : 0;
    // 只恢复今日次数；计时不持久化、不自动开始，必须由用户手动点开始。
    state = EyeCareState(phase: EyeCarePhase.off, todayCompleted: count);
  }

  /// 手动开始一轮新的用眼计时。
  void start() {
    _loaded = true;
    _beginWork();
  }

  /// 重置回未开始状态（20:00），取消计时与后台通知。
  void reset() {
    _cancelTicker();
    _phaseEndAt = null;
    state = state.copyWith(
      phase: EyeCarePhase.off,
      remainingSeconds: workSeconds,
    );
    unawaited(NotificationService.cancelScheduledEyeCare());
  }

  /// 暂停用眼计时：保留剩余时间，之后可继续。
  void pause() {
    if (!state.isWorking) return;
    final remain = _remainingFromClock();
    _cancelTicker();
    _phaseEndAt = null;
    state = state.copyWith(
      phase: EyeCarePhase.paused,
      remainingSeconds: remain == null || remain <= 0
          ? state.remainingSeconds
          : remain,
    );
    unawaited(NotificationService.cancelScheduledEyeCare());
  }

  /// 从暂停处继续计时。
  void resume() {
    if (!state.isPaused) return;
    _phaseEndAt = DateTime.now().add(
      Duration(
        seconds: state.remainingSeconds < 1 ? 1 : state.remainingSeconds,
      ),
    );
    state = state.copyWith(phase: EyeCarePhase.working);
    _startTicker();
  }

  void togglePause() {
    if (state.isWorking) {
      pause();
    } else if (state.isPaused) {
      resume();
    }
  }

  /// 立即开始一次远眺（会打断当前用眼计时/暂停状态）。
  void restNow() {
    if (!state.enabled || state.isResting) return;
    _cancelTicker();
    _phaseEndAt = null;
    _beginRest();
  }

  /// 跳过本次远眺，直接开始下一轮用眼计时（不计入今日次数）。
  void skipRest() {
    if (!state.isResting) return;
    _cancelTicker();
    _phaseEndAt = null;
    _beginWork();
  }

  // ── 阶段 ────────────────────────────────────────────────────

  void _beginWork() {
    _phaseEndAt = DateTime.now().add(const Duration(seconds: workSeconds));
    state = state.copyWith(
      phase: EyeCarePhase.working,
      remainingSeconds: workSeconds,
    );
    _startTicker();
  }

  void _beginRest() {
    _phaseEndAt = DateTime.now().add(const Duration(seconds: restSeconds));
    state = state.copyWith(
      phase: EyeCarePhase.resting,
      remainingSeconds: restSeconds,
    );
    _startTicker();
    unawaited(NotificationService.cancelScheduledEyeCare());
    // 到点了：一记清脆的弹珠落地声（振动），提示抬头远眺
    unawaited(Haptics.glassDrop());
  }

  void _finishRest({bool completed = true}) {
    _cancelTicker();
    _phaseEndAt = null;
    if (completed) {
      final next = state.todayCompleted + 1;
      state = state.copyWith(todayCompleted: next);
      unawaited(_saveCount(next));
    }
    _beginWork();
  }

  // ── 计时 ────────────────────────────────────────────────────

  void _startTicker() {
    _cancelTicker();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _cancelTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  int? _remainingFromClock() {
    final endAt = _phaseEndAt;
    if (endAt == null) return null;
    return endAt.difference(DateTime.now()).inSeconds;
  }

  void _tick() {
    final remain = _remainingFromClock();
    if (remain == null) return;
    if (remain > 0) {
      if (remain != state.remainingSeconds) {
        state = state.copyWith(remainingSeconds: remain);
      }
      return;
    }
    _cancelTicker();
    _phaseEndAt = null;
    if (state.isWorking) {
      _beginRest();
    } else if (state.isResting) {
      _finishRest();
    }
  }

  // ── 生命周期 ────────────────────────────────────────────────

  void _onHide() {
    if (!state.isWorking) return;
    final remain = _remainingFromClock();
    if (remain != null && remain > 0) {
      unawaited(
        NotificationService.scheduleEyeCareIn(Duration(seconds: remain)),
      );
    }
  }

  void _onResume() {
    unawaited(NotificationService.cancelScheduledEyeCare());
    if (!state.enabled) return;
    final remain = _remainingFromClock();
    if (remain == null) return;
    if (remain <= 0) {
      _cancelTicker();
      _phaseEndAt = null;
      if (state.isWorking) {
        _beginRest();
      } else if (state.isResting) {
        _finishRest();
      }
      return;
    }
    if (remain != state.remainingSeconds) {
      state = state.copyWith(remainingSeconds: remain);
    }
    _startTicker();
  }

  // ── 今日次数 ────────────────────────────────────────────────

  static String _todayKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-'
        '${n.day.toString().padLeft(2, '0')}';
  }

  Future<void> _saveCount(int count) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_countDateKey, _todayKey());
    await sp.setInt(_countKey, count);
  }
}

final eyeCareProvider = NotifierProvider<EyeCareController, EyeCareState>(
  EyeCareController.new,
);
