/// Maps saved UTF-16 annotation ranges across a change to one paragraph.
class ParagraphEdit {
  ParagraphEdit(this.before, this.after) {
    while (_prefix < before.length &&
        _prefix < after.length &&
        before.codeUnitAt(_prefix) == after.codeUnitAt(_prefix)) {
      _prefix++;
    }
    // A shared high surrogate alone is not a shared character.
    if (_splitsRune(before, _prefix) || _splitsRune(after, _prefix)) _prefix--;
    while (_suffix < before.length - _prefix &&
        _suffix < after.length - _prefix &&
        before.codeUnitAt(before.length - _suffix - 1) ==
            after.codeUnitAt(after.length - _suffix - 1)) {
      _suffix++;
    }
    if (_splitsRune(before, before.length - _suffix) ||
        _splitsRune(after, after.length - _suffix)) {
      _suffix--;
    }
  }

  final String before;
  final String after;
  int _prefix = 0;
  int _suffix = 0;

  static bool _splitsRune(String value, int offset) =>
      offset > 0 &&
      offset < value.length &&
      value.codeUnitAt(offset - 1) >= 0xd800 &&
      value.codeUnitAt(offset - 1) <= 0xdbff &&
      value.codeUnitAt(offset) >= 0xdc00 &&
      value.codeUnitAt(offset) <= 0xdfff;

  ({int start, int end}) moveRange(int start, int end) {
    start = start.clamp(0, before.length);
    end = end.clamp(start, before.length);
    final oldEnd = before.length - _suffix;
    final newEnd = after.length - _suffix;
    final delta = after.length - before.length;
    var left = start;
    var right = end;
    if (end <= _prefix) {
      // An insertion exactly at this range's end is not part of the mark.
    } else if (start >= oldEnd) {
      left += delta;
      right += delta;
    } else {
      // Retain an unchanged, unambiguous quote even when edits occurred on
      // both sides of it. Otherwise a mark follows the replacement.
      final quote = before.substring(start, end);
      final found = quote.isEmpty ? -1 : after.indexOf(quote);
      if (found >= 0 && after.indexOf(quote, found + 1) == -1) {
        left = found;
        right = found + quote.length;
      } else {
        left = start <= _prefix ? start : _prefix;
        right = end >= oldEnd ? end + delta : newEnd;
      }
    }
    left = left.clamp(0, after.length);
    right = right.clamp(left, after.length);
    if (_splitsRune(after, left)) left--;
    if (_splitsRune(after, right)) right++;
    if (left == right && after.isNotEmpty) {
      // When the entire marked text disappears, retain the mark on the
      // adjacent character rather than making it invisible or deleting it.
      if (right == after.length) {
        left--;
        if (_splitsRune(after, left)) left--;
      } else {
        right++;
        if (_splitsRune(after, right)) right++;
      }
    }
    return (start: left, end: right);
  }
}
