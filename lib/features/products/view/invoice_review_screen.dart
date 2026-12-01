import 'package:flutter/material.dart';

import '../../../core/constants/shop_constants.dart';
import '../../../core/models/product.dart';
import '../../../core/repositories/product_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/invoice_parser.dart';

/// The editable review step of the Invoice-scan AI feature
/// (2026-12-01) -- every line `parseInvoiceText` pulled out of the
/// scanned photo lands here first, matched against this shop's real
/// products on a best-effort basis, fully editable, and nothing is
/// written to Firestore until "Confirm & Update Stock" is tapped. A
/// wrong guess here (wrong match, wrong quantity, a line that isn't
/// really an item) just needs one edit or a tap to remove it -- never
/// a silent bad write, per the scope agreed before building this.
class InvoiceReviewScreen extends StatefulWidget {
  final List<ParsedInvoiceLine> lines;

  const InvoiceReviewScreen({super.key, required this.lines});

  @override
  State<InvoiceReviewScreen> createState() => _InvoiceReviewScreenState();
}

class _InvoiceRow {
  final TextEditingController nameController;
  final TextEditingController qtyController;
  final TextEditingController priceController;
  Product? matchedProduct;

  _InvoiceRow({
    required String name,
    required int qty,
    this.matchedProduct,
  })  : nameController = TextEditingController(text: name),
        qtyController = TextEditingController(text: '$qty'),
        priceController = TextEditingController();

  int get qty => int.tryParse(qtyController.text.trim()) ?? 0;
  String get name => nameController.text.trim();

  void dispose() {
    nameController.dispose();
    qtyController.dispose();
    priceController.dispose();
  }
}

class _InvoiceReviewScreenState extends State<InvoiceReviewScreen> {
  bool _loadingProducts = true;
  bool _saving = false;
  List<Product> _catalog = [];
  late List<_InvoiceRow> _rows;

  @override
  void initState() {
    super.initState();
    _rows = widget.lines.map((l) => _InvoiceRow(name: l.name, qty: l.qty)).toList();
    _loadCatalogAndMatch();
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _loadCatalogAndMatch() async {
    try {
      final products = await ProductRepository().watchProducts(shopId: currentShopId).first;
      if (!mounted) return;
      setState(() {
        _catalog = products;
        for (final row in _rows) {
          row.matchedProduct = _bestMatch(row.name, products);
        }
        _loadingProducts = false;
      });
    } catch (error, stackTrace) {
      AppLogger.error('InvoiceReviewScreen._loadCatalogAndMatch', error, stackTrace);
      if (!mounted) return;
      // Fail open into "everything is a new product" rather than
      // blocking the review screen entirely -- the owner can still
      // match things by hand once the catalog loads, or just proceed
      // (every line would then be created as a new product, which is
      // a safe, reversible-via-edit outcome, not a dangerous one).
      setState(() => _loadingProducts = false);
    }
  }

  /// Best-effort guess at which existing product a scanned line
  /// refers to -- never authoritative, always shown as an editable,
  /// changeable suggestion. Exact name match scores highest, then
  /// substring containment either direction, then a plain word-overlap
  /// count; anything scoring too low is left unmatched (-> "new
  /// product") rather than risking a confident-looking wrong guess.
  Product? _bestMatch(String parsedName, List<Product> products) {
    final needle = parsedName.toLowerCase().trim();
    if (needle.isEmpty) return null;
    Product? best;
    var bestScore = 0;

    for (final product in products) {
      final hay = product.name.toLowerCase().trim();
      if (hay.isEmpty) continue;
      int score;
      if (hay == needle) {
        score = 100;
      } else if (hay.contains(needle) || needle.contains(hay)) {
        score = 10 + (hay.length < needle.length ? hay.length : needle.length);
      } else {
        final hayWords = hay.split(RegExp(r'\s+')).toSet();
        final needleWords = needle.split(RegExp(r'\s+')).toSet();
        score = hayWords.intersection(needleWords).length * 3;
      }
      if (score > bestScore) {
        bestScore = score;
        best = product;
      }
    }

    return bestScore >= 3 ? best : null;
  }

  Future<void> _changeMatch(_InvoiceRow row) async {
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ProductMatchSheet(products: _catalog),
    );
    if (picked == null) return;
    setState(() {
      // A plain `null` is returned by "Make it a new product" -- a
      // separate "nothing picked" case (closing the sheet) never
      // reaches here at all, since that resolves the future with the
      // sheet's own outer `null` before this line runs.
      row.matchedProduct = picked == _unmatchSentinel ? null : picked as Product;
    });
  }

  void _removeRow(_InvoiceRow row) {
    setState(() {
      _rows.remove(row);
      row.dispose();
    });
  }

