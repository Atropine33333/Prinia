import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_shell.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/responsive.dart';
import '../pomodoro/widgets/ring_progress.dart';
import 'eye_care_controller.dart';
import 'eye_rest_page.dart';

/// 护眼提醒页：20-20-20 法则的开关、倒计时与今日统计。
class EyeCarePage extends ConsumerStatefulWidget {
  const EyeCarePage({super.key});

  @override
  ConsumerState<EyeCarePage> createState() => _EyeCarePageState();
}

class _EyeCarePageState extends ConsumerState<EyeCarePage> {
  bool _restPushed = false;

  /// 远眺阶段开始时从任意主页面弹出全屏远眺页。
  Future<void> _openRestPage() async {
    if (_restPushed) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return;
    }
    _restPushed = true;
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        fullscreenDialog: true,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => const EyeRestPage(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    _restPushed = false;
  }

  /// 开启提醒（后台提醒需要通知权限；拒绝也允许开启，应用内仍有效）。
  Future<void> _enable() async {
    final granted = await NotificationService.requestPermission();
    ref.read(eyeCareProvider.notifier).start();
    if (!mounted) return;
    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未授予通知权限：切到后台时不会收到提醒，应用内仍会提醒')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final state = ref.watch(eyeCareProvider);
    final notifier = ref.read(eyeCareProvider.notifier);

    ref.listen(eyeCareProvider, (prev, next) {
      if (prev?.phase != EyeCarePhase.resting &&
          next.phase == EyeCarePhase.resting) {
        _openRestPage();
      }
    });

    final phaseSeconds = state.isResting
        ? EyeCareController.restSeconds
        : EyeCareController.workSeconds;
    final progress = state.enabled
        ? (1 - state.remainingSeconds / phaseSeconds).clamp(0.0, 1.0)
        : 0.0;

    final status = switch (state.phase) {
      EyeCarePhase.off => '点击开始',
      EyeCarePhase.working => '距下次远眺',
      EyeCarePhase.paused => '已暂停',
      EyeCarePhase.resting => '正在远眺…',
    };
    final actionLabel = switch (state.phase) {
      EyeCarePhase.off => '开始护眼提醒',
      EyeCarePhase.working => '暂停',
      EyeCarePhase.paused => '继续',
      EyeCarePhase.resting => '远眺中',
    };
    final actionIcon = switch (state.phase) {
      EyeCarePhase.off => Icons.play_arrow,
      EyeCarePhase.working => Icons.pause,
      EyeCarePhase.paused => Icons.play_arrow,
      EyeCarePhase.resting => Icons.visibility_outlined,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('护眼提醒'),
        actions: const [SettingsAction()],
      ),
      body: ResponsiveFormBox(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.visibility_outlined,
                                size: 18,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '20-20-20 法则',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: colors.text,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: const [
                              Expanded(
                                child: _RuleBox(value: '20 分钟', label: '用眼'),
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: _RuleBox(value: '6 米', label: '远眺距离'),
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: _RuleBox(value: '20 秒', label: '远眺时长'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '每用眼 20 分钟，看向 6 米外 20 秒。',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // 与番茄钟共用的环形计时器：不加呼吸光晕，开启时不会整块泛红。
                  LayoutBuilder(
                    builder: (ctx, box) {
                      final ringSize = box.maxWidth >= 700 ? 340.0 : 280.0;
                      return Center(
                        child: SizedBox(
                          width: ringSize,
                          height: ringSize,
                          child: RingProgress(
                            fraction: progress,
                            breathing: false,
                            progressColorOverride: colors.primary,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  state.enabled ? state.mmss : '20:00',
                                  style: TextStyle(
                                    fontSize: 56,
                                    fontWeight: FontWeight.w300,
                                    letterSpacing: 2,
                                    color: colors.text,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  status,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: state.enabled ? notifier.reset : null,
                        icon: Icon(
                          Icons.refresh,
                          size: 30,
                          color: colors.textMuted,
                        ),
                        tooltip: '重置',
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 190,
                        child: FilledButton.icon(
                          onPressed: state.isResting
                              ? null
                              : () {
                                  switch (state.phase) {
                                    case EyeCarePhase.off:
                                      _enable();
                                    case EyeCarePhase.working:
                                      notifier.pause();
                                    case EyeCarePhase.paused:
                                      notifier.resume();
                                    case EyeCarePhase.resting:
                                      break;
                                  }
                                },
                          icon: Icon(actionIcon, size: 20),
                          label: Text(actionLabel),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (state.enabled && !state.isResting) ...[
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton.icon(
                        onPressed: notifier.restNow,
                        icon: Icon(
                          Icons.visibility_outlined,
                          size: 18,
                          color: colors.primary,
                        ),
                        label: Text(
                          '立即远眺',
                          style: TextStyle(color: colors.primary),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                ],
              ),
            ),
            // 今日次数固定在页面底部，不会被「立即远眺」按钮挤走。
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  '今天已远眺 ${state.todayCompleted} 次',
                  style: TextStyle(fontSize: 13, color: colors.textMuted),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 20-20-20 法则里的单个数据格：数值在上、说明在下。
class _RuleBox extends StatelessWidget {
  final String value;
  final String label;

  const _RuleBox({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colors.primary,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
