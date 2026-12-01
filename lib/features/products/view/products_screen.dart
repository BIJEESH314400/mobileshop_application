import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/models/product.dart';
import '../../../core/repositories/product_repository.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/widgets/app_bottom_nav.dart';
import '../../../core/widgets/exit_confirm_dialog.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/pagination_footer.dart';
import '../../../core/widgets/shimmer_loading.dart';
import 'add_product_screen.dart';
import 'barcode_labels_screen.dart';
import 'scan_invoice_screen.dart';
import '../bloc/products_bloc.dart';
import '../bloc/products_event.dart';
import '../bloc/products_state.dart';

/// A product with 5 or fewer left is flagged "Low Stock" rather than
/// waiting until it's completely out — gives the owner a heads-up to
/// reorder before a customer asks for something that's sold out.
const int _lowStockThreshold = 5;

final _priceFormat =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

/// Products — list and category pills come from Firestore via
/// ProductsBloc, live-updating whenever a product is added/changed
/// anywhere. Search box made real 2026-10-07 (matches name/SKU/brand,
/// same ProductsSearchChanged-into-State.filteredProducts shape as
/// Customers' own search), and combines with whichever category pill
/// is selected, same as before.
class ProductsScreen extends StatelessWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => ProductsBloc()..add(const ProductsSubscriptionRequested()),
      child: const _ProductsView(),
    );
  }
}

class _ProductsView extends StatefulWidget {
  const _ProductsView();

  @override
  State<_ProductsView> createState() => _ProductsViewState();
}

class _ProductsViewState extends State<_ProductsView> {
  // null = "All". Category pills are built from whatever categories
  // are actually present in the loaded products, so this list grows
  // on its own as new categories get used — no separate config needed.
  String? _selectedCategory;
  final _searchController = TextEditingController();

  // Multi-select mark-and-delete (2026-12-01) -- empty set means
  // "not in selection mode" at all (the normal list, tap opens Edit
  // Product). Long-pressing any product card adds its id here and
  // switches the whole screen into selection mode; a plain tap on any
  // card after that toggles its own selection instead of opening it.
  // This is additive to the existing one-at-a-time swipe-to-delete
  // (2026-10-14) -- that stays exactly as it was for a quick single
  // delete; this is for marking several at once.
  final Set<String> _selectedIds = {};
  bool get _inSelectionMode => _selectedIds.isNotEmpty;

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

