import 'package:flutter/material.dart';

import '../../data/list_pages.dart';
import 'widgets.dart';

/// One request per visible page. Rows share their page future, including
/// during selection rebuilds. A revision change discards the old futures.
class PagedList<T> extends StatefulWidget {
  const PagedList({
    super.key,
    required this.revision,
    required this.count,
    required this.load,
    required this.row,
    this.header = const [],
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
    this.controller,
  });
  final ScrollController? controller;
  final Object revision;
  final int count;
  final Future<List<T>> Function(int offset) load;
  final Widget Function(T, int) row;
  final List<Widget> header;
  final EdgeInsets padding;
  final bool shrinkWrap;
  @override
  State<PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<PagedList<T>> {
  final _pages = <int, Future<List<T>>>{};
  @override
  void didUpdateWidget(PagedList<T> old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision || old.count != widget.count)
      _pages.clear();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    shrinkWrap: widget.shrinkWrap,
    controller: widget.controller,
    primary: false,
    padding: widget.padding,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    itemCount: widget.header.length + widget.count,
    itemBuilder: (context, index) {
      if (index < widget.header.length) return widget.header[index];
      final i = index - widget.header.length;
      final start = i - i % pageSize;
      final future = _pages.putIfAbsent(start, () => widget.load(start));
      return FutureBuilder<List<T>>(
        key: ValueKey((future, i)),
        future: future,
        builder: (context, snapshot) {
          final rows = snapshot.data;
          if (rows != null && i - start < rows.length)
            return widget.row(rows[i - start], i);
          final failed = snapshot.hasError || rows != null;
          return SizedBox(
            height: 64,
            child: i != start && !failed
                ? null
                : Center(
                    child: failed
                        ? TextButton(
                            onPressed: () =>
                                setState(() => _pages.remove(start)),
                            child: const Text('다시 시도'),
                          )
                        : const CircularProgressIndicator(),
                  ),
          );
        },
      );
    },
  );
}

Future<Choice?> pickLibraryItem(
  BuildContext context,
  ListPages store, {
  String? scriptId,
  String? exclude,
  String? selected,
  required String title,
  required String empty,
  String? icon,
}) async {
  final count = scriptId == null
      ? (await store.scriptCount('')) - (exclude == null ? 0 : 1)
      : (await store.info(scriptId))?.scenes ?? 0;
  if (!context.mounted) return null;
  if (count <= 0) {
    toast(context, empty);
    return null;
  }
  return showCueSheet<Choice>(
    context,
    (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetTitle(title),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * .65,
          ),
          child: PagedList<Choice>(
            revision: store,
            count: count,
            shrinkWrap: true,
            load: (offset) async {
              if (scriptId == null) return store.choices(offset, exclude);
              return [
                for (final s in await store.scenes(scriptId, offset))
                  (
                    id: s.id,
                    title:
                        '씬 ${(s.index + 1).toString().padLeft(2, '0')}  ${s.name}',
                  ),
              ];
            },
            row: (item, i) => SheetOption(
              item.title,
              icon: icon,
              last: i == count - 1,
              checked: item.id == selected,
              onTap: () => Navigator.pop(c, item),
            ),
          ),
        ),
      ],
    ),
  );
}
