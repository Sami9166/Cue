/// A scene start. [start] is a paragraph index; [sceneId] is null for a scene
/// not saved yet.
class Boundary {
  const Boundary({this.sceneId, required this.name, required this.start});
  final String? sceneId;
  final String name;
  final int start;

  Boundary copyWith({String? name, int? start}) => Boundary(sceneId: sceneId, name: name ?? this.name, start: start ?? this.start);
}

class BoundaryError {
  const BoundaryError(this.message);
  final String message;
}

sealed class BoundaryResult {
  const BoundaryResult();
}

class BoundaryOk extends BoundaryResult {
  const BoundaryOk(this.boundaries);
  final List<Boundary> boundaries;
}

class BoundaryFail extends BoundaryResult {
  const BoundaryFail(this.error);
  final BoundaryError error;
}

/// Rules (design 5.3): the first scene starts at paragraph 0, boundaries never
/// cross or touch, no empty scene, every paragraph in exactly one scene.
abstract final class BoundaryOps {
  static BoundaryResult _fail(String m) => BoundaryFail(BoundaryError(m));

  static BoundaryResult move(List<Boundary> b, int index, int delta, int paraCount) {
    if (index <= 0 || index >= b.length) return _fail('첫 씬의 시작은 옮길 수 없어요.');
    final to = b[index].start + delta;
    final lo = b[index - 1].start;
    final hi = index + 1 < b.length ? b[index + 1].start : paraCount;
    if (to <= lo || to >= hi) return _fail('씬마다 한 문단 이상 남겨 주세요.');
    return BoundaryOk([...b]..[index] = b[index].copyWith(start: to));
  }

  static BoundaryResult add(List<Boundary> b, int at, int paraCount) {
    if (at <= 0 || at >= paraCount) return _fail('여기에는 씬을 나눌 수 없어요.');
    if (b.any((x) => x.start == at)) return _fail('이미 씬이 시작되는 곳이에요.');
    final next = [...b, Boundary(name: '', start: at)]..sort((x, y) => x.start.compareTo(y.start));
    final i = next.indexWhere((x) => x.start == at);
    next[i] = Boundary(name: '씬 ${i + 1}', start: at);
    return BoundaryOk(next);
  }

  static BoundaryResult remove(List<Boundary> b, int index) {
    if (index <= 0 || index >= b.length) return _fail('첫 씬의 시작은 지울 수 없어요.');
    return BoundaryOk([...b]..removeAt(index));
  }

  static BoundaryResult rename(List<Boundary> b, int index, String name) {
    final n = name.trim();
    if (n.isEmpty) return _fail('씬 이름을 입력해 주세요.');
    return BoundaryOk([...b]..[index] = b[index].copyWith(name: n));
  }

  /// Boundaries after paragraph [i] became [count] paragraphs (0 deletes it),
  /// leaving [paraCount] in all. A scene emptied by a delete merges into the next.
  static List<Boundary> resplit(List<Boundary> b, int i, int count, int paraCount) {
    final out = <Boundary>[];
    for (final x in b) {
      final s = x.start < i || (x.start == i && count > 0) ? x.start : x.start == i ? i : x.start + count - 1;
      if (s >= paraCount || (out.isNotEmpty && out.last.start >= s)) continue;
      out.add(x.copyWith(start: s));
    }
    return out;
  }

  static BoundaryError? validate(List<Boundary> b, int paraCount) {
    if (b.isEmpty || b.first.start != 0) return const BoundaryError('첫 씬은 첫 문단에서 시작해야 해요.');
    for (var i = 0; i < b.length; i++) {
      if (b[i].name.trim().isEmpty) return const BoundaryError('씬 이름을 입력해 주세요.');
      if (b[i].start >= paraCount) return const BoundaryError('씬 경계가 본문 밖에 있어요.');
      if (i > 0 && b[i].start <= b[i - 1].start) return const BoundaryError('빈 씬이나 겹친 경계가 있어요.');
    }
    return null;
  }
}
