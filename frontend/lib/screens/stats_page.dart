import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/stats_api.dart';
import '../data/today_api.dart';
import '../theme/app_theme.dart';
import 'habit_management_page.dart';
import '../data/wellbeing_repository.dart';
import 'wellbeing_pages.dart';

/// 统计页：月历优先，点击日期查看当天任务和习惯；资产趋势放在指标卡片的弹窗中。
class StatsPage extends StatefulWidget {
  const StatsPage({
    super.key,
    required this.api,
    this.refreshToken = 0,
    this.isFemale = false,
    this.wellbeingUserId = -1,
  });

  final TodayApi api;
  final int refreshToken;
  final bool isFemale;
  final int wellbeingUserId;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  late StatsApi _statsApi;
  late DateTime _selectedDate;
  late DateTime _visibleMonth;

  StatsData? _data;
  CalendarMonthData? _calendar;
  CalendarDayDetail? _dayDetail;

  int _statsRequestSequence = 0;
  int _monthRequestSequence = 0;
  int _dayRequestSequence = 0;
  bool _loadingStats = true;
  bool _loadingCalendar = true;
  bool _loadingDay = true;
  String? _statsError;
  String? _calendarError;
  String? _dayError;

  @override
  void initState() {
    super.initState();
    final today = _businessDate(DateTime.now());
    _selectedDate = today;
    _visibleMonth = DateTime(today.year, today.month);
    _statsApi = StatsApi(
      baseUrl: widget.api.baseUrl,
      userId: widget.api.userId,
    );
    _refreshAll();
  }

