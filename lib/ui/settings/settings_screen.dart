import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoDatePicker, CupertinoDatePickerMode, CupertinoTextThemeData, CupertinoTheme, CupertinoThemeData;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../app/theme.dart';
import '../../app/theme_mode.dart';
import '../../data/providers.dart';
import '../../schedule/dday_reminders.dart';
import '../common/coach_marks.dart';
import '../common/trash_screen.dart';
import '../common/widgets.dart';
import '../reading/voice_pack.dart';

/// 설정: schedule reminders, what Cue keeps on the device, licenses.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with WidgetsBindingObserver {
  bool? _reminders;

  /// Device notification permission; see [DdayReminders.deviceAllows].
  bool? _device;
  int _minute = DdayReminders.defaultMinute;
  List<int> _leads = DdayReminders.defaultLeads;
  bool _savingReminders = false;
  int? _takes;
  int? _dataBytes;
  int? _voiceBytes;
  bool _deletingVoice = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the system settings: show what the device allows now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadDevice();
  }

  Future<void> _loadDevice() async {
    final device = await ref.read(ddayRemindersProvider).deviceAllows();
    if (mounted) setState(() => _device = device);
  }

  Future<void> _load() async {
    final service = ref.read(ddayRemindersProvider);
    final reminders = await service.isEnabled();
    final minute = await service.reminderMinute();
    final leads = await service.reminderLeads();
    if (mounted) {
      setState(() {
        _reminders = reminders;
        _minute = minute;
        _leads = leads;
      });
    }
    await Future.wait([_loadDevice(), _loadTakes(), _loadData(), _loadVoice()]);
  }

  Future<void> _loadTakes() async {
    try {
      final takes = await ref.read(takeRepositoryProvider).countTakes();
      if (mounted) setState(() => _takes = takes);
    } catch (_) {
      // The row stays empty if the records can't be read.
    }
  }

  /// The SQLite file with its journal: scripts, notes, ink and take records.
  Future<void> _loadData() async {
    try {
      final path = (await ref.read(databaseProvider)).path;
      var total = 0;
      for (final name in [path, '$path-wal', '$path-shm', '$path-journal']) {
        final file = File(name);
        if (await file.exists()) total += await file.length();
      }
      if (mounted) setState(() => _dataBytes = total);
    } catch (_) {
      // The row stays empty if the file can't be read.
    }
  }

  Future<void> _loadVoice() async {
    final bytes = await VoicePack.downloadedBytes();
    if (mounted) setState(() => _voiceBytes = bytes);
  }

  Future<void> _setReminders(bool on) async {
    if (_savingReminders) return;
    setState(() {
      _savingReminders = true;
      _reminders = on;
    });
    final reminders = ref.read(ddayRemindersProvider);
    final warning = await reminders.setEnabled(ref.read(scheduleRepositoryProvider), on);
    final saved = await reminders.isEnabled();
    final device = await reminders.deviceAllows();
    if (!mounted) return;
    setState(() {
      _savingReminders = false;
      _reminders = saved;
      _device = device;
    });
    if (warning != null) toast(context, warning);
  }

  Future<void> _setDark(bool dark) async {
    if (!await ref.read(themeModeProvider.notifier).set(dark ? ThemeMode.dark : ThemeMode.light) && mounted) {
      toast(context, '화면 설정을 저장하지 못했어요.');
    }
  }

  Future<void> _pickDays() async {
    final picked = {..._leads};
    final ok = await showCueSheet<bool>(
      context,
      (c) => StatefulBuilder(
        builder: (c, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetTitle('알림 날짜'),
            for (final entry in DdayReminders.leadChoices.entries)
              CueCheck(
                label: entry.value,
                value: picked.contains(entry.key),
                onChanged: (on) => set(() => on ? picked.add(entry.key) : picked.remove(entry.key)),
              ),
            const SizedBox(height: 16),
            Opacity(
              opacity: picked.isEmpty ? 0.35 : 1,
              child: CueCta('저장', onPressed: picked.isEmpty ? null : () => Navigator.pop(c, true)),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final leads = [for (final lead in DdayReminders.leadChoices.keys) if (picked.contains(lead)) lead];
    if (leads.join() == _leads.join()) return;
    final before = _leads;
    setState(() => _leads = leads);
    final service = ref.read(ddayRemindersProvider);
    final warning = await service.setReminderLeads(ref.read(scheduleRepositoryProvider), leads);
    if (!mounted || warning == null) return;
    final saved = await service.reminderLeads();
    if (!mounted) return;
    setState(() => _leads = saved.join() == leads.join() ? leads : before);
    toast(context, warning);
  }

  Future<void> _pickTime() async {
    var picked = _minute;
    final ok = await showCueSheet<bool>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetTitle('알림 시간'),
          SizedBox(
            height: 200,
            child: CupertinoTheme(
              data: CupertinoThemeData(
                textTheme: CupertinoTextThemeData(dateTimePickerTextStyle: cue(21, color: CueColors.ink)),
              ),
              child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.time,
              minuteInterval: 10,
              initialDateTime: DateTime(2000, 1, 1, _minute ~/ 60, _minute % 60 ~/ 10 * 10),
              onDateTimeChanged: (t) => picked = t.hour * 60 + t.minute,
              ),
            ),
          ),
          const SizedBox(height: 12),
          CueCta('저장', onPressed: () => Navigator.pop(c, true)),
        ],
      ),
    );
    if (ok != true || !mounted || picked == _minute) return;
    final before = _minute;
    setState(() => _minute = picked);
    final warning = await ref.read(ddayRemindersProvider).setReminderMinute(ref.read(scheduleRepositoryProvider), picked);
    if (!mounted) return;
    if (warning != null) {
      final saved = await ref.read(ddayRemindersProvider).reminderMinute();
      if (!mounted) return;
      setState(() => _minute = saved == picked ? picked : before);
      toast(context, warning);
    }
  }

  Future<void> _deleteVoice() async {
    if (VoicePack.downloading) return toast(context, '음성 모델을 받는 중이에요.');
    final ok = await showCueSheet<bool>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetTitle('음성 모델을 삭제할까요?'),
          Text('상대역 음성을 다시 쓰려면 새로 받아야 해요.', style: cue(14, color: CueColors.muted)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: CueButton('취소', onPressed: () => Navigator.pop(c))),
              const SizedBox(width: 8),
              Expanded(
                child: CueButton('삭제', kind: CueButtonKind.dark, onPressed: () => Navigator.pop(c, true)),
              ),
            ],
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deletingVoice = true);
    try {
      await VoicePack.deleteDownload();
    } catch (_) {
      if (mounted) toast(context, '음성 모델을 삭제하지 못했어요.');
    }
    await _loadVoice();
    if (mounted) setState(() => _deletingVoice = false);
  }

  @override
  Widget build(BuildContext context) {
    final voice = _voiceBytes;
    // On only when Cue wants reminders and the device shows them.
    final remindersOn = _reminders == true && _device != false && _device != null;
    return Scaffold(
      backgroundColor: CueColors.paper,
      appBar: const CueBar(title: '설정'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          const _Section('알림'),
          _Row(
            title: '일정 알림',
            trailing: _Toggle(
              value: remindersOn,
              onChanged: _reminders == null || _savingReminders ? null : _setReminders,
            ),
            onTap: _reminders == null || _savingReminders ? null : () => _setReminders(!remindersOn),
          ),
          if (_reminders == true && _device == false)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(child: Text('기기에서 알림이 꺼져 있어요.', style: cue(13.5, color: CueColors.muted))),
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: CueColors.ink),
                    onPressed: openAppSettings,
                    child: Text('설정 열기', style: cue(14, weight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          if (remindersOn) ...[
            _Row(title: '알림 날짜', trailing: _Pick(DdayReminders.leadsLabel(_leads)), onTap: _pickDays),
            _Row(title: '알림 시간', trailing: _Pick(DdayReminders.timeLabel(_minute)), onTap: _pickTime),
          ],
          const _Section('화면'),
          _Row(
            title: '테마',
            trailing: _Toggle(value: CueColors.night, onChanged: _setDark, sunMoon: true),
            onTap: () => _setDark(!CueColors.night),
          ),
          const _Section('저장 공간'),
          _Row(title: '테이크', trailing: _Value(_takes == null ? '' : '$_takes개')),
          _Row(
            title: '음성 모델',
            trailing: voice == null
                ? const _Value('')
                : voice == 0
                ? const _Value('받지 않음')
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Value(_size(voice)),
                      const SizedBox(width: 4),
                      TextButton(
                        onPressed: _deletingVoice ? null : _deleteVoice,
                        child: Text('삭제', style: cue(14, weight: FontWeight.w600, color: CueColors.error)),
                      ),
                    ],
                  ),
          ),
          _Row(title: '대본과 메모', trailing: _Value(_dataBytes == null ? '' : _size(_dataBytes!))),
          _Row(
            title: '휴지통',
            trailing: const CueIcon('arrow', size: 12),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrashScreen()));
              if (mounted) _load();
            },
          ),
          const _Section('앱 정보'),
          _Row(
            title: '오픈소스 라이선스',
            trailing: const CueIcon('arrow', size: 12),
            onTap: () => showLicensePage(context: context, applicationName: 'Cue'),
          ),
          _Row(
            title: '기능 안내 다시 보기',
            trailing: const CueIcon('arrow', size: 12),
            onTap: () => CoachMarks.reset(context),
          ),
        ],
      ),
    );
  }
}

