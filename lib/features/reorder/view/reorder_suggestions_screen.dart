import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/widgets/pagination_footer.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../../products/view/add_product_screen.dart';
import '../bloc/reorder_bloc.dart';
import '../bloc/reorder_state.dart';

/// "Reorder Suggestions" -- the Smart Low-Stock Alert AI feature
/// (2026-12-01). Opened from the Dashboard's "Low Stock" stat card.
/// Reuses whichever ReorderBloc instance the caller already has
/// running (passed in via BlocProvider.value at the call site, same
/// pattern NotificationsScreen already uses for UnreadSummaryBloc) --
/// this screen is purely a presentation of ReorderState.suggestions,
/// no new data-fetching of its own.
class ReorderSuggestionsScreen extends StatefulWidget {
  const ReorderSuggestionsScreen({super.key});

  @override
  State<ReorderSuggestionsScreen> createState() => _ReorderSuggestionsScreenState();
}

class _ReorderSuggestionsScreenState extends State<ReorderSuggestionsScreen> {
  // Mobile-style infinite scroll (2026-12-01) -- starts at 5 items,
  // reveals 5 more each time the user scrolls near the bottom. See
  // core/widgets/pagination_footer.dart's doc comment for the pattern.
  final ScrollController _scrollController = ScrollController();
  int _visibleCount = 5;
  int _lastTotal = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (_visibleCount >= _lastTotal) return;
    final pos = _scrollController.position;
    if (pos.pixels < pos.maxScrollExtent - 300) return;
    setState(() => _visibleCount += 5);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: p.textPrimary),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Reorder Suggestions',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.textPrimary),
                  ),
                ],
              ),
            ),
            Expanded(
              child: BlocBuilder<ReorderBloc, ReorderState>(
                builder: (context, state) {
                  if (state.isLoading && state.products.isEmpty) {
                    return const ShimmerListSkeleton(padding: EdgeInsets.fromLTRB(20, 4, 20, 20));
                  }

                  final suggestions = state.suggestions;

                  if (suggestions.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inventory_2_outlined, size: 48, color: p.textSecondary),
                            const SizedBox(height: 14),
                            Text(
                              'No products running low right now',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Based on recent sales speed and current stock. Check back here any time.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: p.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  _lastTotal = suggestions.length;
                  final paged = visibleItems(suggestions, _visibleCount);
                  return ListView.separated(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    itemCount: paged.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) => _SuggestionCard(palette: p, suggestion: paged[index]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  final AppPalette palette;
  final ReorderSuggestion suggestion;

  const _SuggestionCard({required this.palette, required this.suggestion});

  @override
  Widget build(BuildContext context) {
    final product = suggestion.product;
    final days = suggestion.daysRemaining;
    // Red for genuinely urgent (3 days or fewer, or already out of
    // stock) -- amber for everything else that's still flagged, same
    // warningBg/warningText + dangerBg/danger badge-pair convention
    // every other status pill in this app already uses.
    final isCritical = product.stockQty <= 0 || (days != null && days <= 3);
    final badgeBg = isCritical ? AppColors.dangerBg : AppColors.warningBg;
    final badgeFg = isCritical ? AppColors.danger : AppColors.warningText;

    final String runwayText;
    if (days != null) {
      final rounded = days.round();
      runwayText = rounded <= 0 ? 'Out of stock' : '~$rounded day${rounded == 1 ? '' : 's'} left';
    } else {
      runwayText = 'No recent sales data';
    }

    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => AddProductScreen(product: product)),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(10)),
                  child: Icon(Icons.inventory_2_rounded, size: 18, color: badgeFg),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: palette.textPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${product.stockQty} in stock',
                        style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(20)),
                  child: Text(
                    runwayText,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: badgeFg),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(height: 1, color: palette.divider),
            const SizedBox(height: 10),
            Text(
              suggestion.suggestedQty != null
                  ? 'Suggested reorder: ~${suggestion.suggestedQty} units (covers ${ReorderState.restockTargetDays} days at current pace)'
                  : 'No recent sales to go on -- review manually and restock as needed',
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