  @override
  void didUpdateWidget(covariant StatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      _statsApi.dispose();
      _statsApi = StatsApi(
        baseUrl: widget.api.baseUrl,
        userId: widget.api.userId,
      );
      _data = null;
      _calendar = null;
      _dayDetail = null;
      _refreshAll();
    } else if (oldWidget.refreshToken != widget.refreshToken) {
      _refreshAll();
    }
  }

  @override
  void dispose() {
    _statsApi.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await Future.wait<void>([
      _loadStats(),
      _loadCalendarMonth(),
      _loadDay(_selectedDate),
    ]);
  }

  Future<void> _openArchivedHabits() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => HabitManagementPage(
          api: widget.api,
          businessDate: _dateKey(_businessDate(DateTime.now())),
          initialFilter: 'ARCHIVED',
        ),
      ),
    );

    // 返回统计页面后刷新
    if (mounted) {
      await _refreshAll();
    }
  }

  Future<void> _loadStats() async {
    final current = ++_statsRequestSequence;
    setState(() {
      _loadingStats = true;
      _statsError = null;
    });
    try {
      // 资产弹窗使用最近 30 天数据；页面不再显示独立趋势图。
      final result = await _statsApi.getStats(days: 30);
      if (!mounted || current != _statsRequestSequence) return;
      setState(() => _data = result);
    } catch (error) {
      if (!mounted || current != _statsRequestSequence) return;
      setState(() => _statsError = '$error');
    } finally {
      if (mounted && current == _statsRequestSequence) {
        setState(() => _loadingStats = false);
      }
    }
  }

  Future<void> _loadCalendarMonth() async {
    final current = ++_monthRequestSequence;
    final month = _visibleMonth;
    setState(() {
      _loadingCalendar = true;
      _calendarError = null;
    });
    try {
      final result = await _statsApi.getCalendarMonth(month: month);
      if (!mounted || current != _monthRequestSequence) return;
      setState(() => _calendar = result);
    } catch (error) {
      if (!mounted || current != _monthRequestSequence) return;
      setState(() => _calendarError = '$error');
    } finally {
      if (mounted && current == _monthRequestSequence) {
        setState(() => _loadingCalendar = false);
      }
    }
  }

  Future<void> _loadDay(DateTime date) async {
    final current = ++_dayRequestSequence;
    final dateText = _dateKey(date);
    setState(() {
      _loadingDay = true;
      _dayError = null;
    });
    try {
      final result = await _statsApi.getCalendarDay(date: dateText);
      if (!mounted || current != _dayRequestSequence) return;
      setState(() => _dayDetail = result);
    } catch (error) {
      if (!mounted || current != _dayRequestSequence) return;
      setState(() => _dayError = '$error');
    } finally {
      if (mounted && current == _dayRequestSequence) {
        setState(() => _loadingDay = false);
      }
    }
  }

  void _selectDate(DateTime date) {
    final normalized = DateTime(date.year, date.month, date.day);
    final monthChanged =
        normalized.year != _visibleMonth.year ||
        normalized.month != _visibleMonth.month;
    setState(() {
      _selectedDate = normalized;
      if (monthChanged) {
        _visibleMonth = DateTime(normalized.year, normalized.month);
      }
    });
    if (monthChanged) _loadCalendarMonth();
    _loadDay(normalized);
  }

  void _changeMonth(int delta) {
    final nextMonth = DateTime(_visibleMonth.year, _visibleMonth.month + delta);
    final today = _businessDate(DateTime.now());
    final nextSelected =
        nextMonth.year == today.year && nextMonth.month == today.month
        ? today
        : DateTime(nextMonth.year, nextMonth.month, 1);
    setState(() {
      _visibleMonth = nextMonth;
      _selectedDate = nextSelected;
    });
    _loadCalendarMonth();
    _loadDay(nextSelected);
  }

  Future<void> _openTrend(StatsData data, {required bool coins}) async {
    final summary = data.summary;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(coins ? '金币余额趋势' : '累计经验趋势'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                coins
                    ? '当前 ${summary.coinBalance} 金币 · 近30天获得 ${summary.coinEarned}，消费 ${summary.coinSpent}'
                    : '当前 ${summary.expBalance} EXP · 近30天新增 ${summary.expEarned}',
              ),
              const SizedBox(height: 14),
              _BalanceLine(
                days: data.daily,
                getValue: (day) => coins ? day.coinBalance : day.expBalance,
                color: coins
                    ? context.appThemeColors.forest
                    : const Color(0xFF8B79BC),
                gridColor: context.appThemeColors.border,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: context.appThemeColors.canvas,
      appBar: AppBar(
        title: const Text('成长统计'),
        backgroundColor: context.appThemeColors.canvas,
        actions: [
          IconButton(
            onPressed: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => DiaryListPage(
                    repository: WellbeingRepository(
                      userId: widget.wellbeingUserId,
                      signInUserId: widget.api.userId,
                    ),
                    isFemale: widget.isFemale,
                  ),
                ),
              );
            },
            tooltip: '全部日记',
            icon: const Icon(Icons.menu_book_outlined),
          ),

          // IconButton(
          //   onPressed: () {
          //     Navigator.of(context).push(
          //       MaterialPageRoute<void>(
          //         builder: (_) =>
          //             ArchiveHabitsPage(
          //               api: widget.api,
          //             ),
          //       ),
          //     );
          //   },
          //   tooltip: '归档习惯',
          //   icon: const Icon(
          //     Icons.archive_outlined,
          //   ),
          // ),
          IconButton(
            onPressed: _openArchivedHabits,
            tooltip: '查看已归档习惯',
            icon: const Icon(Icons.archive_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshAll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
          children: [
            _calendarPanel(),
            if (_calendarError != null) ...[
              const SizedBox(height: 8),
              _panel(Text('日历加载失败：$_calendarError')),
            ],
            const SizedBox(height: 10),
            _dayDetailPanel(),
            const SizedBox(height: 10),
            if (_loadingStats && data == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (data == null)
              _panel(Text(_statsError ?? '暂无统计数据'))
            else ...[
              _summary(data),
              const SizedBox(height: 7),
              Text(
                '任务与习惯为近30天累计；金币和经验显示当前余额。',
                style: TextStyle(
                  fontSize: 11,
                  color: context.appThemeColors.muted,
                ),
                textAlign: TextAlign.center,
              ),
              if (_statsError != null) ...[
                const SizedBox(height: 6),
                Text(
                  '统计刷新失败，显示上次数据：$_statsError',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.appThemeColors.muted,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _calendarPanel() {
    final monthStart = DateTime(_visibleMonth.year, _visibleMonth.month, 1);

    final daysInMonth = DateTime(
      _visibleMonth.year,
      _visibleMonth.month + 1,
      0,
    ).day;

    final firstOffset = monthStart.weekday - 1;

    final cellCount = ((firstOffset + daysInMonth + 6) ~/ 7) * 7;

    final summaries = _calendar?.byDate ?? const <String, CalendarDaySummary>{};

    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.calendar_month_rounded,
                color: context.appThemeColors.forest,
                size: 21,
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  '成长日历',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '上个月',
                onPressed: () => _changeMonth(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text(
                '${_visibleMonth.year}年'
                '${_visibleMonth.month}月',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '下个月',
                onPressed: () => _changeMonth(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),

          if (_loadingCalendar) const LinearProgressIndicator(minHeight: 2),

          const SizedBox(height: 8),

          Row(
            children: weekdays
                .map(
                  (day) => Expanded(
                    child: Center(
                      child: Text(
                        day,
                        style: TextStyle(
                          color: context.appThemeColors.muted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),

          const SizedBox(height: 8),

          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: cellCount,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 6,
              mainAxisSpacing: 1,

              // 圆形日期格尽量保持接近正方形
              childAspectRatio: 1.4,
            ),
            itemBuilder: (context, index) {
              final date = monthStart.add(Duration(days: index - firstOffset));

              final inMonth = date.month == _visibleMonth.month;

              final selected = _sameDate(date, _selectedDate);

              final summary = summaries[_dateKey(date)];

              /*
             * 完成度只统计：
             *
             * 任务
             * +
             * 习惯
             *
             * 不包含 timeRecords。
             *
             * completionRate 范围为 0~1。
             */
              final completionRate = inMonth
                  ? (summary?.completionRate ?? 0.0).clamp(0.0, 1.0).toDouble()
                  : 0.0;

              return Center(
                child: _CalendarDayRing(
                  day: date.day,
                  progress: completionRate,
                  inMonth: inMonth,
                  selected: selected,
                  onTap: () => _selectDate(date),
                ),
              );
            },
          ),

          const SizedBox(height: 6),

          Row(
            children: [
              // 圆环示例
              SizedBox(
                width: 17,
                height: 17,
                child: CustomPaint(
                  painter: _CalendarLegendPainter(
                    colors: context.appThemeColors,
                  ),
                ),
              ),

              const SizedBox(width: 6),

              Text(
                '外环表示任务与习惯完成度',
                style: TextStyle(
                  fontSize: 10,
                  color: context.appThemeColors.muted,
                ),
              ),

              const Spacer(),

              Text(
                '05:00 换日',
                style: TextStyle(
                  fontSize: 10,
                  color: context.appThemeColors.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dayDetailPanel() {
    final detail = _dayDetail;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.event_note_rounded,
                color: context.appThemeColors.forest,
                size: 19,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${_dateLabel(_selectedDate)} · 历史记录',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              if (_loadingDay)
                const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (_dayError != null) ...[
            const SizedBox(height: 4),
            Text(
              '记录加载失败：$_dayError',
              style: TextStyle(
                color: context.appThemeColors.rose,
                fontSize: 12,
              ),
            ),
          ] else if (detail == null && _loadingDay) ...[
            const SizedBox(height: 6),
            const LinearProgressIndicator(minHeight: 2),
          ] else if (detail == null) ...[
            const SizedBox(height: 4),
            Text(
              '暂无当日记录',
              style: TextStyle(
                color: context.appThemeColors.muted,
                fontSize: 12,
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            _detailHeading('任务', detail.tasks.length),
            if (detail.tasks.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  '当天没有任务安排',
                  style: TextStyle(
                    color: context.appThemeColors.muted,
                    fontSize: 12,
                  ),
                ),
              )
            else
              ...detail.tasks.map(_taskRow),
            Divider(height: 18, color: context.appThemeColors.border),
            _detailHeading('习惯', detail.habits.length),
            if (detail.habits.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  '当天没有需要打卡的习惯',
                  style: TextStyle(
                    color: context.appThemeColors.muted,
                    fontSize: 12,
                  ),
                ),
              )
            else
              ...detail.habits.map(_habitRow),
            Divider(height: 18, color: context.appThemeColors.border),
            _detailHeading('时间记录', detail.timeRecords.length),
            if (detail.timeRecords.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  '当天暂无时间记录',
                  style: TextStyle(
                    color: context.appThemeColors.muted,
                    fontSize: 12,
                  ),
                ),
              )
            else
              ...detail.timeRecords.map(_timeRecordRow),
          ],
        ],
      ),
    );
  }

  Widget _timeRecordRow(CalendarTimeRecordItem record) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(
          Icons.timelapse_rounded,
          size: 18,
          color: context.appThemeColors.forest,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                record.title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${record.category} · ${_formatClock(record.startTime)}–${_formatClock(record.endTime)} · ${_formatDuration(record.durationMinutes)}',
                style: TextStyle(
                  fontSize: 10,
                  color: context.appThemeColors.muted,
                ),
              ),
              if (record.note != null && record.note!.isNotEmpty)
                Text(
                  record.note!,
                  style: TextStyle(
                    fontSize: 10,
                    color: context.appThemeColors.muted,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _detailHeading(String label, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Row(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 5),
        Text(
          '$count',
          style: TextStyle(fontSize: 11, color: context.appThemeColors.muted),
        ),
      ],
    ),
  );

  Widget _taskRow(CalendarTaskItem task) {
    final completed = task.status == 'COMPLETED';
    final inProgress = task.status == 'IN_PROGRESS';
    final overdue = task.overdue && !completed;
    final label = completed
        ? '已完成'
        : (overdue ? '未完成' : (inProgress ? '进行中' : '未完成'));

    final Color statusColor = completed
        ? context.appThemeColors.forest
        : (overdue
              ? context.appThemeColors.rose
              : context.appThemeColors.muted);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            completed
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 18,
            color: statusColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 已完成状态由绿色对勾和状态文字表达，不再给标题加删除线。
                Text(
                  task.title,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appThemeColors.ink,
                  ),
                ),
                Text(
                  '当日进度 ${task.actualCount}/${task.targetCount}',
                  style: TextStyle(
                    fontSize: 10,
                    color: context.appThemeColors.muted,
                  ),
                ),
              ],
            ),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: statusColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _habitRow(CalendarHabitItem habit) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(
          habit.checkedIn ? Icons.check_circle_rounded : Icons.spa_outlined,
          size: 18,
          color: habit.checkedIn
              ? const Color(0xFFC9A05B)
              : context.appThemeColors.muted,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(habit.name, style: const TextStyle(fontSize: 12))),
        Text(
          habit.checkedIn ? '已打卡' : '未打卡',
          style: TextStyle(
            fontSize: 10,
            color: habit.checkedIn
                ? const Color(0xFF9A742F)
                : context.appThemeColors.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _summary(StatsData data) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: _kpi(
              '完成任务',
              '${data.summary.completedTasks}',
              Icons.check_circle_outline_rounded,
              context.appThemeColors.forest,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _kpi(
              '习惯打卡',
              '${data.summary.habitCheckIns}',
              Icons.spa_outlined,
              const Color(0xFFC9A05B),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: _kpi(
              '金币余额',
              '${data.summary.coinBalance}',
              Icons.monetization_on_outlined,
              context.appThemeColors.forest,
              onTap: () => _openTrend(data, coins: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _kpi(
              '累计经验',
              '${data.summary.expBalance}',
              Icons.bolt_outlined,
              const Color(0xFF8B79BC),
              onTap: () => _openTrend(data, coins: false),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _kpi(
    String label,
    String value,
    IconData icon,
    Color color, {
    VoidCallback? onTap,
  }) => Material(
    color: context.appThemeColors.surface,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.appThemeColors.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.appThemeColors.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(
                Icons.open_in_new_rounded,
                size: 13,
                color: context.appThemeColors.muted,
              ),
          ],
        ),
      ),
    ),
  );

  Widget _panel(Widget child) => Container(
    // padding: const EdgeInsets.all(12),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: context.appThemeColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: context.appThemeColors.border),
    ),
    child: child,
  );
}

class _CalendarDayRing extends StatelessWidget {
  const _CalendarDayRing({
    required this.day,
    required this.progress,
    required this.inMonth,
    required this.selected,
    required this.onTap,
  });

  final int day;

  /// 0.0 ~ 1.0
  final double progress;

  final bool inMonth;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const size = 33.0;

    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(size, size),
                painter: _CalendarRingPainter(
                  progress: progress,
                  inMonth: inMonth,
                  selected: selected,
                  colors: context.appThemeColors,
                ),
              ),

              if (selected)
                Text(
                  progress >= 1.0
                      ? '🤩'
                      : progress >= 0.8
                      ? '😄'
                      : progress >= 0.6
                      ? '😊'
                      : progress >= 0.4
                      ? '🙂'
                      : progress > 0
                      ? '😐'
                      : '😴',
                  style: const TextStyle(fontSize: 19),
                )
              else
                Text(
                  '$day',
                  style: TextStyle(
                    color: inMonth
                        ? context.appThemeColors.ink
                        : context.appThemeColors.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarRingPainter extends CustomPainter {
  const _CalendarRingPainter({
    required this.progress,
    required this.inMonth,
    required this.selected,
    required this.colors,
  });

  final double progress;
  final bool inMonth;
  final bool selected;
  final AppThemeColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    /*
     * 整体尺寸：
     *
     * 外圈：完成度
     * 内圆：固定浅色
     */
    final outerRadius = size.shortestSide / 2 - 2.5;

    final innerRadius = outerRadius - 1.5;

    /*
     * 非当前月份日期降低存在感。
     */
    final trackColor = inMonth ? colors.paleGreen : colors.border;

    final innerColor = selected
        ? colors.paleGreen
        : inMonth
        ? colors.canvas
        : colors.surface;

    /*
     * 1. 绘制浅色外环底轨
     */
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, outerRadius, trackPaint);

    /*
     * 2. 绘制深绿色完成度圆环
     *
     * 不再改变颜色深浅。
     * 完成度通过圆环长度表示。
     */
    if (inMonth && progress > 0) {
      final progressPaint = Paint()
        ..color = colors.forest
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round;

      final rect = Rect.fromCircle(center: center, radius: outerRadius);

      canvas.drawArc(
        rect,

        // 从正上方开始
        -math.pi / 2,

        // 根据完成度决定圆弧长度
        math.pi * 2 * progress,

        false,
        progressPaint,
      );
    }

    /*
     * 3. 绘制浅色内圆。
     *
     * 日期文字永远位于浅背景上，
     * 不再因为完成度变化而出现
     * 白字 / 深色背景问题。
     */
    canvas.drawCircle(
      center,
      innerRadius,
      Paint()
        ..color = innerColor
        ..style = PaintingStyle.fill,
    );

    /*
     * 4. 当前选中日期增加一圈细描边。
     *
     * 不改变内部文字颜色。
     */
    if (selected) {
      canvas.drawCircle(
        center,
        innerRadius,
        Paint()
          ..color = colors.forest
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CalendarRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.inMonth != inMonth ||
        oldDelegate.selected != selected ||
        oldDelegate.colors.forest != colors.forest ||
        oldDelegate.colors.paleGreen != colors.paleGreen ||
        oldDelegate.colors.border != colors.border ||
        oldDelegate.colors.canvas != colors.canvas ||
        oldDelegate.colors.surface != colors.surface;
  }
}

class _CalendarLegendPainter extends CustomPainter {
  const _CalendarLegendPainter({required this.colors});

  final AppThemeColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    final radius = size.shortestSide / 2 - 2;

    /*
     * 浅色底环
     */
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = colors.paleGreen
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );

    /*
     * 画大约 70% 的示例完成度
     */
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * 0.7,
      false,
      Paint()
        ..color = colors.forest
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    /*
     * 浅色内圆
     */
    canvas.drawCircle(
      center,
      radius - 3,
      Paint()
        ..color = colors.canvas
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _CalendarLegendPainter oldDelegate) =>
      oldDelegate.colors.forest != colors.forest ||
      oldDelegate.colors.paleGreen != colors.paleGreen ||
      oldDelegate.colors.canvas != colors.canvas;
}

String _formatClock(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

String _formatDuration(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest 分钟';
  if (rest == 0) return '$hours 小时';
  return '$hours 小时 $rest 分钟';
}

DateTime _businessDate(DateTime dateTime) {
  final date = DateTime(dateTime.year, dateTime.month, dateTime.day);
  return dateTime.hour < 5 ? date.subtract(const Duration(days: 1)) : date;
}

bool _sameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _dateLabel(DateTime date) => '${date.year}年${date.month}月${date.day}日';

class _BalanceLine extends StatelessWidget {
  const _BalanceLine({
    required this.days,
    required this.getValue,
    required this.color,
    required this.gridColor,
  });

  final List<StatsDay> days;
  final int Function(StatsDay) getValue;
  final Color color;
  final Color gridColor;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const Text('暂无数据');
    final values = days.map((day) => getValue(day).toDouble()).toList();
    return Column(
      children: [
        SizedBox(
          height: 110,
          width: double.infinity,
          child: CustomPaint(
            painter: _TrendPainter(
              values: values,
              color: color,
              gridColor: gridColor,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _shortDate(days.first.date),
              style: TextStyle(
                fontSize: 10,
                color: context.appThemeColors.muted,
              ),
            ),
            Text(
              _shortDate(days.last.date),
              style: TextStyle(
                fontSize: 10,
                color: context.appThemeColors.muted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({
    required this.values,
    required this.color,
    required this.gridColor,
  });

  final List<double> values;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final minV = values.reduce(math.min);
    final maxV = values.reduce(math.max);
    final span = maxV == minV ? 1.0 : maxV - minV;
    final h = size.height - 16;
    final w = size.width - 8;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(Offset(4, h + 2), Offset(size.width - 4, h + 2), grid);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = 4 + w * (values.length == 1 ? 0 : i / (values.length - 1));
      final y = 6 + (h - 10) * (1 - (values[i] - minV) / span);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
    final lastX = 4 + w;
    final lastY = 6 + (h - 10) * (1 - (values.last - minV) / span);
    canvas.drawCircle(Offset(lastX, lastY), 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor;
}

String _shortDate(String date) {
  if (date.length < 10) return date;
  return '${date.substring(5, 7)}/${date.substring(8, 10)}';
}
