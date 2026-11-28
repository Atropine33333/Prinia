import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/db/daos/accounts_dao.dart';
import '../../shared/responsive.dart';
import '../../core/icons/app_icon_view.dart';
import '../../app/app_shell.dart';
import '../../core/theme/app_colors.dart';
import 'ledger_categories_provider.dart';
import 'ledger_edit_page.dart';
import 'ledger_providers.dart';
import 'widgets/category_icons.dart';
import 'widgets/charts.dart';

/// 记账本页：列表 / 统计 双视图 + 月份切换。
class LedgerPage extends ConsumerStatefulWidget {
  const LedgerPage({super.key});

  @override
  ConsumerState<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends ConsumerState<LedgerPage> {
  bool _showStats = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final month = ref.watch(selectedMonthProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('记账本'),
        actions: [
          IconButton(
            tooltip: _showStats ? '查看列表' : '查看统计',
            onPressed: () => setState(() => _showStats = !_showStats),
            icon: Icon(
              _showStats
                  ? Icons.receipt_long_outlined
                  : Icons.insights_outlined,
            ),
          ),
          const SettingsAction(),
        ],
      ),
      // 统计/月总览界面不显示右下角加号，避免挡住图表和操作区。
      floatingActionButton: _showStats
          ? null
          : FloatingActionButton(
              onPressed: _openEditor,
              backgroundColor: colors.primary,
              foregroundColor: colors.bg,
              child: const Icon(Icons.add),
            ),
      body: Column(
        children: [
          _MonthSelector(month: month),
          Divider(height: 1, color: colors.border),
          Expanded(child: _showStats ? const _StatsView() : const _ListView()),
        ],
      ),
    );
  }

  Future<void> _openEditor([AccountRow? existing]) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LedgerEditPage(existing: existing)),
    );
  }
}

// ── 月份选择器 ──────────────────────────────────────────────────

class _MonthSelector extends ConsumerWidget {
  final DateTime month;
  const _MonthSelector({required this.month});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final label = DateFormat('yyyy年M月').format(month);
    final isCurrent =
        month.year == DateTime.now().year &&
        month.month == DateTime.now().month;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            color: colors.textMuted,
            onPressed: () => ref.read(selectedMonthProvider.notifier).state =
                DateTime(month.year, month.month - 1),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colors.text,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            color: colors.textMuted,
            onPressed: isCurrent
                ? null
                : () => ref.read(selectedMonthProvider.notifier).state =
                      DateTime(month.year, month.month + 1),
          ),
          if (!isCurrent)
            TextButton(
              onPressed: () {
                final n = DateTime.now();
                ref.read(selectedMonthProvider.notifier).state = DateTime(
                  n.year,
                  n.month,
                );
              },
              child: const Text('回到本月'),
            ),
        ],
      ),
    );
  }
}

// ── 列表视图 ────────────────────────────────────────────────────

class _ListView extends ConsumerWidget {
  const _ListView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsStreamProvider);

    return accounts.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('加载失败：$e')),
      data: (list) {
        if (list.isEmpty) return const _EmptyHint();
        return LayoutBuilder(
          builder: (context, c) {
            final wide = c.maxWidth >= 600;
            final tiles = [for (final a in list) _AccountTile(row: a)];
            if (!wide) {
              return ListView(children: tiles);
            }
            // 平板双列网格（固定行高，不随宽度拉伸）
            return GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 72,
              ),
              itemCount: tiles.length,
              itemBuilder: (ctx, i) => tiles[i],
            );
          },
        );
      },
    );
  }
}

