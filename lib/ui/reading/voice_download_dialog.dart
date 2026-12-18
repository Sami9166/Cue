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
              '한 번만 받아 두면 인터넷 없이도 상대역 대사를 들을 수 있어요. (약 106MB)',
              style: cue(14, color: CueColors.muted, height: 1.5),
            ),
            if (!busy)
              TextButton(
                onPressed: () => _showVoiceModelLicense(context),
                child: Text('음성 모델 이용약관', style: cue(13, color: CueColors.muted)),
              ),
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 6),
              Text('음성 모델을 받고 있어요.', style: cue(13)),
              Text('${(_progress * 100).floor()}%', style: cue(13)),
            ],
            if (_failed) ...[
              const SizedBox(height: 12),
              Text(
                '다운로드하지 못했어요. 인터넷 연결과 저장 공간을 확인해 주세요.',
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
              child: Text(_failed ? '다시 시도' : '다운로드'),
            ),
        ],
      ),
    );
  }
}
