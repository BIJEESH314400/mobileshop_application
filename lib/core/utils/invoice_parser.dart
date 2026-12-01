/// Best-effort parsing of raw OCR text (from a scanned supplier
/// invoice/bill) into candidate stock lines -- added 2026-12-01 for
/// the "Invoice scan -> auto stock entry" AI feature.
///
/// This is deliberately a *rough first pass*, not an attempt at a real
/// invoice-parsing engine -- supplier bills vary wildly in layout (some
/// list "qty x name", some "name x qty", some a bare leading number,
/// some no quantity at all). Every line this produces is shown on an
/// editable review screen before anything is saved to Firestore (see
/// InvoiceReviewScreen) -- getting a line wrong here just means one
/// extra edit on that screen, never a silent bad write. Kept as a
/// plain, UI-free function so it's easy to reason about/adjust on its
/// own.
library invoice_parser;

/// One candidate line pulled out of a scanned invoice's raw text --
/// not yet matched to a real product, just "this looks like an item".
class ParsedInvoiceLine {
  final String name;
  final int qty;

  const ParsedInvoiceLine({required this.name, required this.qty});
}

/// Lines that are almost never an actual stock item on a supplier
/// bill -- totals, tax breakdowns, header/footer boilerplate. A raw
/// OCR line is skipped if it contains any of these words (case
/// insensitive), even if it would otherwise match one of the
/// qty/name patterns below.
const _skipWords = [
  'total',
  'subtotal',
  'sub total',
  'grand total',
  'gst',
  'cgst',
  'sgst',
  'igst',
  'tax',
  'invoice',
  'bill no',
  'bill number',
  'date',
  'amount',
  'balance',
  'discount',
  'due',
  'paid',
  'thank you',
  'thanks',
  'address',
  'phone',
  'mobile',
  'gstin',
  'customer',
  'signature',
  'terms',
  'delivery',
  'courier',
];

bool _looksLikeNonItem(String line) {
  final lower = line.toLowerCase();
  return _skipWords.any((word) => lower.contains(word));
}

/// A line made up of only digits/currency symbols/punctuation (e.g. a
/// bare price or a page number) has nothing an item name could be
/// pulled from.
bool _hasEnoughLetters(String text) {
  final letters = RegExp(r'[a-zA-Z]').allMatches(text).length;
  return letters >= 3;
}

final _qtyFirstPattern = RegExp(r'^(\d{1,4})\s*[xX×]\s*(.{3,})$');
final _qtyLastWithMarkerPattern = RegExp(r'^(.{3,}?)\s*[xX×]\s*(\d{1,4})$');
final _leadingBareNumberPattern = RegExp(r'^(\d{1,4})\s+([A-Za-z].{2,})$');

/// Parses raw multi-line OCR text into candidate invoice lines, newest
/// first-come order preserved (the order items appear on the invoice).
/// Never throws -- a line that matches nothing recognizable is either
/// skipped (no letters, or looks like a total/header line) or, if it's
/// plainly made of words, kept with qty defaulted to 1 so a genuine
/// item never silently disappears just because the invoice didn't
/// print a quantity for it.
List<ParsedInvoiceLine> parseInvoiceText(String rawText) {
  final results = <ParsedInvoiceLine>[];

  for (final rawLine in rawText.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (!_hasEnoughLetters(line)) continue;
    if (_looksLikeNonItem(line)) continue;

    String? name;
    int? qty;

    final qtyFirst = _qtyFirstPattern.firstMatch(line);
    if (qtyFirst != null) {
      qty = int.tryParse(qtyFirst.group(1)!);
      name = qtyFirst.group(2);
    }

    if (name == null) {
      final qtyLast = _qtyLastWithMarkerPattern.firstMatch(line);
      if (qtyLast != null) {
        name = qtyLast.group(1);
        qty = int.tryParse(qtyLast.group(2)!);
      }
    }

    if (name == null) {
      final leadingBare = _leadingBareNumberPattern.firstMatch(line);
      if (leadingBare != null) {
        qty = int.tryParse(leadingBare.group(1)!);
        name = leadingBare.group(2);
      }
    }

    // Nothing matched a qty pattern -- keep the whole line as the
    // item name with qty defaulted to 1, rather than dropping it.
    name ??= line;
    qty ??= 1;

    final cleanName = name.trim();
    if (cleanName.length < 3) continue;
    if (!_hasEnoughLetters(cleanName)) continue;
    if (qty <= 0 || qty > 9999) qty = 1;

    results.add(ParsedInvoiceLine(name: cleanName, qty: qty));
  }

  return results;
}
