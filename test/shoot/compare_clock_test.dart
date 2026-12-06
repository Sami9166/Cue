import 'package:cue/shoot/compare_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A: 10 s video aligned at 4 s; B: 8 s video aligned at 1 s.
  const p = AlignedPair(
    alignA: 4000,
    alignB: 1000,
    durationA: 10000,
    durationB: 8000,
  );

  test('shared time runs from the earliest common start to the earliest common end', () {
    expect(p.minT, -1000); // B has only 1 s before its mark
    expect(p.maxT, 6000); // A has 6 s after its mark
  });

  test('positions follow the marks and clamp to the shared range', () {
    expect(p.positionsAt(0), (4000, 1000));
    expect(p.positionsAt(2500), (6500, 3500));
    expect(p.positionsAt(-5000), (3000, 0));
    expect(p.positionsAt(99999), (10000, 7000));
  });
}
