import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import 'voice_pack.dart';

Future<bool> downloadVoiceIfNeeded(
  BuildContext context,
  VoicePack pack, {
  bool Function()? canShow,
  VoidCallback? onDownloaded,
}) async {
  if (await pack.isDownloaded()) return true;
  if (!context.mounted || canShow?.call() == false) return false;
  final downloaded = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _VoiceDownloadDialog(pack),
      ) ??
      false;
  if (downloaded) onDownloaded?.call();
  return downloaded;
}

class _VoiceDownloadDialog extends StatefulWidget {
  const _VoiceDownloadDialog(this.pack);
  final VoicePack pack;

  @override
  State<_VoiceDownloadDialog> createState() => _VoiceDownloadDialogState();
}

void _showVoiceModelLicense(BuildContext context) {
  final license = Future.wait([
    rootBundle.loadString('assets/voice/NOTICE'),
    rootBundle.loadString('assets/voice/LICENSE'),
  ]);
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (context) => Scaffold(
      appBar: AppBar(title: const Text('음성 모델 이용약관')),
      body: FutureBuilder<List<String>>(
        future: license,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Center(child: Text('약관을 불러오지 못했어요.'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: SelectableText(snapshot.data!.join('\n\n'), style: cue(14, height: 1.5)),
          );
        },
      ),
    ),
  ));
}

class _VoiceDownloadDialogState extends State<_VoiceDownloadDialog> {
  late final _termsTap = TapGestureRecognizer()
    ..onTap = () => _showVoiceModelLicense(context);
  VoiceDownload? _task;
  double _progress = 0;
  bool _failed = false;
  bool _cancelling = false;

  Future<void> _start() async {
    setState(() {
      _failed = false;
      _cancelling = false;
      _progress = 0;
    });
    try {
      final task = widget.pack.download(
        onProgress: (value) {
          if (mounted) setState(() => _progress = value.clamp(0.0, 1.0));
        },
      );
      setState(() => _task = task);
      await task.done;
      if (mounted) Navigator.of(context).pop(!_cancelling);
    } catch (_) {
      if (!mounted) return;
      if (_cancelling) {
        Navigator.of(context).pop(false);
      } else {
        setState(() {
          _task = null;
          _failed = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _task?.cancel();
    _termsTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = _task != null;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text('음성 모델 다운로드', style: cue(19, weight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '다운로드 후에는 인터넷 없이 사용할 수 있어요.',
              style: cue(14, color: CueColors.muted, height: 1.5),
            ),
            if (!busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text.rich(
                  TextSpan(
                    text: '다운로드하면 음성 모델 ',
                    children: [
                      TextSpan(
                        text: '이용약관',
                        recognizer: _termsTap,
                        style: const TextStyle(decoration: TextDecoration.underline),
                      ),
                      const TextSpan(text: '에 동의하게 됩니다.'),
                    ],
                  ),
                  style: cue(12, color: CueColors.muted, height: 1.5),
                ),
              ),
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 6),
              Text('${(_progress * 100).floor()}%', style: cue(13)),
            ],
            if (_failed) ...[
              const SizedBox(height: 12),
              Text(
                '인터넷 연결과 저장 공간을 확인해 주세요.',
                style: cue(13, color: CueColors.error, height: 1.5),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _cancelling
                ? null
                : () {
                    if (!busy) {
                      Navigator.of(context).pop(false);
                    } else {
                      setState(() => _cancelling = true);
                      _task?.cancel();
                    }
                  },
            child: Text(busy ? '취소' : '나중에'),
          ),
          if (!busy)
            TextButton(
              onPressed: _start,
              child: Text(_failed ? '다시 시도' : '다운로드 (106MB)'),
            ),
        ],
      ),
    );
  }
}
