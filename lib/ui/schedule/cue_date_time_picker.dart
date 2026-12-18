import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../common/widgets.dart';

const _firstYear = 2000;
const _lastYear = 2100;
const _weekdayLabels = ['일', '월', '화', '수', '목', '금', '토'];
Color get _sunday => CueColors.flip(const Color(0xFFB8634F));

/// Cue-styled date picker. Returns null when the user cancels.
Future<DateTime?> showCueDatePicker(
  BuildContext context, {
  required DateTime initialDate,
}) {
  var selectedDate = DateTime(
    initialDate.year,
    initialDate.month,
    initialDate.day,
  );
  var visibleMonth = DateTime(initialDate.year, initialDate.month);
  var wheel = false;

  return showCueSheet<DateTime>(
    context,
    (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setPickerState) {
        final firstDayOffset =
            DateTime(visibleMonth.year, visibleMonth.month).weekday % 7;
        final daysInMonth = DateTime(
          visibleMonth.year,
          visibleMonth.month + 1,
          0,
        ).day;
        final rowCount = (firstDayOffset + daysInMonth + 6) ~/ 7;
        final canGoPrevious =
            visibleMonth.year > _firstYear || visibleMonth.month > 1;
        final canGoNext =
            visibleMonth.year < _lastYear || visibleMonth.month < 12;
        final today = DateTime.now();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '날짜 선택',
                style: cue(20, weight: FontWeight.w700, spacing: -0.5),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _CalendarArrow(
                  label: '이전 달',
                  icon: 'back',
                  enabled: canGoPrevious && !wheel,
                  onTap: () => setPickerState(
                    () => visibleMonth = DateTime(
                      visibleMonth.year,
                      visibleMonth.month - 1,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  expanded: wheel,
                  label: '연도와 월 선택',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(CueRadius.sm),
                    onTap: () => setPickerState(() => wheel = !wheel),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${visibleMonth.year}년 ${visibleMonth.month}월',
                              style: cue(16, weight: FontWeight.w700),
                            ),
                            const SizedBox(width: 4),
                            CueIcon(
                              wheel ? 'up' : 'down',
                              size: 13,
                              color: CueColors.muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _CalendarArrow(
                  label: '다음 달',
                  icon: 'arrow',
                  enabled: canGoNext && !wheel,
                  onTap: () => setPickerState(
                    () => visibleMonth = DateTime(
                      visibleMonth.year,
                      visibleMonth.month + 1,
                    ),
                  ),
                ),
              ],
            ),
            if (wheel)
              _MonthWheel(
                month: visibleMonth,
                onChanged: (month) =>
                    setPickerState(() => visibleMonth = month),
              ),
            if (!wheel) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  for (var index = 0; index < _weekdayLabels.length; index++)
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: Center(
                          child: Text(
                            _weekdayLabels[index],
                            style: cue(
                              13,
                              color: index == 0 ? _sunday : CueColors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: rowCount * 7,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisExtent: 48,
                ),
                itemBuilder: (context, index) {
                  final day = index - firstDayOffset + 1;
                  if (day < 1 || day > daysInMonth) {
                    return const SizedBox.shrink();
                  }

                  final date = DateTime(
                    visibleMonth.year,
                    visibleMonth.month,
                    day,
                  );
                  final isSelected = _sameDay(date, selectedDate);
                  final isToday = _sameDay(date, today);
                  final isSunday = date.weekday == DateTime.sunday;

                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: _dateSemanticsLabel(date, isToday),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setPickerState(() => selectedDate = date),
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? CueColors.ink
                                  : Colors.transparent,
                              shape: BoxShape.circle,
                              border: isToday && !isSelected
                                  ? Border.all(color: CueColors.border)
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              day.toString(),
                              style: cue(
                                15,
                                weight: isSelected || isToday
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: isSelected
                                    ? CueColors.onInk
                                    : isSunday
                                    ? _sunday
                                    : CueColors.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: CueButton(
                    '취소',
                    onPressed: () => Navigator.pop(sheetContext),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CueButton.primary(
                    '선택',
                    onPressed: () => Navigator.pop(
                      sheetContext,
                      DateTime(
                        selectedDate.year,
                        selectedDate.month,
                        selectedDate.day,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

typedef CueTimeSelection = ({bool confirmed, int? minute});

/// Cue-styled time picker. A confirmed null minute means an all-day event.
Future<CueTimeSelection> showCueTimePicker(
  BuildContext context, {
  required int? initialMinute,
}) async {
  final result = await showCueSheet<CueTimeSelection>(
    context,
    (_) => _CueTimePicker(initialMinute: initialMinute),
  );
  return result ?? (confirmed: false, minute: null);
}

class _CueTimePicker extends StatefulWidget {
  const _CueTimePicker({required this.initialMinute});

  final int? initialMinute;

  @override
  State<_CueTimePicker> createState() => _CueTimePickerState();
}

class _CueTimePickerState extends State<_CueTimePicker> {
  late final TextEditingController _hourController;
  late final TextEditingController _minuteController;
  late final FocusNode _hourFocus;
  late final FocusNode _minuteFocus;
  late bool _allDay;
  late bool _isAfternoon;

  @override
  void initState() {
    super.initState();
    final initialValue = widget.initialMinute ?? 600;
    final initialHour = (initialValue ~/ 60) % 12;
    _hourController = TextEditingController(
      text: (initialHour == 0 ? 12 : initialHour).toString(),
    );
    _minuteController = TextEditingController(
      text: (initialValue % 60).toString().padLeft(2, '0'),
    );
    _hourFocus = FocusNode();
    _minuteFocus = FocusNode();
    _allDay = widget.initialMinute == null;
    _isAfternoon = initialValue >= 720;
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    _hourFocus.dispose();
    _minuteFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hourValue = int.tryParse(_hourController.text);
    final minuteValue = int.tryParse(_minuteController.text);
    final validHour = hourValue != null && hourValue >= 1 && hourValue <= 12;
    final validMinute =
        minuteValue != null && minuteValue >= 0 && minuteValue <= 59;
    final hasInvalidNumber =
        (!validHour && _hourController.text.isNotEmpty) ||
        (!validMinute && _minuteController.text.isNotEmpty);
    final canConfirm = _allDay || (validHour && validMinute);
    final period = _isAfternoon ? '오후' : '오전';
    final formattedTime =
        '$period $hourValue:${minuteValue?.toString().padLeft(2, '0') ?? ''}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '시간 선택',
            style: cue(20, weight: FontWeight.w700, spacing: -0.5),
          ),
        ),
        SizedBox(
          height: 56,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _allDay
                  ? '종일'
                  : validHour && validMinute
                  ? formattedTime
                  : '',
              style: cue(29, weight: FontWeight.w700, spacing: -0.8),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: CueColors.seg,
            borderRadius: BorderRadius.circular(CueRadius.md),
          ),
          child: Row(
            children: [
              _SegmentOption(
                label: '종일',
                selected: _allDay,
                onTap: () {
                  FocusScope.of(context).unfocus();
                  setState(() => _allDay = true);
                },
              ),
              _SegmentOption(
                label: '시간 지정',
                selected: !_allDay,
                onTap: () => setState(() => _allDay = false),
              ),
            ],
          ),
        ),
        if (!_allDay) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 116,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: CueColors.seg,
                    borderRadius: BorderRadius.circular(CueRadius.md),
                  ),
                  child: Row(
                    children: [
                      _SegmentOption(
                        label: '오전',
                        selected: !_isAfternoon,
                        onTap: () => setState(() => _isAfternoon = false),
                      ),
                      _SegmentOption(
                        label: '오후',
                        selected: _isAfternoon,
                        onTap: () => setState(() => _isAfternoon = true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _TimeNumberField(
                  label: '시',
                  controller: _hourController,
                  focusNode: _hourFocus,
                  invalid: _hourController.text.isNotEmpty && !validHour,
                  action: TextInputAction.next,
                  onChanged: () => setState(() {}),
                  onSubmitted: () =>
                      FocusScope.of(context).requestFocus(_minuteFocus),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _TimeNumberField(
                  label: '분',
                  controller: _minuteController,
                  focusNode: _minuteFocus,
                  invalid: _minuteController.text.isNotEmpty && !validMinute,
                  action: TextInputAction.done,
                  onChanged: () => setState(() {}),
                  onSubmitted: () => FocusScope.of(context).unfocus(),
                ),
              ),
            ],
          ),
          if (hasInvalidNumber)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '시는 1~12, 분은 0~59로 입력해 주세요.',
                style: cue(13, color: CueColors.error),
              ),
            ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: CueButton(
                '취소',
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  Navigator.pop(context, (confirmed: false, minute: null));
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CueButton.primary(
                '선택',
                onPressed: canConfirm
                    ? () {
                        FocusScope.of(context).unfocus();
                        final minute = _allDay
                            ? null
                            : ((hourValue! % 12) + (_isAfternoon ? 12 : 0)) *
                                      60 +
                                  minuteValue!;
                        Navigator.pop(context, (
                          confirmed: true,
                          minute: minute,
                        ));
                      }
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _dateSemanticsLabel(DateTime date, bool today) {
  const weekdays = ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'];
  final year = date.year;
  final month = date.month;
  final day = date.day;
  final weekday = weekdays[date.weekday - 1];
  return today
      ? '$year년 $month월 $day일 $weekday, 오늘'
      : '$year년 $month월 $day일 $weekday';
}

class _CalendarArrow extends StatelessWidget {
  const _CalendarArrow({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: label,
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(CueRadius.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(CueRadius.sm),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Opacity(
              opacity: enabled ? 1 : 0.3,
              child: CueIcon(icon, size: 19, color: CueColors.muted),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Year and month on two scroll wheels, in place of the day grid.
class _MonthWheel extends StatefulWidget {
  const _MonthWheel({required this.month, required this.onChanged});

  final DateTime month;
  final ValueChanged<DateTime> onChanged;

  @override
  State<_MonthWheel> createState() => _MonthWheelState();
}

class _MonthWheelState extends State<_MonthWheel> {
  late final _year = FixedExtentScrollController(
    initialItem: widget.month.year - _firstYear,
  );
  late final _month = FixedExtentScrollController(
    initialItem: widget.month.month - 1,
  );

  @override
  void dispose() {
    _year.dispose();
    _month.dispose();
    super.dispose();
  }

  Widget _wheel(
    FixedExtentScrollController controller,
    int count,
    String Function(int) label,
    ValueChanged<int> onSelected,
  ) => CupertinoPicker(
    scrollController: controller,
    itemExtent: 44,
    selectionOverlay: const SizedBox.shrink(),
    onSelectedItemChanged: onSelected,
    children: [
      for (var i = 0; i < count; i++)
        Center(
          child: Text(label(i), style: cue(19, weight: FontWeight.w600)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 264,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          height: 44,
          decoration: BoxDecoration(
            color: CueColors.seg,
            borderRadius: BorderRadius.circular(CueRadius.md),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: _wheel(
                _year,
                _lastYear - _firstYear + 1,
                (i) => '${_firstYear + i}년',
                (i) => widget.onChanged(
                  DateTime(_firstYear + i, widget.month.month),
                ),
              ),
            ),
            Expanded(
              child: _wheel(
                _month,
                12,
                (i) => '${i + 1}월',
                (i) => widget.onChanged(DateTime(widget.month.year, i + 1)),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _SegmentOption extends StatelessWidget {
  const _SegmentOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? CueColors.ink : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: Text(
                label,
                style: cue(
                  14,
                  weight: FontWeight.w600,
                  color: selected ? CueColors.onInk : CueColors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TimeNumberField extends StatelessWidget {
  const _TimeNumberField({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.invalid,
    required this.action,
    required this.onChanged,
    required this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool invalid;
  final TextInputAction action;
  final VoidCallback onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(CueRadius.sm),
      borderSide: BorderSide(
        color: invalid ? CueColors.error : CueColors.border,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: cue(13, color: CueColors.muted)),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          textInputAction: action,
          textAlign: TextAlign.center,
          style: cue(21, weight: FontWeight.w600),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: CueColors.surface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: CueColors.ink, width: 1.5),
            ),
          ),
          onChanged: (_) => onChanged(),
          onSubmitted: (_) => onSubmitted(),
        ),
      ],
    );
  }
}