  Future<void> _confirm() async {
    final liveRows = _rows.where((r) => r.name.isNotEmpty && r.qty > 0).toList();
    if (liveRows.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Nothing to confirm -- every row is empty or removed.')));
      return;
    }

    setState(() => _saving = true);
    final repository = ProductRepository();
    var updated = 0;
    var created = 0;
    final failed = <String>[];

    for (final row in liveRows) {
      try {
        if (row.matchedProduct != null) {
          await repository.incrementStock(row.matchedProduct!.id, row.qty);
          updated++;
        } else {
          final price = double.tryParse(row.priceController.text.trim()) ?? 0;
          await repository.addProduct(Product(
            id: '',
            name: row.name,
            category: '',
            brand: '',
            price: price,
            stockQty: row.qty,
            sku: '',
            condition: 'New',
            description: '',
            shopId: currentShopId,
          ));
          created++;
        }
      } catch (error, stackTrace) {
        AppLogger.error('InvoiceReviewScreen._confirm', error, stackTrace);
        failed.add(row.name);
      }
    }

    if (!mounted) return;

    // Capture the messenger BEFORE popping -- the same
    // ScaffoldMessenger-then-pop ordering this app's crash fix
    // (2026-11-13) established everywhere else a save closes its own
    // screen right after showing a result.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context)
      ..pop()
      ..pop();

    final parts = <String>[];
    if (updated > 0) parts.add('$updated restocked');
    if (created > 0) parts.add('$created new product${created == 1 ? '' : 's'} added');
    if (failed.isNotEmpty) parts.add('${failed.length} failed');
    final summary = parts.isEmpty ? 'Nothing was saved.' : parts.join(', ');

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(summary)));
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
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: p.textPrimary),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'Review Scanned Items',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            if (_loadingProducts)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(
                child: _rows.isEmpty
                    ? Center(
                        child: Text('All rows removed.', style: TextStyle(color: p.textSecondary)),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                        itemCount: _rows.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) => _RowCard(
                          palette: p,
                          row: _rows[index],
                          onChangeMatch: () => _changeMatch(_rows[index]),
                          onRemove: () => _removeRow(_rows[index]),
                        ),
                      ),
              ),
            if (!_loadingProducts)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: (_saving || _rows.isEmpty) ? null : _confirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                          )
                        : Text('Confirm & Update Stock (${_rows.length})'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RowCard extends StatelessWidget {
  final AppPalette palette;
  final _InvoiceRow row;
  final VoidCallback onChangeMatch;
  final VoidCallback onRemove;

  const _RowCard({
    required this.palette,
    required this.row,
    required this.onChangeMatch,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final matched = row.matchedProduct;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: row.nameController,
                  style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(isDense: true, border: InputBorder.none, hintText: 'Item name'),
                ),
              ),
              GestureDetector(
                onTap: onRemove,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close_rounded, size: 18, color: AppColors.danger),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('QTY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textSecondary)),
              const SizedBox(width: 8),
              Container(
                width: 56,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: AppColors.iconTint, borderRadius: BorderRadius.circular(8)),
                child: TextField(
                  controller: row.qtyController,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.accent, fontSize: 14, fontWeight: FontWeight.w700),
                  decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(height: 1, color: p.divider),
          const SizedBox(height: 10),
          if (matched != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                      children: [
                        const TextSpan(text: 'Add to existing: '),
                        TextSpan(
                          text: matched.name,
                          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent),
                        ),
                        TextSpan(text: ' (${matched.stockQty} in stock now)'),
                      ],
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: onChangeMatch,
                  child: Text('Change', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.accent)),
                ),
              ],
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Will create as a new product',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                ),
                GestureDetector(
                  onTap: onChangeMatch,
                  child: Text('Match existing', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.accent)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: p.inputFill, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
              child: TextField(
                controller: row.priceController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Sale price (optional -- set later in Edit Product)',
                  hintStyle: TextStyle(color: p.textSecondary, fontSize: 12),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Returned by _ProductMatchSheet to mean "make this a new product",
/// distinct from a plain `null` (which means the sheet was dismissed
/// with no change at all) -- same "don't conflate no-change with an
/// explicit clear" reasoning DateRangeFilterResult/CustomerPickerResult
/// already use elsewhere in this app.
const Object _unmatchSentinel = Object();

class _ProductMatchSheet extends StatefulWidget {
  final List<Product> products;

  const _ProductMatchSheet({required this.products});

  @override
  State<_ProductMatchSheet> createState() => _ProductMatchSheetState();
}

class _ProductMatchSheetState extends State<_ProductMatchSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final filtered = _query.isEmpty
        ? widget.products
        : widget.products.where((prod) => prod.name.toLowerCase().contains(_query.toLowerCase())).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: p.border, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Text('Match to a product', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.textPrimary)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(color: p.inputFill, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, size: 17, color: p.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          onChanged: (v) => setState(() => _query = v),
                          style: TextStyle(color: p.textPrimary, fontSize: 13.5),
                          decoration: InputDecoration(isDense: true, border: InputBorder.none, hintText: 'Search products', hintStyle: TextStyle(color: p.textSecondary, fontSize: 13.5)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.add_circle_outline_rounded, color: AppColors.accent),
                      title: const Text('Make it a new product', style: TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () => Navigator.of(context).pop(_unmatchSentinel),
                    ),
                    const Divider(height: 1),
                    for (final prod in filtered)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(prod.name, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                        subtitle: Text('${prod.stockQty} in stock', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                        onTap: () => Navigator.of(context).pop(prod),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
