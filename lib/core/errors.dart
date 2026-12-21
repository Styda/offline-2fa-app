class VaultFormatException implements Exception {
  VaultFormatException([this.message = 'Vault format is invalid']);

  final String message;

  @override
  String toString() => message;
}

class VaultUnlockException implements Exception {
  VaultUnlockException([this.message = 'Unable to unlock the vault']);

  final String message;

  @override
  String toString() => message;
}

class VaultPasswordRequiredException implements Exception {
  VaultPasswordRequiredException([this.message = 'Master password is required']);

  final String message;

  @override
  String toString() => message;
}
