import 'package:equatable/equatable.dart';

sealed class ReorderEvent extends Equatable {
  const ReorderEvent();

  @override
  List<Object?> get props => [];
}

/// Fired once (Dashboard, and again whenever Reorder Suggestions is
/// opened straight via its own BlocProvider) -- starts a live
/// subscription to this shop's products.
class ReorderSubscriptionRequested extends ReorderEvent {
  const ReorderSubscriptionRequested();
}

/// Fired alongside ReorderSubscriptionRequested -- a SEPARATE,
/// concurrent subscription to this shop's sales, used only to compute
/// each product's sell-through velocity (see ReorderState.suggestions).
/// Same two-concurrent-streams-in-one-Bloc shape CustomersBloc already
/// uses for its own order-count math.
class ReorderSalesSubscriptionRequested extends ReorderEvent {
  const ReorderSalesSubscriptionRequested();
}
