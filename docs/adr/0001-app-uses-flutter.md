# 客户端采用 Flutter（首个平台 Android，保留 macOS/Linux）

Windows 端是 .NET 8 + WPF。新客户端只需要在功能上大致对齐 Windows、并与其 `.2fav` 密钥库文件完全兼容，不要求内部实现和设计思路与 Windows 相同。我们在独立工程 `offline-2fa-app/` 中采用 Flutter（Dart）构建，本次只启用 Android 平台，同时为将来的 macOS / Linux（乃至 iOS）客户端保留可能性：Flutter 一套代码可扩展桌面与移动端，且核心逻辑用纯 Dart 实现、平台能力通过适配层接入（见 ADR 0003）。代价是 `VaultCrypto`、TOTP、Base32、otpauth 解析与密钥库校验等逻辑需按 `.2fav` 格式规则在 Dart 中重新实现，Argon2id 通过原生 C 参考实现的 FFI 绑定保证与 Windows 逐字节一致。

## Considered Options

- **Kotlin + Jetpack Compose**：Android 原生能力强、APK 最小；但只覆盖 Android，将来 macOS/Linux 需另起炉灶。
- **.NET MAUI**：可直接复用 `Authenticator.Core` 的 C# 代码；但桌面端扩展受限、体积大，且本次已明确不要求与 Windows 内部实现一致。
- **Flutter**（已选）：跨平台覆盖 Android / macOS / Linux / iOS，独立工程，UI 迭代快。
