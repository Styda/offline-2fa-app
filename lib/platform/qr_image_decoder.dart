import 'dart:io';
import 'dart:typed_data';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';

class QrImageDecoder {
  const QrImageDecoder();

  Future<String?> decode(Uint8List bytes, {String? existingPath}) async {
    String? tempPath;
    final String path;
    if (existingPath != null && File(existingPath).existsSync()) {
      path = existingPath;
    } else {
      final directory = await getTemporaryDirectory();
      tempPath =
          '${directory.path}/qr_import_${DateTime.now().microsecondsSinceEpoch}.png';
      await File(tempPath).writeAsBytes(bytes, flush: true);
      path = tempPath;
    }

    final controller = MobileScannerController(
      autoStart: false,
      formats: const [BarcodeFormat.qrCode],
    );
    try {
      final capture = await controller.analyzeImage(
        path,
        formats: const [BarcodeFormat.qrCode],
      );
      if (capture == null) {
        return null;
      }
      for (final barcode in capture.barcodes) {
        final value = barcode.rawValue;
        if (value != null && value.trim().isNotEmpty) {
          return value;
        }
      }
      return null;
    } finally {
      try {
        await controller.dispose();
      } catch (_) {
        // Ignore disposal errors.
      }
      if (tempPath != null) {
        try {
          final file = File(tempPath);
          if (file.existsSync()) {
            await file.delete();
          }
        } catch (_) {
          // Ignore cleanup errors.
        }
      }
    }
  }
}
