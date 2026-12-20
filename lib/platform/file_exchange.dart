import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class PickedFileData {
  PickedFileData({required this.name, required this.bytes, this.path});

  final String name;
  final Uint8List bytes;
  final String? path;
}

abstract class FileExchange {
  Future<PickedFileData?> pickVaultFile();

  Future<PickedFileData?> pickImageFile();

  Future<bool> saveFile({required String fileName, required Uint8List bytes});
}

class FilePickerExchange implements FileExchange {
  @override
  Future<PickedFileData?> pickVaultFile() => _pick(type: FileType.any);

  @override
  Future<PickedFileData?> pickImageFile() => _pick(type: FileType.image);

  Future<PickedFileData?> _pick({required FileType type}) async {
    final file = await FilePicker.pickFile(type: type);
    if (file == null) {
      return null;
    }
    final bytes = await file.readAsBytes();
    return PickedFileData(name: file.name, bytes: bytes, path: file.path);
  }

  @override
  Future<bool> saveFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
    );
    return uri != null;
  }
}
