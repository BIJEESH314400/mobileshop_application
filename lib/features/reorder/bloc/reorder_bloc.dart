import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/constants/shop_constants.dart';
import '../../../core/models/product.dart';
import '../../../core/models/sale.dart';
import '../../../core/repositories/product_repository.dart';
import '../../../core/repositories/sale_repository.dart';
import 'reorder_event.dart';
import 'reorder_state.dart';

/// Powers both the Dashboard's "Low Stock" card (count + a one-line
/// preview of the most urgent item) and the full Reorder Suggestions
/// screen it opens into -- one Bloc, two concurrent live streams
/// (products + sales), same two-concurrent-subscriptions-in-one-Bloc
/// shape CustomersBloc already uses for its own order-count math. All
/// the actual "what's running low, how fast, how much to reorder"
/// logic lives in ReorderState.suggestions (a computed getter), not
/// here -- same "raw data in the Bloc, math in the State" convention
/// Reports/SalesState/CustomersState already follow.
class ReorderBloc extends Bloc<ReorderEvent, ReorderState> {
  final ProductRepository _productRepository;
  final SaleRepository _saleRepository;

  ReorderBloc({
    ProductRepository? productRepository,
    SaleRepository? saleRepository,
  })  : _productRepository = productRepository ?? ProductRepository(),
        _saleRepository = saleRepository ?? SaleRepository(),
        super(const ReorderState()) {
    on<ReorderSubscriptionRequested>(_onSubscriptionRequested);
    on<ReorderSalesSubscriptionRequested>(_onSalesSubscriptionRequested);
  }

  Future<void> _onSubscriptionRequested(
    ReorderSubscriptionRequested event,
    Emitter<ReorderState> emit,
  ) async {
    emit(state.copyWith(isLoading: true, clearError: true));
    await emit.forEach<List<Product>>(
      _productRepository.watchProducts(shopId: currentShopId),
      onData: (products) => state.copyWith(isLoading: false, products: products, clearError: true),
      onError: (error, stackTrace) => state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load products. Please check your connection and try again.',
      ),
    );
  }

  // Concurrent with the subscription above -- only used to compute
  // sell-through velocity per product (see ReorderState.suggestions).
  // A failed load here is swallowed rather than blocking the product
  // list: suggestions just fall back to the plain stock-count rule for
  // every product instead of the whole feature breaking.
  Future<void> _onSalesSubscriptionRequested(
    ReorderSalesSubscriptionRequested event,
    Emitter<ReorderState> emit,
  ) async {
    await emit.forEach<List<Sale>>(
      _saleRepository.watchSales(shopId: currentShopId),
      onData: (sales) => state.copyWith(sales: sales),
      onError: (error, stackTrace) => state,
    );
  }
}
