import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'errors.dart';

typedef _Argon2idHashRawNative = Int32 Function(
  Uint32 tCost,
  Uint32 mCost,
  Uint32 parallelism,
  Pointer<Uint8> pwd,
  UintPtr pwdLen,
  Pointer<Uint8> salt,
  UintPtr saltLen,
  Pointer<Uint8> hash,
  UintPtr hashLen,
);

typedef _Argon2idHashRawDart = int Function(
  int tCost,
  int mCost,
  int parallelism,
  Pointer<Uint8> pwd,
  int pwdLen,
  Pointer<Uint8> salt,
  int saltLen,
  Pointer<Uint8> hash,
  int hashLen,
);

/// Binds to the native C reference implementation of Argon2 (phc-winner-argon2)
/// so derived keys stay byte-for-byte compatible with the Windows app.
class Argon2Native {
  static DynamicLibrary? _library;
  static _Argon2idHashRawDart? _hashRaw;

  static _Argon2idHashRawDart _function() {
    if (_hashRaw != null) {
      return _hashRaw!;
    }
    final library = _openLibrary();
    _hashRaw = library.lookupFunction<_Argon2idHashRawNative, _Argon2idHashRawDart>(
      'argon2id_hash_raw',
    );
    return _hashRaw!;
  }

  static DynamicLibrary _openLibrary() {
    if (_library != null) {
      return _library!;
    }

    if (Platform.isAndroid) {
      _library = DynamicLibrary.open('libargon2.so');
      return _library!;
    }
    if (Platform.isWindows) {
      final override = Platform.environment['ARGON2_LIBRARY_PATH'];
      if (override != null && override.isNotEmpty) {
        _library = DynamicLibrary.open(override);
        return _library!;
      }
      for (final candidate in const [
        'native/windows/argon2.dll',
        'native/windows/x64/argon2.dll',
      ]) {
        final file = File(candidate);
        if (file.existsSync()) {
          _library = DynamicLibrary.open(file.absolute.path);
          return _library!;
        }
      }
      _library = DynamicLibrary.open('argon2.dll');
      return _library!;
    }
    if (Platform.isMacOS) {
      _library = DynamicLibrary.open('libargon2.dylib');
      return _library!;
    }
    _library = DynamicLibrary.open('libargon2.so');
    return _library!;
  }

  static Uint8List deriveKey({
    required Uint8List passwordMaterial,
    required Uint8List salt,
    required int memorySizeKb,
    required int iterations,
    required int parallelism,
    int outputLength = 32,
  }) {
    final hashRaw = _function();
    final pwdLength = passwordMaterial.isEmpty ? 1 : passwordMaterial.length;
    final pwdPointer = calloc<Uint8>(pwdLength);
    final saltPointer = calloc<Uint8>(salt.isEmpty ? 1 : salt.length);
    final hashPointer = calloc<Uint8>(outputLength);

    try {
      for (var i = 0; i < passwordMaterial.length; i++) {
        pwdPointer[i] = passwordMaterial[i];
      }
      for (var i = 0; i < salt.length; i++) {
        saltPointer[i] = salt[i];
      }

      final result = hashRaw(
        iterations,
        memorySizeKb,
        parallelism,
        pwdPointer,
        passwordMaterial.length,
        saltPointer,
        salt.length,
        hashPointer,
        outputLength,
      );
      if (result != 0) {
        throw VaultFormatException('Argon2 key derivation failed ($result)');
      }

      final output = Uint8List(outputLength);
      for (var i = 0; i < outputLength; i++) {
        output[i] = hashPointer[i];
      }
      return output;
    } finally {
      pwdPointer.asTypedList(pwdLength).fillRange(0, pwdLength, 0);
      calloc.free(pwdPointer);
      calloc.free(saltPointer);
      hashPointer.asTypedList(outputLength).fillRange(0, outputLength, 0);
      calloc.free(hashPointer);
    }
  }
}
