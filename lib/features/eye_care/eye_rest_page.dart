import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../pomodoro/widgets/ring_progress.dart';
import 'eye_care_controller.dart';

/// 远眺页：全屏 20 秒倒计时，结束后自动回到用眼计时。
class EyeRestPage extends ConsumerWidget {
  const EyeRestPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final state = ref.watch(eyeCareProvider);
    ref.listen(eyeCareProvider, (prev, next) {
      if (next.phase != EyeCarePhase.resting && context.mounted) {
        Navigator.of(context).maybePop();
      }
    });

    final remaining = state.isResting ? state.remainingSeconds : 0;
    final fraction = state.isResting
        ? 1 -
              (state.remainingSeconds / EyeCareController.restSeconds).clamp(
                0.0,
                1.0,
              )
        : 1.0;

    return Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.visibility_outlined,
                  size: 36,
                  color: colors.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  '远眺一下',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '看向 6 米（20 英尺）以外的物体，不要看屏幕',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: colors.textMuted),
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: 240,
                  height: 240,
                  child: RingProgress(
                    fraction: fraction,
                    breathing: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 170,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$remaining',
                              style: TextStyle(
                                fontSize: 64,
                                fontWeight: FontWeight.w300,
                                color: colors.text,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Text(
                          '秒',
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  '20 秒后自动结束',
                  style: TextStyle(fontSize: 12, color: colors.textMuted),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: state.isResting
                      ? () => ref.read(eyeCareProvider.notifier).skipRest()
                      : null,
                  child: Text(
                    '跳过这次',
                    style: TextStyle(color: colors.textMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
