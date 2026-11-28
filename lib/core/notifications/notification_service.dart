import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../db/daos/courses_dao.dart';

/// 本地通知服务：饭点记账提醒 + 课程提醒。
///
/// 时区处理：不引入额外时区插件，利用固定偏移把本地时刻换算成 UTC 分量
/// 调度（中国无夏令时，恒定 +8，精确成立）。
class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();

  static const _mealNoonId = 1;
  static const _mealEveningId = 2;
  static const _courseReminderBase = 100;

  static final _onTap = NotificationResponseCallback();

  static bool _initialized = false;

  /// 注册通知点击处理（应用启动时调用一次）。
  static void registerTapHandler(void Function(String payload) h) =>
      _onTap.register(h);

  static Future<void> init() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: _onTap.handle,
    );
    _initialized = true;
  }

  /// 请求 Android 13+ 通知权限。
  static Future<bool> requestPermission() async {
    await init();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? false;
  }

  // ── 饭点提醒 ────────────────────────────────────────────────

  /// 开/关每日两次的记账提醒（时刻可自定义）。
  static Future<void> setMealReminder(
    bool enabled, {
    int firstHour = 12,
    int firstMinute = 0,
    int secondHour = 18,
    int secondMinute = 0,
  }) async {
    await init();
    if (!enabled) {
      await _plugin.cancel(_mealNoonId);
      await _plugin.cancel(_mealEveningId);
      return;
    }
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'meal_reminder',
        '饭点提醒',
        channelDescription: '午餐与晚餐时段的记账提醒',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    await _plugin.zonedSchedule(
      _mealNoonId,
      '该记账啦！',
      '记录一下今天的开销吧',
      _nextDailyAt(firstHour, firstMinute),
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: 'ledger_add',
    );
    await _plugin.zonedSchedule(
      _mealEveningId,
      '该记账啦！',
      '记录一下今天的开销吧',
      _nextDailyAt(secondHour, secondMinute),
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: 'ledger_add',
    );
  }

  // ── 课程提醒 ────────────────────────────────────────────────

  /// 为课程提醒调度通知（截止日当天 8:00）。
  ///
  /// [key] 用于稳定生成通知 id（同一课程的提醒增删时先取消旧 id）。
  static Future<void> scheduleCourseReminder({
    required String courseKey,
    required int reminderIndex,
    required DateTime date,
    required String text,
  }) async {
    await init();
    final id =
        _courseReminderBase +
        (courseKey.hashCode.abs() % 1000000) * 16 +
        reminderIndex;
    await _plugin.zonedSchedule(
      id,
      '课程提醒',
      text,
      _nextDailyAt(8, 0, onDate: date),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'course_reminder',
          '课程提醒',
          channelDescription: '作业与考试截止提醒',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: 'course_$courseKey',
    );
  }

  static Future<void> cancelCourseReminders(String courseKey, int count) async {
    final base =
        _courseReminderBase + (courseKey.hashCode.abs() % 1000000) * 16;
    for (var i = 0; i < count; i++) {
      await _plugin.cancel(base + i);
    }
  }

  /// 按课程数据重新调度全部课程提醒（恢复备份 / 数据迁移后调用）。
  static Future<void> rescheduleCourseReminders(
    List<({String uuid, String name, String remindersJson})> courses,
  ) async {
    for (final c in courses) {
      final reminders = parseReminders(c.remindersJson);
      for (var i = 0; i < reminders.length; i++) {
        await scheduleCourseReminder(
          courseKey: c.uuid,
          reminderIndex: i,
          date: reminders[i].date,
          text: '${c.name}：${reminders[i].text}',
        );
      }
    }
  }

  // ── 番茄钟 ─────────────────────────────────────────────────

  static const _pomodoroNowId = 50;
  static const _pomodoroScheduledId = 51;
  static const _eyeCareScheduledId = 60;

  /// 番茄钟即时通知（溜号召回 / 休息将结束）。
  static Future<void> showPomodoro(String body, {String? payload}) async {
    await init();
    await _plugin.show(
      _pomodoroNowId,
      'Prinia 番茄钟',
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'pomodoro',
          '番茄钟',
          channelDescription: '专注状态提醒',
          importance: Importance.high,
          priority: Priority.high,
          fullScreenIntent: false,
        ),
      ),
      payload: payload ?? 'pomodoro_back',
    );
  }

  /// 延时一次性番茄钟通知。
  static Future<void> schedulePomodoroIn(Duration delay, String body) async {
    await init();
    final fireAt = tz.TZDateTime.now(tz.UTC).add(delay);
    await _plugin.zonedSchedule(
      _pomodoroScheduledId,
      'Prinia 番茄钟',
      body,
      fireAt,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'pomodoro',
          '番茄钟',
          channelDescription: '专注状态提醒',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: 'pomodoro_back',
    );
  }

  static Future<void> cancelScheduledPomodoro() async {
    await _plugin.cancel(_pomodoroScheduledId);
  }

  // ── 护眼提醒（20-20-20）──────────────────────────────────────

  /// 应用退到后台时预约下一次远眺提醒（一次性）。
  static Future<void> scheduleEyeCareIn(Duration delay) async {
    await init();
    // 已有预约先取消，避免同一时间叠两条
    await _plugin.cancel(_eyeCareScheduledId);
    await _plugin.zonedSchedule(
      _eyeCareScheduledId,
      '该远眺啦',
      '看向 6 米（20 英尺）外 20 秒，让眼睛歇一歇',
      tz.TZDateTime.now(tz.UTC).add(delay),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'eye_care',
          '护眼提醒',
          channelDescription: '20-20-20 护眼远眺提醒',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: 'eye_care',
    );
  }

  static Future<void> cancelScheduledEyeCare() async {
    await _plugin.cancel(_eyeCareScheduledId);
  }

  /// 饭点提醒是否已调度（只认两个固定 id，避免被护眼/番茄钟的
  /// 预约通知误判为已开启）。
  static Future<bool> hasMealReminder() async {
    await init();
    final pending = await _plugin.pendingNotificationRequests();
    final ids = pending
        .map((e) => e.id)
        .where((id) => id == _mealNoonId || id == _mealEveningId)
        .toSet();
    return ids.length >= 2;
  }

  // ── 工具 ───────────────────────────────────────────────────

  /// 下一个本地 [hour]:[] 时刻（UTC 分量换算，适用固定偏移时区）。
  static tz.TZDateTime _nextDailyAt(int hour, int minute, {DateTime? onDate}) {
    final offset = DateTime.now().timeZoneOffset;
    final utcHour = hour - offset.inHours;
    final base = onDate ?? DateTime.now();
    var t = tz.TZDateTime.utc(base.year, base.month, base.day, utcHour, minute);
    if (onDate == null && t.isBefore(tz.TZDateTime.now(tz.UTC))) {
      t = t.add(const Duration(days: 1));
    }
    return t;
  }
}

/// 通知点击回调（导航由 shell 侧注入处理）。
class NotificationResponseCallback {
  void Function(String payload)? _handler;

  NotificationResponseCallback();
  void register(void Function(String payload) h) => _handler = h;
  void handle(NotificationResponse r) {
    final p = r.payload;
    if (p != null) _handler?.call(p);
  }
}
