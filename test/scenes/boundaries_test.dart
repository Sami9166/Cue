import 'package:cue/scenes/boundaries.dart';
import 'package:flutter_test/flutter_test.dart';

const n = 23;
final base = [const Boundary(sceneId: 'a', name: '연습실', start: 0), const Boundary(sceneId: 'b', name: '복도', start: 8), const Boundary(sceneId: 'c', name: '옥상', start: 18)];

List<int> starts(BoundaryResult r) => (r as BoundaryOk).boundaries.map((b) => b.start).toList();

void main() {
  test('a boundary moves inside its neighbours, never onto or past them', () {
    expect(starts(BoundaryOps.move(base, 1, 3, n)), [0, 11, 18]);
    expect(BoundaryOps.move(base, 1, 10, n), isA<BoundaryFail>()); // onto the next start
    expect(BoundaryOps.move(base, 2, 5, n), isA<BoundaryFail>()); // past the end
    expect(BoundaryOps.move(base, 0, 1, n), isA<BoundaryFail>()); // first scene stays at 0
  });

  test('removing a boundary merges scenes and keeps the other ids and names', () {
    final r = (BoundaryOps.remove(base, 1) as BoundaryOk).boundaries;
    expect([for (final b in r) (b.sceneId, b.name, b.start)], [('a', '연습실', 0), ('c', '옥상', 18)]);
    expect(BoundaryOps.remove(base, 0), isA<BoundaryFail>());
  });

  test('validate', () {
    expect(BoundaryOps.validate(base, n), isNull);
    expect(BoundaryOps.validate([const Boundary(name: 'x', start: 1)], n), isNotNull);
    expect(BoundaryOps.validate([...base, const Boundary(name: 'x', start: 8)], n), isNotNull);
  });
}
