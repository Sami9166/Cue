import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/trash.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../data/schedule_queries.dart';
import '../../domain/schedule.dart';
import '../../schedule/calendar_sync.dart';
import '../../schedule/phone_calendar.dart';
import '../common/widgets.dart';
import '../common/trash_screen.dart';
import 'event_sheet.dart';

const _row = 50.0;
const _calChrome = 44.0 + 22 + 12; // month head, weekdays, gap under the rows
const _cardExtent = 182.0; // card 166 + 16 below
const _headerExtent = 74.0;
Color get _phoneGray => CueColors.flip(const Color(0xFFC4C8BF));
Color get _soft => CueColors.flip(const Color(0xFF8B9086));
Color get _sun => CueColors.flip(const Color(0xFFB8634F));
const _anim = Duration(milliseconds: 280);

DateTime _today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

DateTime _add(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);
bool _same(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
int _daysFromToday(DateTime d) => (d.difference(_today()).inHours / 24).round();

/// Weeks of [d]'s month, Sunday first.
List<List<DateTime>> _monthRows(DateTime d) {
  final first = DateTime(d.year, d.month, 1);
  final start = _add(first, -(first.weekday % 7));
  final rows = <List<DateTime>>[];
  for (var r = 0; r < 6; r++) {
    final row = [for (var c = 0; c < 7; c++) _add(start, r * 7 + c)];
    if (r > 0 && row.first.month != d.month) break;
    rows.add(row);
  }
  return rows;
}

/// 일정 tab: D-day card, a week that opens into the month, and the chosen
/// day's events and todos in a sheet that can be dragged up to fill the screen.
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key, this.day});
  final DateTime? day;
  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen>
    with SingleTickerProviderStateMixin {
  DateTime _sel = _today(), _anchor = _today();

  /// 0: this week, 1: the whole month.
  late final AnimationController _month = AnimationController(
    vsync: this,
    duration: _anim,
  );
  final _scroll = ScrollController();
  bool _hasCard = false;

  double? _listDragStart;

  /// The list is being pulled down past the top, opening the month.
  bool _pulling = false;
  bool _snapping = false;
  double _calP0 = 0, _calTop0 = 0, _calDy = 0;

  bool _adding = false;
  Todo? _editing;
  String? _editDay;
  final _todoText = TextEditingController();
  final _todoFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _sel = _anchor = widget.day ?? _today();
    _todoFocus.onKeyEvent = (_, event) {
      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.backspace &&
          _adding && _todoText.text.isEmpty) {
        _finishTodo();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _todoFocus.addListener(() {
      if (!_todoFocus.hasFocus) _finishTodo();
    });
  }

  @override
  void didUpdateWidget(covariant ScheduleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.day case final day?) {
      if (!_same(_sel, day)) _select(day);
    }
  }

  @override
  void dispose() {
    _month.dispose();
    _scroll.dispose();
    _todoText.dispose();
    _todoFocus.dispose();
    super.dispose();
  }

  bool get _open => _month.value > .5;
  double get _cardH => _hasCard ? _cardExtent : 0;
  double _calH(double p) =>
      _calChrome + _row + (_monthRows(_anchor).length - 1) * _row * p;

  /// Scroll offset where the list covers the card and the calendar.
  double get _full => _cardH + _calH(_month.value);

  void _animateScroll(double to) {
    if (!_scroll.hasClients) return;
    _snapping = true;
    _scroll
        .animateTo(to, duration: _anim, curve: Curves.easeOutCubic)
        .whenComplete(() => _snapping = false);
  }

  // ── Month open / close ───────────────────────────────────────────────────

  /// Opening pushes the card up out of view; closing brings it back.
  void _setMonth(bool open) {
    setState(() => _anchor = _sel);
    _month.animateTo(open ? 1 : 0, curve: Curves.easeOutCubic);
    _animateScroll(open ? _cardH : 0);
  }

  void _calDragStart(DragStartDetails _) {
    _calP0 = _month.value;
    _calTop0 = _scroll.offset;
    _calDy = 0;
  }

  void _calDragUpdate(DragUpdateDetails d) {
    _calDy += d.delta.dy;
    final p = (_calP0 - _calDy / ((_monthRows(_anchor).length - 1) * _row))
        .clamp(0.0, 1.0);
    _month.value = p;
    _scroll.jumpTo(
      _calP0 < .5 ? _calTop0 + (_cardH - _calTop0) * p : _calTop0 * p,
    );
  }

  void _calDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    _setMonth(
      v < -400
          ? true
          : v > 400
          ? false
          : _month.value > (_calP0 > .5 ? .7 : .3),
    );
  }

  // ── List sheet: snaps to card+calendar, month only, full screen ─────────

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification && n.dragDetails != null)
      _listDragStart = n.metrics.pixels;
    // Pulling the list down at the top opens the month and pushes the list down.
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0 &&
        _month.value < 1) {
      _pulling = true;
      _month.value =
          (_month.value -
                  n.overscroll / ((_monthRows(_anchor).length - 1) * _row))
              .clamp(0.0, 1.0);
    }
    if (n is ScrollEndNotification && _pulling) {
      _pulling = false;
      _listDragStart = null;
      final open = _month.value > .3;
      if (open) setState(() => _anchor = _sel);
      _month.animateTo(open ? 1 : 0, curve: Curves.easeOutCubic);
      return false;
    }
    if (n is ScrollEndNotification && _listDragStart != null && !_snapping) {
      final start = _listDragStart!, px = n.metrics.pixels, full = _full;
      _listDragStart = null;
      if (px < full - .5) {
        final stops = {0.0, _open ? _cardH : 0.0, full}.toList()..sort();
        final to = px > start
            ? stops.firstWhere((t) => t >= px)
            : stops.lastWhere((t) => t <= px);
        WidgetsBinding.instance.addPostFrameCallback((_) => _animateScroll(to));
      }
    }
    return false;
  }

  void _toggleSheet() =>
      _animateScroll(_scroll.offset < _full - 1 ? _full : (_open ? _cardH : 0));

  // ── Selection ────────────────────────────────────────────────────────────

  void _select(DateTime d) => setState(() {
    _finishTodo();
    _sel = d;
    if (!_open || d.month != _anchor.month || d.year != _anchor.year)
      _anchor = d;
  });

  void _stepCalendar(int dir) => setState(() {
    if (_open) {
      _anchor = DateTime(_anchor.year, _anchor.month + dir, 1);
    } else {
      _sel = _anchor = _add(_sel, dir * 7);
    }
  });

  // ── Actions ──────────────────────────────────────────────────────────────

  void _after(EventSheetResult? r) {
    if (r == null || !mounted) return;
    refreshSchedule(ref);
    toast(context, r.message);
  }

  Future<void> _newEvent() async =>
      _after(await showEventSheet(context, ref, day: _sel));

  Future<void> _edit(ScheduleItem it) async =>
      _after(await showEventSheet(context, ref, day: _sel, event: it.event));

  Future<void> _editItem(ScheduleItem it) =>
      it.isCue ? _edit(it) : _phoneItem(it);

  Future<void> _openItem(ScheduleItem it) =>
      it.scriptId == null ? _editItem(it) : _openReading(it);

  Future<void> _openReading(ScheduleItem it) async {
    final id = it.scriptId;
    if (id == null) return;
    final repo = ref.read(scriptRepositoryProvider);
    final s = await repo.getScript(id);
    if (!mounted) return;
    if (s == null || s.scenes.isEmpty) {
      refreshSchedule(ref);
      toast(context, '연결된 대본을 열 수 없어요.');
      return;
    }
    final index = it.sceneIndex.clamp(0, s.scenes.length - 1);
    await repo.markOpened(s.id, s.scenes[index].id);
    if (!mounted) return;
    refreshData(ref);
    context.push('/script/${s.id}/read/$index');
  }

  /// A phone event: link a script or remove just this instance from Cue.
  Future<void> _phoneItem(ScheduleItem it) async {
    final p = it.phone;
    if (p == null) return;
    final repo = ref.read(scheduleRepositoryProvider);
    // Every instance of a repeating event shares one phone row; linking one
    // would hide and rewrite them all.
    final all = await repo.phoneEventsBetween(
      '0000-01-01', '9999-12-31', includeHidden: true,
    );
    final repeats = all.where((x) => x.eventId == p.eventId).length > 1;
    if (!mounted) return;
    final d = dayOf(p.day);
    final action = await showCueSheet<int>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(p.title, style: cue(24, weight: FontWeight.w800, spacing: -1)),
          const SizedBox(height: 6),
          Text(
            [
              '${dayLabel(d)} ${spokenTime(p.startMinute)}',
              ?p.place,
            ].join('\n'),
            style: cue(14.5, height: 1.5, color: CueColors.flip(const Color(0xFF4B4E48))),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: CueButton('삭제', height: 54, onPressed: () => Navigator.pop(c, 1)),
              ),
              if (!repeats) ...[
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: CueButton.primary('대본 연결하기', height: 54, onPressed: () => Navigator.pop(c, 0)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == 0) {
      _after(await showEventSheet(context, ref, day: d, from: p));
    } else {
      await moveToTrash(
        context, ref, TrashKind.phoneEvent, p.id,
        details: 'Cue에서만 삭제해요.\n기기 캘린더의 원본은 그대로 남아요.',
      );
    }
  }

  Future<void> _calendarMenu() async {
    final sync = ref.read(calendarSyncProvider);
    final name = await sync.savedCalendarName();
    if (!mounted) return;
    final pick = await showCueSheet<int>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetOption(
            '캘린더에서 가져오기',
            icon: 'receive',
            onTap: () => Navigator.pop(c, 0),
          ),
          SheetOption(
            '캘린더로 내보내기',
            icon: 'send',
            last: name == null,
            onTap: () => Navigator.pop(c, 1),
          ),
          if (name != null)
            SheetOption(
              '내보낼 캘린더',
              icon: 'calendar',
              last: true,
              trailing: Text(name, style: cue(13, color: _soft)),
              onTap: () => Navigator.pop(c, 2),
            ),
        ],
      ),
    );
    switch (pick) {
      case 0:
        await _receive();
      case 1:
        await _send();
      case 2:
        await _send(choose: true);
    }
  }

  Future<void> _receive() async {
    try {
      final n = await ref.read(calendarSyncProvider).receive();
      if (!mounted) return;
      refreshSchedule(ref);
      toast(context, switch (n) {
        null => '기기 캘린더 접근을 허용해 주세요.',
        0 => '새 일정이 없어요.',
        _ => '일정 $n개를 가져왔어요.',
      });
    } on CalendarException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _send({bool choose = false}) async {
    final sync = ref.read(calendarSyncProvider);
    final phone = ref.read(phoneCalendarProvider);
    try {
      if (!await phone.requestAccess(write: true)) {
        if (mounted) toast(context, '기기 캘린더 접근을 허용해 주세요.');
        return;
      }
      final cals = await phone.calendars();
      if (!mounted) return;
      if (cals.isEmpty) return toast(context, '저장할 캘린더가 없어요.');
      var id = await sync.savedCalendarId();
      if (choose || id == null || !cals.any((c) => c.id == id)) {
        if (!mounted) return;
        final c = await showCueSheet<PhoneCalendarInfo>(
          context,
          (c) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetTitle('내보낼 캘린더'),
              for (var i = 0; i < cals.length; i++)
                SheetOption(
                  cals[i].name,
                  icon: 'calendar',
                  checked: cals[i].id == id,
                  last: i == cals.length - 1,
                  trailing: cals[i].account == cals[i].name
                      ? null
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            cals[i].account,
                            style: cue(12.5, color: _soft),
                          ),
                        ),
                  onTap: () => Navigator.pop(c, cals[i]),
                ),
            ],
          ),
        );
        if (c == null) return;
        await sync.saveCalendar(c.id, c.name);
        id = c.id;
        if (choose) return;
      }
      final n = await sync.send(id);
      if (!mounted) return;
      refreshSchedule(ref);
      toast(
        context,
        n == null
            ? '기기 캘린더 접근을 허용해 주세요.'
            : n == 0
            ? '내보낼 새 일정이 없어요.'
            : '일정 $n개를 내보냈어요.',
      );
    } on CalendarException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  void _startTodo([Todo? todo]) {
    if (_editDay != null) _finishTodo();
    _todoText.text = todo?.text ?? '';
    _todoText.selection = TextSelection.collapsed(offset: _todoText.text.length);
    setState(() {
      _editing = todo;
      _adding = todo == null;
      _editDay = dayKey(_sel);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editDay != null) _todoFocus.requestFocus();
    });
  }

  Future<void> _finishTodo({bool next = false}) async {
    final day = _editDay;
    if (day == null) return;
    final todo = _editing;
    final text = _todoText.text.trim();
    setState(() {
      _editDay = null;
      _editing = null;
      _adding = false;
    });
    if (text.isEmpty) return;
    if (next) _startTodo();
    if (todo?.text == text) return;
    final repo = ref.read(scheduleRepositoryProvider);
    try {
      if (todo == null) {
        await repo.addTodo(day, text);
      } else {
        await repo.renameTodo(todo.id, text);
      }
      if (mounted) refreshSchedule(ref);
    } on RepositoryException catch (e) {
      if (!mounted) return;
      toast(context, e.message);
      if (dayKey(_sel) == day && (_editDay == null || (_adding && _todoText.text.isEmpty))) {
        _startTodo(todo);
        _todoText.text = text;
      }
    }
  }

  Future<void> _toggleTodo(Todo t) async {
    await ref.read(scheduleRepositoryProvider).setTodoDone(t.id, !t.done);
    refreshSchedule(ref);
  }

  Future<void> _deleteTodo(Todo t) async {
    await moveToTrash(context, ref, TrashKind.todo, t.id);
    if (mounted) refreshSchedule(ref);
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final next = ref.watch(nextCueEventProvider).value;
    if (_hasCard != (next != null)) {
      _hasCard = next != null;
      // Keep the calendar where it was when the card comes or goes above it.
      final shift = _hasCard ? _cardExtent : -_cardExtent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients && _scroll.offset > 0)
          _scroll.jumpTo(
            (_scroll.offset + shift).clamp(
              0.0,
              _scroll.position.maxScrollExtent,
            ),
          );
      });
    }
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHead(
            title: '일정',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Material(
                  color: CueColors.ink,
                  shape: const StadiumBorder(),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: _newEvent,
                    child: SizedBox(
                      height: 38,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CueIcon(
                              'plus',
                              size: 16,
                              color: CueColors.onInk,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '일정',
                              style: cue(
                                14.5,
                                weight: FontWeight.w700,
                                color: CueColors.onInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                CueIconButton(
                  'more',
                  tooltip: '캘린더 메뉴',
                  onPressed: _calendarMenu,
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) =>
                  NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    // No stretch at the top: pulling there opens the month instead.
                    child: CustomScrollView(
                      scrollBehavior: ScrollConfiguration.of(context)
                          .copyWith(overscroll: false),
                      controller: _scroll,
                      physics: const ClampingScrollPhysics(),
                      slivers: [
                        if (next != null)
                          SliverToBoxAdapter(child: _ddayCard(next)),
                        SliverToBoxAdapter(
                          child: AnimatedBuilder(
                            animation: _month,
                            builder: (context, _) => _calendar(),
                          ),
                        ),
                        SliverPersistentHeader(
                          pinned: true,
                          delegate: _HeaderDelegate(_dayHeader()),
                        ),
                        SliverToBoxAdapter(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: math.max(
                                0,
                                box.maxHeight - _headerExtent,
                              ),
                            ),
                            child: _dayList(),
                          ),
                        ),
                      ],
                    ),
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ddayCard(ScheduleItem it) {
    final d = dayOf(it.day);
    final n = _daysFromToday(d);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Material(
        color: CueColors.paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CueRadius.md),
          side: BorderSide(color: CueColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openItem(it),
          onLongPress: () => _editItem(it),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DayBadge(n == 0 ? 'D-DAY' : 'D-$n'),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    it.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(22, weight: FontWeight.w700, spacing: -0.8),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${dayLabel(d)} ${spokenTime(it.startMinute)}',
                  style: cue(13.5, color: CueColors.muted),
                ),
                if (it.subIsLink) ...[
                  const SizedBox(height: 12),
                  Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: CueColors.field,
                      borderRadius: BorderRadius.circular(CueRadius.sm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CueIcon(
                          'book',
                          size: 14,
                          color: CueColors.deepGreen,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          it.sub!,
                          style: cue(
                            12.5,
                            weight: FontWeight.w600,
                            color: CueColors.deepGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _calendar() {
    final p = _month.value;
    final rows = _monthRows(_anchor);
    final items =
        ref
            .watch(
              scheduleRangeProvider((
                dayKey(rows.first.first),
                dayKey(rows.last.last),
              )),
            )
            .value ??
        const {};
    final selRow = math.max(
      0,
      rows.indexWhere((r) => r.any((d) => _same(d, _sel))),
    );
    final shown = p > .5 ? _anchor : _sel;
    final today = _today();
    final offToday = p > .5
        ? (_anchor.month != today.month || _anchor.year != today.year)
        : !rows[selRow].any((d) => _same(d, today));

    Widget day(DateTime d) {
      final list = items[dayKey(d)] ?? const [];
      final sel = _same(d, _sel), isToday = _same(d, today);
      final out = d.month != _anchor.month && p > .5;
      final color = sel
          ? CueColors.onLime
          : out
          ? CueColors.flip(const Color(0xFFC8CBC3))
          : d.weekday == DateTime.sunday
          ? _sun
          : CueColors.ink;
      return Expanded(
        child: Semantics(
          button: true,
          selected: sel,
          label: dayLabel(d),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _select(d),
            child: Column(
              children: [
                const SizedBox(height: 4),
                Container(
                  width: 36,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: sel
                      ? BoxDecoration(
                          color: CueColors.lime,
                          shape: BoxShape.circle,
                        )
                      : null,
                  child: Text(
                    '${d.day}',
                    style: cue(
                      15.5,
                      weight: sel
                          ? FontWeight.w700
                          : isToday
                          ? FontWeight.w800
                          : FontWeight.w400,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 5,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (list.any((i) => i.isCue)) _dot(CueColors.leaf),
                      if (list.any((i) => i.isCue) && list.any((i) => !i.isCue))
                        const SizedBox(width: 3),
                      if (list.any((i) => !i.isCue)) _dot(_phoneGray),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onVerticalDragStart: _calDragStart,
      onVerticalDragUpdate: _calDragUpdate,
      onVerticalDragEnd: _calDragEnd,
      child: Container(
        color: CueColors.paper,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  InkWell(
                    borderRadius: BorderRadius.circular(CueRadius.sm),
                    onTap: () => _setMonth(!_open),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${shown.year}년 ${shown.month}월',
                            style: cue(
                              17,
                              weight: FontWeight.w700,
                              spacing: -0.5,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Transform.rotate(
                            angle: p * math.pi,
                            child: CueIcon(
                              'down',
                              size: 16,
                              color: CueColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (offToday)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: OutlinedButton(
                        onPressed: () => setState(() => _sel = _anchor = today),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          side: BorderSide(color: CueColors.border),
                          shape: const StadiumBorder(),
                          foregroundColor: CueColors.ink,
                        ),
                        child: Text(
                          '오늘',
                          style: cue(12.5, weight: FontWeight.w600),
                        ),
                      ),
                    ),
                  CueIconButton(
                    'back',
                    tooltip: '이전',
                    size: 18,
                    extent: 40,
                    color: CueColors.muted,
                    onPressed: () => _stepCalendar(-1),
                  ),
                  CueIconButton(
                    'arrow',
                    tooltip: '다음',
                    size: 18,
                    extent: 40,
                    color: CueColors.muted,
                    onPressed: () => _stepCalendar(1),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            SizedBox(
              height: 22,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final (i, w) in const [
                      '일',
                      '월',
                      '화',
                      '수',
                      '목',
                      '금',
                      '토',
                    ].indexed)
                      Expanded(
                        child: Text(
                          w,
                          textAlign: TextAlign.center,
                          style: cue(12, color: i == 0 ? _sun : _soft),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: _row + (rows.length - 1) * _row * p,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: 0,
                  maxHeight: rows.length * _row,
                  child: Transform.translate(
                    offset: Offset(0, -selRow * _row * (1 - p)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        children: [
                          for (final r in rows)
                            SizedBox(
                              height: _row,
                              child: Row(children: [for (final d in r) day(d)]),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  static Widget _dot(Color c) => Container(
    width: 5,
    height: 5,
    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
  );

  Widget _dayHeader() {
    final n = _daysFromToday(_sel);
    return Container(
      decoration: BoxDecoration(
        color: CueColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        boxShadow: [
          BoxShadow(
            color: Color(0x2620221F),
            blurRadius: 24,
            spreadRadius: -18,
            offset: Offset(0, -10),
          ),
        ],
      ),
      child: Column(
        children: [
          Semantics(
            button: true,
            label: _open ? '목록 접기' : '목록 펼치기',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleSheet,
              child: SizedBox(
                height: 22,
                width: double.infinity,
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: CueColors.flip(const Color(0xFFD9DCD4)),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 22, right: 10),
              child: Row(
                children: [
                  Text(
                    dayLabel(_sel),
                    style: cue(15.5, weight: FontWeight.w700, spacing: -0.4),
                  ),
                  if (n == 0 || n == 1) ...[
                    const SizedBox(width: 8),
                    Text(
                      n == 0 ? '오늘' : '내일',
                      style: cue(13, color: CueColors.muted),
                    ),
                  ],
                  const Spacer(),
                  CueIconButton(
                    'back',
                    tooltip: '전날',
                    size: 18,
                    extent: 40,
                    color: CueColors.muted,
                    onPressed: () => _select(_add(_sel, -1)),
                  ),
                  CueIconButton(
                    'arrow',
                    tooltip: '다음 날',
                    size: 18,
                    extent: 40,
                    color: CueColors.muted,
                    onPressed: () => _select(_add(_sel, 1)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayList() {
    final key = dayKey(_sel);
    final items =
        ref.watch(scheduleRangeProvider((key, key))).value?[key] ??
        const <ScheduleItem>[];
    final upcoming = items.isEmpty
        ? ref.watch(upcomingProvider(key)).value ?? const <ScheduleItem>[]
        : const <ScheduleItem>[];
    final todos = ref.watch(todosProvider(key)).value ?? const <Todo>[];
    final done = todos.where((t) => t.done).length;
    return Container(
      color: CueColors.surface,
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isNotEmpty)
            for (final it in items)
              _eventRow(
                it,
                DayBadge(
                  it.startMinute == null ? '종일' : hhmm(it.startMinute!),
                  on: it.isCue,
                ),
              )
          else if (upcoming.isNotEmpty) ...[
            _section('다가오는 일정', top: 10),
            for (final it in upcoming)
              _eventRow(
                it,
                InkWell(
                  onTap: () => _select(dayOf(it.day)),
                  borderRadius: BorderRadius.circular(CueRadius.md),
                  child: DayBadge(
                    '${dayOf(it.day).month}/${dayOf(it.day).day}',
                    on: it.isCue,
                  ),
                ),
              ),
          ],
          _section(
            '할 일',
            count: todos.isEmpty ? null : '$done/${todos.length}',
            top: items.isEmpty && upcoming.isEmpty ? 10 : 26,
          ),
          for (final t in todos) _todoRow(t),
          _adding ? _todoInput() : _todoAddRow(),
        ],
      ),
    );
  }

  Widget _section(String title, {String? count, double top = 26}) => Padding(
    padding: EdgeInsets.only(top: top, bottom: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        HeadText(title),
        if (count != null) ...[
          const SizedBox(width: 8),
          Text(count, style: cue(13, color: CueColors.muted)),
        ],
      ],
    ),
  );

  Widget _eventRow(ScheduleItem it, Widget lead) => InkWell(
    onTap: () => _openItem(it),
    onLongPress: () => _editItem(it),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  it.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: cue(15.5, weight: FontWeight.w700, spacing: -0.3),
                ),
                if (it.sub case final sub?) ...[
                  const SizedBox(height: 1),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(
                      13.5,
                      weight: it.subIsLink ? FontWeight.w700 : FontWeight.w400,
                      color: it.subIsLink
                          ? CueColors.deepGreen
                          : CueColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (it.scriptId != null)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Doodle('movie-clapper', width: 32, height: 32),
            )
          else if (it.isCue)
            Padding(
              padding: EdgeInsets.only(left: 8),
              child: CueIcon('arrow', size: 14, color: _soft),
            ),
        ],
      ),
    ),
  );

  static Widget _check(bool done) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: done ? CueColors.lime : null,
      borderRadius: BorderRadius.circular(3),
      border: Border.all(
        color: done ? (CueColors.night ? CueColors.lime : CueColors.ink) : CueColors.flip(const Color(0xFFB9C0B1)),
        width: 1.5,
      ),
    ),
    child: done
        ? Center(
            child: CueIcon(
              'check',
              size: 14,
              color: CueColors.onLime,
              strokeWidth: 2.6,
            ),
          )
        : null,
  );

  Widget _todoRow(Todo t) => Container(
    key: ValueKey(t.id),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: CueColors.line)),
    ),
    child: Row(
      children: [
        Semantics(
          checked: t.done,
          label: t.text,
          child: InkWell(
            onTap: () => _toggleTodo(t),
            onLongPress: () => _deleteTodo(t),
            child: SizedBox.square(
              dimension: 48,
              child: Align(alignment: Alignment.centerLeft, child: _check(t.done)),
            ),
          ),
        ),
        Expanded(
          child: _editing?.id == t.id
              ? _todoInput()
              : InkWell(
                  onTap: () => _startTodo(t),
                  onLongPress: () => _deleteTodo(t),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(t.text, style: cue(
                        15, spacing: -0.3, color: t.done ? _soft : CueColors.ink,
                        decoration: t.done ? TextDecoration.lineThrough : null,
                      ).copyWith(decorationColor: _soft)),
                    ),
                  ),
                ),
        ),
      ],
    ),
  );

  Widget _todoAddRow() => InkWell(
    onTap: () => _startTodo(),
    child: SizedBox(
      height: 48,
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Center(
              child: CueIcon('plus', size: 18, color: CueColors.muted),
            ),
          ),
          const SizedBox(width: 26),
          Text('할 일', style: cue(15, color: CueColors.muted)),
        ],
      ),
    ),
  );

  Widget _todoInput() => SizedBox(
    height: 48,
    child: Row(
      children: [
        if (_adding) SizedBox(width: 48, child: Align(alignment: Alignment.centerLeft, child: _check(false))),
        Expanded(
          child: TextField(
            controller: _todoText,
            focusNode: _todoFocus,
            style: cue(15, spacing: -0.3),
            textInputAction: TextInputAction.done,
            inputFormatters: [LengthLimitingTextInputFormatter(Todo.maxLength)],
            decoration: InputDecoration.collapsed(
              hintText: '할 일',
              hintStyle: cue(15, color: CueColors.flip(const Color(0xFF9A9E96))),
            ),
            onEditingComplete: () => _finishTodo(next: true),
            onTapOutside: (_) => _todoFocus.unfocus(),
          ),
        ),
      ],
    ),
  );
}

class _HeaderDelegate extends SliverPersistentHeaderDelegate {
  _HeaderDelegate(this.child);
  final Widget child;

  @override
  double get minExtent => _headerExtent;
  @override
  double get maxExtent => _headerExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(child: child);

  @override
  bool shouldRebuild(_HeaderDelegate old) => true;
}