String _size(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= 100 * mb) return '${(bytes / mb).round()}MB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)}MB';
  return '${(bytes / 1024).ceil()}KB';
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 4),
    child: Text(text, style: cue(13.5, weight: FontWeight.w600, color: CueColors.muted)),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, required this.trailing, this.onTap});
  final String title;
  final Widget trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
      child: Row(
        children: [
          Expanded(child: Text(title, style: cue(15.5, weight: FontWeight.w500, spacing: -0.4))),
          trailing,
        ],
      ),
    ),
  );
}

/// Current choice and a chevron; the row opens a sheet to change it.
class _Pick extends StatelessWidget {
  const _Pick(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 230),
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(14.5, color: CueColors.muted)),
      ),
      const SizedBox(width: 8),
      const CueIcon('arrow', size: 12),
    ],
  );
}

class _Value extends StatelessWidget {
  const _Value(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: cue(14.5, color: CueColors.muted));
}

/// The same track and knob as [CueSwitch], label-less for a settings row.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, this.onChanged, this.sunMoon = false});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool sunMoon;
  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    enabled: onChanged != null,
    child: GestureDetector(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: SizedBox(
        width: 48,
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            width: 44,
            height: 26,
            padding: const EdgeInsets.all(3),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: value ? (CueColors.night ? CueColors.lime : CueColors.ink) : CueColors.switchOff,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(shape: BoxShape.circle, color: value ? (CueColors.night ? CueColors.onLime : CueColors.lime) : (CueColors.night ? CueColors.ink : Colors.white)),
              child: sunMoon
                  ? Icon(value ? Icons.dark_mode_rounded : Icons.light_mode_rounded, size: 14, color: value ? CueColors.lime : CueColors.muted)
                  : null,
            ),
          ),
        ),
      ),
    ),
  );
}
