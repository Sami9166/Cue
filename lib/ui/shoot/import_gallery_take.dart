import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../common/widgets.dart';

Future<void> importGalleryTake(
  BuildContext context,
  WidgetRef ref, {
  String? scriptId,
  String? sceneId,
}) async {
  final repo = ref.read(takeRepositoryProvider);
  try {
    final List<(String, String, int)> selected;
    if (Platform.isAndroid) {
      final videos = await galleryVideoChannel.invokeListMethod<Map<Object?, Object?>>(
        'pick',
      );
      if (videos == null) return;
      selected = [
        for (final video in videos)
          (
            importedVideoPrefix + (video['uri'] as String),
            (video['name'] as String?) ?? '',
            video['duration'] as int,
          ),
      ];
    } else if (Platform.isIOS) {
      final state = await PhotoManager.requestPermissionExtend();
      if (!context.mounted) return;
      if (!state.hasAccess) {
        if (await confirmSheet(
          context,
          title: '사진 접근 권한이 필요해요',
          body: '설정에서 Cue의 사진 접근을 허용해 주세요.',
          confirm: '설정 열기',
        )) {
          await PhotoManager.openSetting();
        }
        return;
      }
      final asset = await Navigator.of(context).push<AssetEntity>(
        MaterialPageRoute(
          builder: (_) =>
              _GalleryVideos(limited: state == PermissionState.limited),
        ),
      );
      if (asset == null) return;
      final uri = importedVideoPrefix + asset.id;
      // Validate that the original is accessible without exporting or downloading it.
      await originalIosVideo(uri);
      selected = [(uri, await asset.titleAsync, asset.duration * 1000)];
    } else {
      throw const MediaException('이 기기에서는 갤러리 영상을 가져올 수 없어요.');
    }

    if (!context.mounted) return;
    final existing = sceneId == null
        ? (await repo.recentTakes(limit: 1 << 30)).where((take) => take.isFree)
        : await repo.takesForScene(sceneId);
    final known = {for (final take in existing) take.mediaUri};
    var added = 0;
    for (final (uri, originalName, duration) in selected) {
      if (!known.add(uri)) continue;
      final takeNo = await repo.nextTakeNo(sceneId);
      final name = originalName
          .replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), '')
          .trim();
      // Android's system picker can hide file names and expose only a numeric ID.
      final title = name.isEmpty || RegExp(r'^\d+$').hasMatch(name)
          ? '갤러리 영상 $takeNo'
          : name;
      await repo.addTake(
        scriptId: scriptId,
        sceneId: sceneId,
        takeNo: takeNo,
        fileName: title,
        mediaUri: uri,
        durationMs: duration,
      );
      added++;
    }
    if (!context.mounted) return;
    if (added == 0) {
      toast(context, '이미 추가한 영상이에요.');
      return;
    }
    refreshData(ref);
    toast(context, added == 1 ? '테이크에 추가했어요.' : '테이크 $added개를 추가했어요.');
  } on MediaException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on PlatformException {
    if (context.mounted) toast(context, '영상을 열 수 없어요. 기기에 저장된 영상을 선택해 주세요.');
  } catch (_) {
    if (context.mounted) toast(context, '테이크에 추가하지 못했어요.');
  }
}

class _GalleryVideos extends StatefulWidget {
  const _GalleryVideos({required this.limited});
  final bool limited;
  @override
  State<_GalleryVideos> createState() => _GalleryVideosState();
}

class _GalleryVideosState extends State<_GalleryVideos> {
  final _videos = <AssetEntity>[];
  bool _loading = true, _more = true, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await PhotoManager.getAssetListRange(
        start: _videos.length,
        end: _videos.length + 40,
        type: RequestType.video,
      );
      if (!mounted) return;
      setState(() {
        _videos.addAll(page);
        _more = page.length == 40;
        _loading = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          _failed = true;
          _loading = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: CueBar(
      title: '갤러리 영상 선택',
      actions: [
        if (widget.limited)
          TextButton(
            onPressed: _loading
                ? null
                : () async {
                    setState(() => _loading = true);
                    try {
                      await PhotoManager.presentLimited(
                        type: RequestType.video,
                      );
                    } catch (_) {
                      if (mounted) toast(context, '사진 접근 설정을 열 수 없어요.');
                    }
                    if (!mounted) return;
                    setState(() {
                      _videos.clear();
                      _failed = false;
                    });
                    await _load();
                  },
            child: const Text('영상 더 선택'),
          ),
      ],
    ),
    body: ListView.builder(
      itemCount: _videos.length + 1,
      itemBuilder: (context, index) {
        if (index == _videos.length) {
          if (_loading) return const Center(child: CircularProgressIndicator());
          if (_failed) return const Center(child: Text('갤러리를 열지 못했어요.'));
          if (_videos.isEmpty)
            return const Center(child: Text('선택할 영상이 없어요.'));
          if (!_more) return const SizedBox.shrink();
          return TextButton(
            onPressed: () {
              setState(() => _loading = true);
              _load();
            },
            child: const Text('더 보기'),
          );
        }
        final asset = _videos[index];
        return ListTile(
          leading: FutureBuilder<Uint8List?>(
            future: asset.thumbnailDataWithSize(const ThumbnailSize(120, 120)),
            builder: (_, snapshot) => snapshot.data == null
                ? const Icon(Icons.movie)
                : Image.memory(
                    snapshot.data!,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                  ),
          ),
          title: FutureBuilder<String>(
            future: asset.titleAsync,
            builder: (_, snapshot) =>
                Text(snapshot.data?.isNotEmpty == true ? snapshot.data! : '영상'),
          ),
          subtitle: Text(clockLabel(asset.duration * 1000)),
          onTap: () => Navigator.pop(context, asset),
        );
      },
    ),
  );
}