  void _toggleSelected(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _clearSelection() => setState(_selectedIds.clear);

  Future<void> _confirmAndBulkDelete(BuildContext context) async {
    final count = _selectedIds.length;
    if (count == 0) return;

    final confirmed = await ConfirmDeleteDialog.show(
      context,
      title: count == 1 ? 'Delete this product permanently?' : 'Delete $count products permanently?',
      message: "This can't be undone. ${count == 1 ? 'It' : 'They'} will be removed from your product list for good.",
      confirmLabel: count == 1 ? 'Yes, Delete Product' : 'Yes, Delete $count Products',
      cancelLabel: count == 1 ? 'Keep Product' : 'Keep Products',
    );
    if (!confirmed) return;

    final ids = _selectedIds.toList();
    final repository = ProductRepository();
    var deleted = 0;
    final failed = <String>[];
    for (final id in ids) {
      try {
        await repository.deleteProduct(id);
        deleted++;
      } catch (e) {
        failed.add(id);
      }
    }

    if (!mounted) return;
    setState(_selectedIds.clear);

    final summary = failed.isEmpty
        ? '$deleted product${deleted == 1 ? '' : 's'} deleted'
        : '$deleted deleted, ${failed.length} failed';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(summary)));
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);

    // Products is a navigation root reached via AppBottomNav's
    // pushReplacement -- nothing left in the stack to pop back to.
    // Added 2026-10-28, same reasoning/wiring as DashboardScreen.
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        final shouldExit = await ExitConfirmDialog.show(context);
        if (shouldExit == true) {
          SystemNavigator.pop();
        }
      },
      child: BlocBuilder<ProductsBloc, ProductsState>(
      builder: (context, state) {
        // Categories pills still come from the full unfiltered list --
        // searching shouldn't make a pill disappear out from under the
        // owner mid-type.
        final categories = state.products
            .map((product) => product.category)
            .toSet()
            .toList()
          ..sort();
        final searched = state.filteredProducts;
        final products = _selectedCategory == null
            ? searched
            : searched
                .where((product) => product.category == _selectedCategory)
                .toList();

        return Scaffold(
          backgroundColor: p.background,
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _inSelectionMode
                              ? _SelectionHeader(
                                  palette: p,
                                  count: _selectedIds.length,
                                  onCancel: _clearSelection,
                                  onDeleteSelected: () => _confirmAndBulkDelete(context),
                                )
                              : Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Products',
                                  style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary),
                                ),
                              ),
                              GestureDetector(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const BarcodeLabelsScreen()),
                                ),
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: p.card,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Icon(Icons.qr_code_2_rounded,
                                      size: 18, color: p.textPrimary),
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () => _comingSoon(context, 'Filters'),
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: p.card,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Icon(Icons.filter_list_rounded,
                                      size: 18, color: p.textPrimary),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // "Scan Invoice" -- the Invoice/bill-scan AI
                              // feature (2026-12-01): snap a supplier
                              // invoice, on-device OCR reads the item
                              // lines, then an editable review screen
                              // before anything touches stock. See
                              // scan_invoice_screen.dart.
                              GestureDetector(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const ScanInvoiceScreen()),
                                ),
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: p.card,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Icon(Icons.document_scanner_outlined,
                                      size: 18, color: p.textPrimary),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Container(
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: p.card,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.border),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.search_rounded,
                                    size: 18, color: p.textSecondary),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: TextField(
                                    controller: _searchController,
                                    onChanged: (value) => context
                                        .read<ProductsBloc>()
                                        .add(ProductsSearchChanged(value)),
                                    style: TextStyle(
                                        color: p.textPrimary, fontSize: 13.5),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      border: InputBorder.none,
                                      hintText: 'Search products, SKU or brand',
                                      hintStyle: TextStyle(
                                          color: p.textSecondary,
                                          fontSize: 13.5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (categories.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            SizedBox(
                              height: 34,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.only(right: 20),
                                children: [
                                  _FilterPill(
                                    palette: p,
                                    label: 'All',
                                    selected: _selectedCategory == null,
                                    onTap: () => setState(
                                        () => _selectedCategory = null),
                                  ),
                                  for (final category in categories) ...[
                                    const SizedBox(width: 6),
                                    _FilterPill(
                                      palette: p,
                                      label: category,
                                      selected: _selectedCategory == category,
                                      onTap: () => setState(
                                          () => _selectedCategory = category),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Expanded(child: _buildBody(context, p, state, products)),
                  ],
                ),
                // Hidden while marking products for bulk delete --
                // tapping + to add a new product mid-selection would be
                // a confusing second thing to do at the same time.
                if (!_inSelectionMode)
                  Positioned(
                    right: 20,
                    bottom: 20,
                    child: GestureDetector(
                      onTap: () =>
                          Navigator.pushNamed(context, AppRoutes.addProduct),
                      child: Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: AppColors.accent,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                                color: AppColors.accent.withOpacity(0.35),
                                blurRadius: 20,
                                offset: const Offset(0, 8)),
                          ],
                        ),
                        child: const Icon(Icons.add_rounded,
                            color: Colors.white, size: 24),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          bottomNavigationBar: const AppBottomNav(current: AppTab.products),
        );
      },
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppPalette p, ProductsState state,
      List<Product> products) {
    if (state.isLoading && state.products.isEmpty) {
      return const ShimmerListSkeleton(padding: EdgeInsets.fromLTRB(20, 6, 20, 100));
    }

    if (state.errorMessage != null && state.products.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(state.errorMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary, fontSize: 14)),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => context
                    .read<ProductsBloc>()
                    .add(const ProductsSubscriptionRequested()),
                child: Text('Retry',
                    style: TextStyle(
                        color: AppColors.accent, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      );
    }

    if (products.isEmpty) {
      String message;
      if (state.products.isEmpty) {
        message = 'No products yet — tap + to add one';
      } else if (state.searchQuery.trim().isNotEmpty) {
        message = 'No match for "${state.searchQuery.trim()}"';
      } else {
        message = 'No products in this category';
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 14),
          ),
        ),
      );
    }

    _lastTotal = products.length;
    final paged = visibleItems(products, _visibleCount);
    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 100),
      itemCount: paged.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final product = paged[i];
        return _ProductCard(
          palette: p,
          product: product,
          selectionMode: _inSelectionMode,
          isSelected: _selectedIds.contains(product.id),
          onLongPress: () => setState(() => _selectedIds.add(product.id)),
          onToggleSelected: () => _toggleSelected(product.id),
        );
      },
    );
  }
}

