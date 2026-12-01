import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import '../../../core/models/product.dart';
import '../../../core/models/sale.dart';

/// One computed row for the Reorder Suggestions screen -- never
/// stored in Firestore, built fresh every time ReorderState.suggestions
/// recomputes from the live products + sales streams.
class ReorderSuggestion extends Equatable {
  final Product product;

  /// Average units of this product sold per day, over the trailing
  /// [ReorderState.velocityWindowDays] -- null if nothing sold in that
  /// window (there's no sales-based way to estimate a runway then).
  final double? avgDailyUnits;

  /// Estimated days of stock left at the current sell-through rate --
  /// null whenever [avgDailyUnits] is null.
  final double? daysRemaining;

  /// How many units to reorder to cover [ReorderState.restockTargetDays]
  /// of expected sales -- null when there's no sales data to base a
  /// number on (shown as "review manually" instead of a number).
  final int? suggestedQty;

  const ReorderSuggestion({
    required this.product,
    required this.avgDailyUnits,
    required this.daysRemaining,
    required this.suggestedQty,
  });

  @override
  List<Object?> get props => [product, avgDailyUnits, daysRemaining, suggestedQty];
}

class ReorderState extends Equatable {
  /// How far back to look at sales history to estimate how fast a
  /// product is selling. 30 days -- long enough to smooth over a slow
  /// week, short enough that a product's sales pace from 6 months ago
  /// doesn't drown out how it's actually selling today.
  static const int velocityWindowDays = 30;

  /// A product is flagged once its estimated runway drops to this many
  /// days or fewer -- a week's notice to reorder before it actually
  /// runs out.
  static const int reorderWindowDays = 7;

  /// A reorder suggestion (when sales data exists to base one on) aims
  /// to cover this many days of expected sales, not just "back to 1".
  static const int restockTargetDays = 14;

  /// Same fixed cutoff the Dashboard's old static "Low Stock" card
  /// already used -- kept as the fallback rule for a product with NO
  /// recent sales (new arrival, or something that just hasn't sold
  /// lately) so it doesn't fall through the cracks just because there's
  /// no velocity to compute a runway from.
  static const int staticLowStockThreshold = 5;

  final bool isLoading;
  final List<Product> products;
  final List<Sale> sales;
  final String? errorMessage;

  const ReorderState({
    this.isLoading = true,
    this.products = const [],
    this.sales = const [],
    this.errorMessage,
  });

  /// Every product flagged as needing a reorder soon, most urgent
  /// first -- a velocity-based runway when there's recent sales data
  /// to compute one from, falling back to the old plain
  /// stockQty<=staticLowStockThreshold rule when there isn't (see each
  /// field's own doc comment on ReorderSuggestion).
  List<ReorderSuggestion> get suggestions {
    final cutoff = DateTime.now().subtract(const Duration(days: velocityWindowDays));
    final result = <ReorderSuggestion>[];

    for (final product in products) {
      var qtySoldInWindow = 0;
      for (final sale in sales) {
        final at = sale.createdAt;
        if (at == null || at.isBefore(cutoff)) continue;
        for (final item in sale.items) {
          if (item.productId == product.id) qtySoldInWindow += item.qty;
        }
      }

      final avgDailyUnits = qtySoldInWindow > 0 ? qtySoldInWindow / velocityWindowDays : null;
      final daysRemaining =
          avgDailyUnits != null && avgDailyUnits > 0 ? product.stockQty / avgDailyUnits : null;

      final flaggedByVelocity = daysRemaining != null && daysRemaining <= reorderWindowDays;
      final flaggedByFallback = avgDailyUnits == null && product.stockQty <= staticLowStockThreshold;
      if (!flaggedByVelocity && !flaggedByFallback) continue;

      int? suggestedQty;
      if (avgDailyUnits != null) {
        final rawQty = (avgDailyUnits * restockTargetDays).ceil() - product.stockQty;
        suggestedQty = math.max(1, rawQty);
      }

      result.add(ReorderSuggestion(
        product: product,
        avgDailyUnits: avgDailyUnits,
        daysRemaining: daysRemaining,
        suggestedQty: suggestedQty,
      ));
    }

    result.sort((a, b) {
      // Velocity-based (a real runway number) sorts ahead of fallback
      // (no sales data at all) -- a confirmed "3 days left" is more
      // actionable than a guess from stock count alone.
      if (a.daysRemaining != null && b.daysRemaining == null) return -1;
      if (a.daysRemaining == null && b.daysRemaining != null) return 1;
      if (a.daysRemaining != null && b.daysRemaining != null) {
        return a.daysRemaining!.compareTo(b.daysRemaining!);
      }
      return a.product.stockQty.compareTo(b.product.stockQty);
    });

    return result;
  }

  ReorderState copyWith({
    bool? isLoading,
    List<Product>? products,
    List<Sale>? sales,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ReorderState(
      isLoading: isLoading ?? this.isLoading,
      products: products ?? this.products,
      sales: sales ?? this.sales,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [isLoading, products, sales, errorMessage];
}