class _AccountTile extends ConsumerWidget {
  final AccountRow row;
  const _AccountTile({required this.row});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final isIncome = row.type == 'income';
    final amountColor = isIncome ? colors.primary : colors.text;
    final sign = isIncome ? '+' : '-';
    // 自定义标签优先按码点渲染
    final customs = ref.watch(customCategoriesProvider(row.type)).value;
    final custom = customs?.where((c) => c.name == row.category).firstOrNull;
    final incomeBuiltin = incomeDefaultIcons[row.category];
    final leading = custom != null
        ? AppIconView(
            codePoint: custom.iconCode,
            color: colors.primary,
            size: 22,
          )
        : incomeBuiltin != null
        ? Icon(incomeBuiltin, size: 22, color: colors.primary)
        : categoryIcon(row.category, colors);

    return ListTile(
      leading: leading,
      title: Text(
        row.note?.isNotEmpty == true ? row.note! : row.category,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: colors.text, fontSize: 15),
      ),
      subtitle: Text(
        DateFormat('MM-dd HH:mm')
            .format(DateTime.fromMillisecondsSinceEpoch(row.occurredAt)),
        style: TextStyle(color: colors.textMuted, fontSize: 12),
      ),
      trailing: Text(
        '$sign¥${row.amount.toStringAsFixed(row.amount % 1 == 0 ? 0 : 2)}',
        style: TextStyle(
          color: amountColor,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => LedgerEditPage(existing: row))),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            size: 56,
            color: colors.borderStrong,
          ),
          const SizedBox(height: 12),
          Text('本月还没有记录', style: TextStyle(color: colors.textMuted)),
          const SizedBox(height: 4),
          Text('点右下角 + 记一笔吧', style: TextStyle(color: colors.textMuted)),
        ],
      ),
    );
  }
}

// ── 统计视图 ────────────────────────────────────────────────────

class _StatsView extends ConsumerStatefulWidget {
  const _StatsView();

  @override
  ConsumerState<_StatsView> createState() => _StatsViewState();
}

class _StatsViewState extends ConsumerState<_StatsView> {
  int? _barSelectedDay;

  /// 饼图类型：'expense' 支出 / 'income' 收入。
  String _pieType = 'expense';

  @override
  void initState() {
    super.initState();
    // 从列表视图切回统计时，保留之前选中的日期。
    _barSelectedDay = ref.read(selectedStatsDayProvider);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final summary = ref.watch(summaryStreamProvider);
    final daily = ref.watch(dailyExpenseProvider);
    final categories = ref.watch(categoryTotalsProvider(_pieType));
    final pieTitle = _pieType == 'expense' ? '支出' : '收入';
    final selectedDay = ref.watch(selectedStatsDayProvider);

    final summaryCard = summary.when(
      loading: () => const SizedBox(),
      error: (e, _) => Text('汇总失败：$e'),
      data: (s) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Expanded(child: _StatCol('支出', s.expense)),
              VerticalDivider(color: colors.border),
              Expanded(child: _StatCol('收入', s.income)),
              VerticalDivider(color: colors.border),
              Expanded(
                child: _StatCol(
                  '结余',
                  s.balance,
                  color: s.balance >= 0 ? colors.primary : colors.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final barCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '每日支出',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.text,
              ),
            ),
            const SizedBox(height: 8),
            daily.when(
              loading: () => const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Text('$e'),
              data: (m) => ExpenseBarChart(
                data: m,
                selectedDay: _barSelectedDay,
                onDayChanged: (d) => setState(() {
                  _barSelectedDay = d;
                  ref.read(selectedStatsDayProvider.notifier).state = d;
                }),
              ),
            ),
          ],
        ),
      ),
    );

    final pieCard = Card(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _barSelectedDay == null
            ? null
            : () => setState(() {
                _barSelectedDay = null;
                ref.read(selectedStatsDayProvider.notifier).state = null;
              }),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      selectedDay == null
                          ? '分类占比 · $pieTitle · 本月'
                          : '分类占比 · $pieTitle · $selectedDay日',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                  ),
                  if (selectedDay != null)
                    Text(
                      '点此返回月总览',
                      style: TextStyle(fontSize: 11, color: colors.textMuted),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              // 支出 / 收入饼图切换
              Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'expense', label: Text('支出')),
                    ButtonSegment(value: 'income', label: Text('收入')),
                  ],
                  selected: {_pieType},
                  onSelectionChanged: (s) => setState(() => _pieType = s.first),
                  showSelectedIcon: false,
                  // 跟卡片/主栏保持同样的 8px 圆角，不再是胶囊形。
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              categories.maybeWhen(
                loading: () => const SizedBox(height: 160),
                orElse: () =>
                    categories.value == null || categories.value!.isEmpty
                    ? SizedBox(
                        height: 80,
                        child: Center(
                          child: Text(
                            '暂无$pieTitle数据',
                            style: TextStyle(color: colors.textMuted),
                          ),
                        ),
                      )
                    : _PieWithLegend(
                        totals: categories.value!,
                        totalLabel: _pieType == 'expense' ? '总支出' : '总收入',
                      ),
              ),
            ],
          ),
        ),
      ),
    );

    return ResponsiveFormBox(
      maxWidth: 1100,
      child: LayoutBuilder(
        builder: (ctx, box) {
          final wide = box.maxWidth >= 700;
          final children = wide
              ? [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            summaryCard,
                            const SizedBox(height: 16),
                            barCard,
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: pieCard),
                    ],
                  ),
                ]
              : [
                  summaryCard,
                  const SizedBox(height: 16),
                  barCard,
                  const SizedBox(height: 16),
                  pieCard,
                ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: children,
          );
        },
      ),
    );
  }
}