void _comingSoon(BuildContext context, String label) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('$label — coming soon')),
  );
}

/// Replaces the normal "Products" title row while one or more product
/// cards are marked for deletion (see _ProductsViewState._selectedIds).
/// X cancels out of selection mode entirely; the trash icon is the
/// only way out that actually deletes anything, and only after the
/// same ConfirmDeleteDialog every other delete in this app already
/// shows.
class _SelectionHeader extends StatelessWidget {
  final AppPalette palette;
  final int count;
  final VoidCallback onCancel;
  final VoidCallback onDeleteSelected;

  const _SelectionHeader({
    required this.palette,
    required this.count,
    required this.onCancel,
    required this.onDeleteSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        GestureDetector(
          onTap: onCancel,
          child: Icon(Icons.close_rounded, size: 22, color: palette.textPrimary),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            '$count selected',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: palette.textPrimary),
          ),
        ),
        GestureDetector(
          onTap: count == 0 ? null : onDeleteSelected,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.dangerBg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
          ),
        ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  final AppPalette palette;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        onTap();
        // Scroll the tapped pill fully into view -- previously a pill
        // sitting at the scrolled-away edge (e.g. the last category)
        // stayed partially cut off even after being selected, so the
        // selection itself gave no feedback unless the user also
        // scrolled manually. Scheduled for the next frame so this runs
        // after onTap()'s setState has rebuilt the row.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            Scrollable.ensureVisible(context,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut);
          }
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.accent : palette.card,
          borderRadius: BorderRadius.circular(999),
          border:
              Border.all(color: selected ? AppColors.accent : palette.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : palette.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _StockStyle {
  final Color bg;
  final Color fg;
  final String label;

  const _StockStyle(this.bg, this.fg, this.label);
}

class _ProductCard extends StatelessWidget {
  final AppPalette palette;
  final Product product;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback onLongPress;
  final VoidCallback onToggleSelected;

  const _ProductCard({
    required this.palette,
    required this.product,
    required this.selectionMode,
    required this.isSelected,
    required this.onLongPress,
    required this.onToggleSelected,
  });

  _StockStyle get _stockStyle {
    if (product.stockQty <= 0) {
      return const _StockStyle(
          AppColors.dangerBg, AppColors.danger, 'Out of Stock');
    }
    if (product.stockQty <= _lowStockThreshold) {
      return const _StockStyle(
          AppColors.warningBg, AppColors.warningText, 'Low Stock');
    }
    return const _StockStyle(
        AppColors.successBg, AppColors.success, 'In Stock');
  }

  @override
  Widget build(BuildContext context) {
    final s = _stockStyle;
    final spec = [product.brand, product.condition]
        .where((part) => part.isNotEmpty)
        .join(' · ');

    final card = GestureDetector(
        onLongPress: selectionMode ? null : onLongPress,
        onTap: selectionMode
            ? onToggleSelected
            : () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => AddProductScreen(product: product)),
                ),
        child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: selectionMode && isSelected ? AppColors.accent : palette.border,
              width: selectionMode && isSelected ? 1.6 : 1),
        ),
        child: Row(
          children: [
            if (selectionMode) ...[
              _SelectionCheckbox(selected: isSelected, palette: palette),
              const SizedBox(width: 10),
            ],
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: AppColors.iconTint,
                borderRadius: BorderRadius.circular(13),
              ),
              // A single generic icon for every product — categories are
              // open-ended now (owner-managed via the picker), so there's
              // no fixed list to map onto specific icons.
              child: Icon(Icons.inventory_2_outlined,
                  size: 24, color: AppColors.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  if (spec.isNotEmpty) ...[
                    Text(
                      spec,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: palette.textSecondary),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    _priceFormat.format(product.price),
                    style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: palette.textPrimary),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                      color: s.bg, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    s.label,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: s.fg),
                  ),
                ),
                const SizedBox(height: 10),
                Icon(Icons.chevron_right_rounded,
                    size: 18, color: palette.textSecondary),
              ],
            ),
          ],
        ),
      ),
    );

    if (selectionMode) return card;

    return Dismissible(
      key: ValueKey(product.id),
      direction: DismissDirection.horizontal,
      background: const _SwipeDeleteBackground(alignment: Alignment.centerLeft),
      secondaryBackground: const _SwipeDeleteBackground(alignment: Alignment.centerRight),
      confirmDismiss: (_) => _confirmAndDeleteProduct(context, product),
      child: card,
    );
  }
}

