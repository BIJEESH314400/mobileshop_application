/// Mobile-style infinite scroll (2026-12-01) -- replaces an earlier
/// "Prev/Next page button" pagination design the user didn't like
/// ("that design web design... very bore"). On a phone, revealing
/// more items as you scroll down is the native pattern every feed or
/// chat history already uses -- a page-flip button is a web habit,
/// not a mobile one. Swiping up now reveals 5 more items at a time.
///
/// Still entirely client-side, same reasoning as the page-button
/// version it replaces: every list in this app is a live Firestore
/// `.snapshots()` stream, and every screen's existing search/category/
/// date filters search the *whole* loaded list, not one window of it.
/// `visibleItems()` just reveals more of the already-loaded list as
/// the user nears the bottom -- nothing is re-fetched from Firestore,
/// and live updates / search / filtering all keep working exactly as
/// they did before any of this pagination work.
///
/// Usage, repeated identically in every list screen (Products,
/// Customers, Sales History, Service Jobs, Staff Management, Product
/// Requests, Reorder Suggestions):
///
///   final ScrollController _scrollController = ScrollController();
///   int _visibleCount = 5;
///   int _lastTotal = 0; // bookkeeping only, set during build
///
///   @override
///   void initState() {
///     super.initState();
///     _scrollController.addListener(_onScroll);
///   }
///
///   void _onScroll() {
///     if (_visibleCount >= _lastTotal) return;
///     final pos = _scrollController.position;
///     if (pos.pixels < pos.maxScrollExtent - 300) return;
///     setState(() => _visibleCount += 5);
///   }
///
///   // in build, right before slicing the list for display:
///   _lastTotal = items.length;
///   final paged = visibleItems(items, _visibleCount);
///   // ...and attach `controller: _scrollController` to that screen's
///   // ListView.
library pagination_footer;

/// The first [count] items of [items] -- or all of them once [count]
/// has grown past the list's real length (never throws either way).
List<T> visibleItems<T>(List<T> items, int count) {
  if (count >= items.length) return items;
  return items.take(count).toList();
}