class _StatCol extends StatelessWidget {
  final String label;
  final double value;
  final Color? color;
  const _StatCol(this.label, this.value, {this.color});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Column(
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: colors.textMuted)),
        const SizedBox(height: 4),
        Text(
          '¥${value.toStringAsFixed(value % 1 == 0 ? 0 : 2)}',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: color ?? colors.text,
          ),
        ),
      ],
    );
  }
}

class _PieWithLegend extends StatefulWidget {
  final List<(String, double)> totals;
  final String totalLabel;
  const _PieWithLegend({required this.totals, required this.totalLabel});

  @override
  State<_PieWithLegend> createState() => _PieWithLegendState();
}

class _PieWithLegendState extends State<_PieWithLegend> {
  /// 选中的分类名；null = 月总览。
  String? _selected;

  @override
  void didUpdateWidget(_PieWithLegend oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 切换支出/收入或切换日期后，旧选中分类可能已不存在。
    if (_selected != null && !widget.totals.any((e) => e.$1 == _selected)) {
      _selected = null;
    }
  }

  void _toggle(String name) {
    setState(() => _selected = _selected == name ? null : name);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final palette = piePalette(colors);
    final totals = widget.totals;
    final total = totals.fold<double>(0, (s, e) => s + e.$2);

    return LayoutBuilder(
      builder: (context, box) {
        final chart = CategoryPieChart(
          totals: totals,
          highlighted: _selected,
          onTapSlice: _toggle,
          totalLabel: widget.totalLabel,
        );
        final legend = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < totals.length; i++)
              _legendRow(colors, palette, totals[i], total, i),
          ],
        );
        // 窄屏：饼图在上、图例在下，避免文字被挤成一条缝
        if (box.maxWidth < 380) {
          return Column(children: [chart, const SizedBox(height: 16), legend]);
        }
        return Row(
          children: [
            chart,
            const SizedBox(width: 20),
            Expanded(child: legend),
          ],
        );
      },
    );
  }

  Widget _legendRow(
    AppColors colors,
    List<Color> palette,
    (String, double) item,
    double total,
    int i,
  ) {
    final selected = _selected == item.$1;
    final amount = item.$2;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _toggle(item.$1),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? colors.activeBg : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette[i % palette.length],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.$1,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.text),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              selected
                  ? '¥${amount.toStringAsFixed(amount % 1 == 0 ? 0 : 2)}'
                  : '${(amount / total * 100).toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                color: selected ? colors.primary : colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
