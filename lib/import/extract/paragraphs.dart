/// One line = one paragraph (design 5.1): split on \n / \r\n, trim the right
/// side, drop lines that are blank.
List<String> splitParagraphs(Iterable<String> raw) => [
  for (final block in raw)
    for (final line in block.split(RegExp(r'\r?\n')))
      if (line.trim().isNotEmpty) line.trimRight(),
];
