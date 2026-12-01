import 'package:flutter/material.dart';

/// Shared "swipe up for 5 more" infinite-scroll pagination -- added
/// 2026-12-01. Replaces an earlier Prev/Next page-button footer the
/// user felt looked like a website, not a phone app. Every long list
/// now starts by showing just 5 items and quietly reveals 5 more each
/// time the user scrolls near the bottom -- the normal mobile "load
/// more as you scroll" pattern (Instagram/Gmail-style), no page
/// number control, no extra tap.
///
/// Deliberately client-side, same reasoning as the page-button version
/// it replaced: it reveals more of the list each screen's Bloc already
/// streams live from Firestore -- it does not re-query Firestore page
/// by page -- so live updates and each screen's existing search/filter
/// behavior both keep working exactly as before; only how much of the
/// already-loaded list is shown changes.
///
/// Usage: `class _FooState extends State<Foo> with InfiniteScrollPaging<Foo> { ... }`
/// -- wire `controller: scrollController` into that screen's ListView,
/// and slice whatever filtered/sorted list it was about to render
/// through `pageItems(list)` before building item widgets from it. If
/// the screen overrides `initState`/`dispose` itself, it must still
/// call `super.initState()`/`super.dispose()` (nearly every screen
/// already does) so this mixin's own listener setup/teardown runs.
mixin InfiniteScrollPaging<T extends StatefulWidget> on State<T> {
  static const int pageSize = 5;

  final ScrollController scrollController = ScrollController();
  int _visibleCount = pageSize;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    scrollController.removeListener(_onScroll);
    scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300) {
      setState(() => _visibleCount += pageSize);
    }
  }

  /// Call this whenever the underlying filtered/sorted list changes in
  /// a way that should start the reveal over from the first 5 (a new
  /// search query, a different category/status tab) -- otherwise a
  /// stale, possibly-too-large reveal count from before the change
  /// just shows more of the new list than intended, which is harmless
  /// but inconsistent, so screens with their own filter controls call
  /// this from their filter-changed handler.
  void resetPaging() {
    if (_visibleCount != pageSize) setState(() => _visibleCount = pageSize);
  }

  /// Slices [items] down to however many are currently revealed.
  List<E> pageItems<E>(List<E> items) {
    if (_visibleCount >= items.length) return items;
    return items.sublist(0, _visibleCount);
  }
}
