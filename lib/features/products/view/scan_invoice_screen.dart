import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/invoice_parser.dart';
import 'invoice_review_screen.dart';

/// "Scan Invoice" -- the Invoice/bill-scan AI feature (2026-12-01).
/// Entry point: a camera-icon button in the Products screen header.
///
/// Snaps (or picks) a photo of a supplier invoice/bill, runs it
/// through Google ML Kit's on-device text recognizer (free, no
/// per-scan cost, works fully offline once the recognizer's model is
/// on the phone -- the very first use on a device may need a brief
/// internet connection for Google Play Services to fetch that model;
/// every scan after that runs with no network at all), then hands the
/// raw recognized text to `parseInvoiceText` (see invoice_parser.dart)
/// and pushes InvoiceReviewScreen with whatever candidate lines that
/// produced. Nothing is ever written to Firestore from this screen --
/// that only happens once the owner reviews/edits/confirms on the
/// next screen.
class ScanInvoiceScreen extends StatefulWidget {
  const ScanInvoiceScreen({super.key});

  @override
  State<ScanInvoiceScreen> createState() => _ScanInvoiceScreenState();
}

class _ScanInvoiceScreenState extends State<ScanInvoiceScreen> {
  bool _working = false;
  String? _lastNote;

  Future<void> _pick(ImageSource source) async {
    setState(() {
      _working = true;
      _lastNote = null;
    });

    try {
      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(source: source, imageQuality: 92);
      if (file == null) {
        setState(() => _working = false);
        return;
      }

      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final RecognizedText recognized;
      try {
        recognized = await recognizer.processImage(InputImage.fromFilePath(file.path));
      } finally {
        await recognizer.close();
      }

      AppLogger.info('ScanInvoiceScreen._pick', 'OCR raw text (${recognized.text.length} chars):\n${recognized.text}');

      final lines = parseInvoiceText(recognized.text);

      if (!mounted) return;
      setState(() => _working = false);

      if (lines.isEmpty) {
        setState(() => _lastNote =
            "Couldn't find any item lines in that photo. Try a clearer, flatter photo, or add products manually.");
        return;
      }

      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => InvoiceReviewScreen(lines: lines)),
      );
    } catch (error, stackTrace) {
      AppLogger.error('ScanInvoiceScreen._pick', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _working = false;
        _lastNote = "Couldn't read that image. Please try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: p.textPrimary),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Scan Invoice',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Expanded(
                child: Center(
                  child: _working
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            Text('Reading invoice...', style: TextStyle(color: p.textSecondary)),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 88,
                              height: 88,
                              decoration: BoxDecoration(color: AppColors.iconTint, shape: BoxShape.circle),
                              child: Icon(Icons.document_scanner_rounded, size: 40, color: AppColors.accent),
                            ),
                            const SizedBox(height: 20),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Text(
                                'Snap a photo of a supplier invoice or bill. I’ll try to read the item names and '
                                'quantities -- you get to check and edit everything before anything is saved.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13.5, color: p.textSecondary, height: 1.4),
                              ),
                            ),
                            if (_lastNote != null) ...[
                              const SizedBox(height: 16),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 24),
                                child: Text(
                                  _lastNote!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12.5, color: AppColors.danger, height: 1.4),
                                ),
                              ),
                            ],
                            const SizedBox(height: 28),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: () => _pick(ImageSource.camera),
                                icon: const Icon(Icons.camera_alt_rounded),
                                label: const Text('Take Photo'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.accent,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => _pick(ImageSource.gallery),
                                icon: Icon(Icons.photo_library_outlined, color: p.textPrimary),
                                label: Text('Choose from Gallery', style: TextStyle(color: p.textPrimary)),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: p.border),
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
