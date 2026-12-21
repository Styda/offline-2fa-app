# 2FA 认证器 / 2FA Authenticator — Android

[简体中文](#简体中文) | [English](#english)

---

## 简体中文

使用 Flutter 构建的安卓离线 TOTP 认证器，完全兼容 Windows 版（[`offline-2fa-tool`](https://github.com/Styda/offline-2fa-tool)）的 `.2fav` 密钥库格式：密钥库与备份可在两个平台间双向迁移。

本仓库为独立工程，不与 Windows 版共享源码；它使用 Dart 重新实现 **Vault（密钥库）** 格式与 TOTP 规则，并将业务逻辑与平台适配层分离，以便将来扩展 macOS / Linux 客户端（见 `docs/adr/`）。

### 功能特性

- 创建 / 解锁 / 锁定 / 重置保存在应用私有目录中的主密码保护 **Vault（密钥库）**。
- **生物识别解锁（Biometric Unlock）**：使用指纹 / 面容解锁。密钥库文件始终保持密码保护模式；主密码由需要生物识别验证的 Android Keystore 密钥包装。开启后进入解锁页会**直接自动弹出**生物识别认证，无需先输入主密码或额外点击按钮；取消或失败时回退到主密码。
- 可打开 Windows 的 `quick-unlock-v1` 密钥库并保持兼容，同时提示升级为主密码保护；安卓端新建的密钥库始终为 `password` 模式。
- 条目管理：手动添加、编辑、删除、上移 / 下移排序、点击复制 **TOTP 验证码**（标记为敏感剪贴板内容，20 秒后若未变化则静默清空，不额外弹窗提醒）。
- 导入方式：手动添加、`otpauth://` URI、相机扫码、从相册导入二维码图片。
- 重复条目检测：发行方、账户名与密钥完全相同的 **Entry（条目）** 会被提示并跳过。
- 导出：单条导出为 `otpauth://` URI + 二维码；整库通过系统文件选择器（SAF）导出为受密码保护的 **Backup（备份）**；导入备份前会先自动创建 **Recovery Copy（恢复副本）**。
- 安全：`FLAG_SECURE`（禁止截屏/录屏，并在最近任务中隐藏内容），锁屏立即锁定，退到后台可配置锁定时间（立即 / 1 / 5 / 30 分钟，默认 5 分钟），前台 30 分钟无操作自动锁定。
- **无任何广告，不申请 `INTERNET` 权限，完全离线运行。**
- 支持简体中文与英文，默认跟随系统语言，也可在设置中手动切换。
- Material 3 卡片列表界面：卡片内展示发行方/账户、右侧等宽验证码与剩余秒数进度条；支持浅色 / 深色主题，默认跟随系统，可在设置中选择 跟随系统 / 浅色 / 深色。
- 应用名称：`2FA认证器`（中文）/ `2FA Authenticator`（英文）；applicationId：`io.github.styda.authenticator`。

### 密钥库兼容性

| 项目 | Windows 版（`Authenticator.Core`） | 本应用 |
| --- | --- | --- |
| 文件扩展名 | `.2fav` | 相同 |
| 信封 / 载荷 JSON | PascalCase，version 1 | 相同 |
| 密钥派生（KDF） | Argon2id（Konscious） | 原生 C 参考实现 Argon2id，经 `dart:ffi` 调用 |
| 加密 | AES-256-GCM | AES-256-GCM（`cryptography` 包） |
| 保护模式 | `password`、`quick-unlock-v1` | 两种均可读取与写出；安卓端新建密钥库始终为 `password` |
| 校验上限 | 文档 16 MB、明文 10 MB、最多 10,000 条条目；内存 8–256 MiB、迭代 1–10、并行度 1–16 | 相同 |

`test/fixtures/` 中的测试夹具由真实 Windows `Authenticator.Core` 与本应用生成：

- `windows_default_password.2fav`、`windows_quick_unlock.2fav`、`windows_empty_vault.2fav` — 由 Windows `VaultCrypto.EncryptAsync` 创建；在 `test/vault_crypto_test.dart` 中由 Dart 解密验证。
- `android_generated_password.2fav`、`android_generated_quick.2fav`、`android_generated_custom.2fav` — 由本应用（`tool/generate_interop_fixture.dart`）生成；通过在 Windows 端用 `VaultCrypto` 解密验证（`password`、`quick-unlock` 及自定义 Argon2 参数）。

TOTP 输出也与 Windows `TotpService` 做了交叉校验（使用 20 字节 RFC 种子、unix 时间 59：`SHA1 94287082`、`SHA256 32247374`、`SHA512 69342147`）。

### 环境要求

- Flutter 3.50.x（Dart 3.14.x）
- JDK 17 或更高（Android Studio 自带的 JBR 25 可直接用于构建）
- Android SDK：`platforms;android-36`、`build-tools;36.0.0`、`platform-tools`、`ndk;28.2.13676358`（NDK 仅在需要重新编译 `libargon2.so` 时使用）
- Android 8.0+（API 26）；targetSdk 35；applicationId `io.github.styda.authenticator`

### 测试

```powershell
flutter analyze
flutter test
```

在 Windows 上运行 `flutter test` 会加载 `native/windows/argon2.dll` 用于 Argon2id；Android 从 `jniLibs` 加载 `libargon2.so`。在 macOS / Linux 上请提供 `libargon2.dylib` / `libargon2.so`（或设置 `ARGON2_LIBRARY_PATH`）。

测试套件：

- `test/base32_test.dart`、`test/totp_test.dart`、`test/otpauth_test.dart` — Base32、TOTP 向量、otpauth 解析与格式化。
- `test/vault_crypto_test.dart` — Windows 夹具解密、往返加解密、自定义 Argon2 参数、信封校验与篡改检测。
- `test/interop_fixture_test.dart` — Windows `.NET` 端成功解密的安卓生成夹具。
- `test/vault_store_backup_test.dart` — 原子化存储、备份导入导出、恢复副本。
- `test/vault_payload_test.dart` — 条目校验、归一化、去重与不可变列表变更规则。
- `test/session_lock_test.dart` — 前台空闲、后台宽限、外部流程豁免与熄屏自动锁定规则。
- `test/controller_test.dart` — 应用生命周期：创建、解锁、条目变更、导入导出、修改主密码、quick-unlock 升级、重置、主题持久化、生物识别解锁与自动锁定集成等。
- `test/widget_test.dart` — 密钥库卡片列表、添加菜单、导出页、设置页、自动弹出生物识别、剪贴板静默清理、主题模式切换。

重新生成安卓侧夹具：

```powershell
dart run tool/generate_interop_fixture.dart
```

随后用 Windows 项目的 `VaultCrypto` 解密验证。

### 原生 Argon2

- 源码：`native/argon2/src` — phc-winner-argon2 参考实现（CC0 / Apache-2.0，见 `native/argon2/LICENSE`）。
- Android 二进制：`android/app/src/main/jniLibs/<abi>/libargon2.so`，使用 NDK clang 为 `arm64-v8a`、`armeabi-v7a`、`x86_64` 编译（API 26）：

  ```powershell
  $ndkBin = "$env:ANDROID_HOME\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin"
  $src = "native/argon2/src"
  & "$ndkBin\aarch64-linux-android26-clang.cmd" -shared -O2 -fPIC -pthread -I"$src" `
    "$src\argon2.c" "$src\core.c" "$src\encoding.c" "$src\thread.c" "$src\ref.c" "$src\blake2\blake2b.c" `
    -o "android/app/src/main/jniLibs/arm64-v8a/libargon2.so"
  ```

  （其余 ABI：`armv7a-linux-androideabi26-clang.cmd` → `armeabi-v7a`，`x86_64-linux-android26-clang.cmd` → `x86_64`）
- Windows 主机测试库：`native/windows/argon2.dll`（MSYS2 `mingw-w64-ucrt-x86_64-argon2` 构建的同一参考实现）。

### 项目结构

- `lib/core/` — 纯 Dart 业务核心（不依赖 Android / 插件）：`.2fav` 信封与加解密、Argon2 FFI 绑定、Base32、TOTP、otpauth 解析与格式化、密钥库存储、备份服务、条目规则、异常定义。
- `lib/platform/` — 平台适配层：Keystore / BiometricPrompt / 剪贴板 / 锁屏事件的方法通道、SAF 文件交换（`file_picker`）、二维码图片解码（`mobile_scanner`）。
- `lib/state/` — `AppController`（会话、自动锁定、生物识别流程、条目变更、导入导出、剪贴板超时清理）、设置持久化。
- `lib/l10n/strings.dart` — 简体中文与英文文案。
- `lib/ui/` — Material 3 页面与对话框。
- `android/` — Android 工程、`MainActivity.kt`（平台通道、`FLAG_SECURE`、生物识别 Keystore 包装、锁屏接收器）、预编译 `libargon2.so`、签名配置。
- `native/` — Argon2 参考源码与 Windows 测试 DLL。
- `docs/adr/` — 架构决策记录；`GLOSSARY.md` — 领域术语表。
- `scripts/build-android.ps1` — 签名发布构建脚本。

### 安全说明

- 密钥库与恢复副本保存在应用私有目录；备份仅通过系统文件选择器导出。
- `android:allowBackup="false"` 确保密钥库不会进入 Android 云备份。
- 生物识别解锁使用需要生物识别验证的 Android Keystore AES 密钥包装主密码；重新录入生物特征会使密钥失效。修改主密码、导入覆盖密钥库的备份、清空或重置密钥库后会自动关闭生物识别解锁，需要重新开启。
- 无任何广告。应用仅申请 `CAMERA` 与 `USE_BIOMETRIC` 权限，无任何网络访问。

### 许可证

本项目采用 [MIT License](LICENSE) 授权。内置的 Argon2 参考实现使用 CC0 1.0 / Apache-2.0 双重许可，详见 [`native/argon2/LICENSE`](native/argon2/LICENSE)。

---

## English

An offline TOTP authenticator for Android built with Flutter. It is fully compatible with the `.2fav` vault format of the Windows app ([`offline-2fa-tool`](https://github.com/Styda/offline-2fa-tool)): vaults and backups can be moved between the two platforms in either direction.

This repository is an independent project. It does not share source code with the Windows app; it re-implements the **Vault** format and TOTP rules in Dart and keeps business logic separate from platform adapters so that macOS / Linux clients can be added later (see `docs/adr/`).

### Features

- Create / unlock / lock / reset a password-protected **Vault** stored in the app-private directory.
- **Biometric Unlock**: unlock with fingerprint / face. The vault file always stays in password protection mode; the master password is wrapped by an Android Keystore key that requires biometric authentication. Once enabled, opening the unlock page **automatically prompts** for biometric authentication — no need to enter the master password first or tap an extra button; cancelling or failing falls back to the master password.
- Opens Windows `quick-unlock-v1` vaults, keeps them compatible, and offers to upgrade them to a master password. Vaults created on Android are always `password` mode.
- Entries: add manually, edit, delete, reorder, copy **TOTP Code** (marked as sensitive; the clipboard is cleared silently after 20 seconds if unchanged, with no extra notification).
- Import: manual entry, `otpauth://` URI, camera QR scan, QR image from the gallery.
- Duplicate detection: an **Entry** with the same issuer, account name, and secret is skipped with a notice.
- Export: single entry as `otpauth://` URI + QR code; whole vault as a password-protected **Backup** via the system file picker (SAF); importing a backup creates an automatic **Recovery Copy** first.
- Security: `FLAG_SECURE` (no screenshots/recording, hidden in recents), auto-lock when the screen turns off, configurable background lock (immediately / 1 / 5 / 30 minutes, default 5), 30 minutes foreground inactivity lock.
- **No ads and no `INTERNET` permission; runs fully offline.**
- English and Simplified Chinese; follows the system language by default and can be switched in Settings.
- Material 3 card list UI: each card shows the issuer/account, a right-aligned monospace TOTP code and a remaining-seconds progress bar; light / dark theme following the system by default, switchable in Settings (Follow system / Light / Dark).
- App name: `2FA Authenticator` (English) / `2FA认证器` (Chinese); applicationId: `io.github.styda.authenticator`.

### Vault Compatibility

| Aspect | Windows app (`Authenticator.Core`) | This app |
| --- | --- | --- |
| File extension | `.2fav` | same |
| Envelope / payload JSON | PascalCase, version 1 | same |
| KDF | Argon2id (Konscious) | native C reference Argon2id via `dart:ffi` |
| Encryption | AES-256-GCM | AES-256-GCM (`cryptography` package) |
| Protection modes | `password`, `quick-unlock-v1` | reads and writes both; new Android vaults are always `password` |
| Validation limits | 16 MB document, 10 MB plaintext, 10,000 entries, memory 8–256 MiB, iterations 1–10, parallelism 1–16 | same |

Test fixtures in `test/fixtures/` were produced by the real Windows `Authenticator.Core` and by this app:

- `windows_default_password.2fav`, `windows_quick_unlock.2fav`, `windows_empty_vault.2fav` — created by Windows `VaultCrypto.EncryptAsync`; decrypted by Dart in `test/vault_crypto_test.dart`.
- `android_generated_password.2fav`, `android_generated_quick.2fav`, `android_generated_custom.2fav` — created by this app (`tool/generate_interop_fixture.dart`); verified by decrypting with the Windows `VaultCrypto` (password, quick unlock, and custom Argon2 parameters).

TOTP output was also cross-checked against Windows `TotpService` (`SHA1 94287082`, `SHA256 32247374`, `SHA512 69342147` at unix time 59 for the 20-byte RFC seed).

### Requirements

- Flutter 3.50.x (Dart 3.14.x)
- JDK 17 or newer (Android Studio's bundled JBR 25 works for building)
- Android SDK: `platforms;android-36`, `build-tools;36.0.0`, `platform-tools`, `ndk;28.2.13676358` (NDK only needed to rebuild `libargon2.so`)
- Android 8.0+ (API 26); targetSdk 35; applicationId `io.github.styda.authenticator`

### Test

```powershell
flutter analyze
flutter test
```

`flutter test` on Windows loads `native/windows/argon2.dll` for Argon2id; Android loads `libargon2.so` from `jniLibs`. On macOS/Linux, provide `libargon2.dylib` / `libargon2.so` (or set `ARGON2_LIBRARY_PATH`).

Test suites:

- `test/base32_test.dart`, `test/totp_test.dart`, `test/otpauth_test.dart` — Base32, TOTP vectors, otpauth parsing/formatting.
- `test/vault_crypto_test.dart` — Windows fixture decryption, round trips, custom Argon2 parameters, envelope validation, tamper detection.
- `test/interop_fixture_test.dart` — Android-generated fixtures that Windows `.NET` decrypted.
- `test/vault_store_backup_test.dart` — atomic storage, backup export/import, recovery copies.
- `test/vault_payload_test.dart` — entry validation, normalization, duplicate detection, and immutable list mutations.
- `test/session_lock_test.dart` — foreground idle, background grace period, external flow exemption, and screen-off auto-lock rules.
- `test/controller_test.dart` — app lifecycle: create, unlock, mutations, import/export, password change, quick-unlock upgrade, reset, theme persistence, biometric unlock, and auto-lock integration.
- `test/widget_test.dart` — vault card list, add menu, export page, settings page, automatic biometric prompt, silent clipboard clear, theme mode switching.

Regenerate the Android side of the fixtures with:

```powershell
dart run tool/generate_interop_fixture.dart
```

and verify them with the Windows project's `VaultCrypto`.

### Native Argon2

- Source: `native/argon2/src` — phc-winner-argon2 reference implementation (CC0 / Apache-2.0, see `native/argon2/LICENSE`).
- Android binaries: `android/app/src/main/jniLibs/<abi>/libargon2.so` built with NDK clang for `arm64-v8a`, `armeabi-v7a`, `x86_64` (API 26):

  ```powershell
  $ndkBin = "$env:ANDROID_HOME\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin"
  $src = "native/argon2/src"
  & "$ndkBin\aarch64-linux-android26-clang.cmd" -shared -O2 -fPIC -pthread -I"$src" `
    "$src\argon2.c" "$src\core.c" "$src\encoding.c" "$src\thread.c" "$src\ref.c" "$src\blake2\blake2b.c" `
    -o "android/app/src/main/jniLibs/arm64-v8a/libargon2.so"
  ```

  (repeat with `armv7a-linux-androideabi26-clang.cmd` → `armeabi-v7a`, `x86_64-linux-android26-clang.cmd` → `x86_64`).
- Windows host test library: `native/windows/argon2.dll` (MSYS2 `mingw-w64-ucrt-x86_64-argon2` build of the same reference implementation).

### Project Layout

- `lib/core/` — pure Dart business core (no Android/plugin dependencies): `.2fav` envelope & crypto, Argon2 FFI binding, Base32, TOTP, otpauth parser/formatter, vault store, backup service, entry rules, exceptions.
- `lib/platform/` — platform adapters: Keystore/BiometricPrompt/clipboard/screen-off method channel, SAF file exchange (`file_picker`), QR image decoding (`mobile_scanner`).
- `lib/state/` — `AppController` (session, auto-lock, biometric flow, mutations, import/export, clipboard timeout), settings persistence.
- `lib/l10n/strings.dart` — English and Simplified Chinese text.
- `lib/ui/` — Material 3 pages and dialogs.
- `android/` — Android embedding, `MainActivity.kt` (platform channel, `FLAG_SECURE`, biometric Keystore wrapping, screen-off receiver), prebuilt `libargon2.so`, signing config.
- `native/` — Argon2 reference source and Windows test DLL.
- `docs/adr/` — architecture decision records; `GLOSSARY.md` — domain glossary.
- `scripts/build-android.ps1` — signed release build script.

### Security Notes

- Vault and recovery copies live in the app-private directory; backups are exported only through the system file picker.
- `android:allowBackup="false"` keeps the vault out of Android cloud backups.
- Biometric Unlock wraps the master password with an Android Keystore AES key that requires biometric authentication and is invalidated when biometrics are re-enrolled. Changing the master password, importing a backup that replaces the vault, or clearing/resetting the vault disables it and requires re-enabling.
- No ads. The app requests only `CAMERA` and `USE_BIOMETRIC` permissions; there is no network access.

### License

This project is licensed under the [MIT License](LICENSE). The bundled Argon2 reference implementation is dual-licensed under CC0 1.0 / Apache-2.0; see [`native/argon2/LICENSE`](native/argon2/LICENSE).