/// Small bordered square, left of a product card, shown only while
/// _ProductsViewState's multi-select mark-and-delete mode is active
/// (see _SelectionHeader). Filled accent + a check mark once selected,
/// plain bordered box otherwise -- same visual language (accent fill
/// = selected) _FilterPill already uses for its own selected state.
class _SelectionCheckbox extends StatelessWidget {
  final bool selected;
  final AppPalette palette;

  const _SelectionCheckbox({required this.selected, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: selected ? AppColors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: selected ? AppColors.accent : palette.border, width: 1.6),
      ),
      child: selected ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
    );
  }
}

/// Shows the shared delete-confirmation sheet, then deletes the product
/// directly from Firestore (bypassing AddProductBloc, which the Edit
/// Product screen's own delete icon used to drive). The actual delete is
/// awaited *inside* confirmDismiss -- not deferred to onDismissed -- so
/// the Firestore-stream-backed list has already dropped the item by the
/// time Dismissible's exit animation finishes; doing it the other way
/// around throws "A dismissed Dismissible widget is still part of the
/// tree" once the stream rebuilds mid-animation.
Future<bool> _confirmAndDeleteProduct(BuildContext context, Product product) async {
  final confirmed = await ConfirmDeleteDialog.show(
    context,
    title: 'Delete this product permanently?',
    message: "This can't be undone. It will be removed from your product list for good.",
    confirmLabel: 'Yes, Delete Product',
    cancelLabel: 'Keep Product',
  );
  if (!confirmed) return false;

  try {
    await ProductRepository().deleteProduct(product.id);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Could not delete: $e')));
    }
    return false;
  }

  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Product deleted')));
  }
  return true;
}

/// Red "delete" reveal shown behind a product row while it's being
/// swiped, for both swipe directions (alignment picks which side the
/// icon sits on, matching the edge the user swiped from).
class _SwipeDeleteBackground extends StatelessWidget {
  final Alignment alignment;

  const _SwipeDeleteBackground({required this.alignment});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: alignment,
      decoration: BoxDecoration(
        color: AppColors.danger,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 26),
    );
  }
}
