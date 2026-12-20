# 业务核心与平台能力分层

为了让同一套客户端代码将来能扩展到 macOS / Linux，应用分为两层：业务核心是纯 Dart 模块，不依赖 Android API，包含 **Vault** 格式与校验、Argon2id + AES-256-GCM 加解密、TOTP、Base32、otpauth URI 解析/生成、**Backup** 与 **Recovery Copy**、**Entry** 去重规则等；平台能力抽象为接口，由各平台适配层实现，包括 **Biometric Unlock** 的密钥包装、文件读写与 SAF 交换、相机扫码与图片二维码解码、剪贴板与敏感清理、截屏保护、前后台/锁屏生命周期与自动锁定。新增 macOS / Linux 客户端时只需实现对应平台的适配层与界面。

## Consequences

- 业务核心不得 import Android/Flutter 平台插件；平台能力通过接口注入。
- 单元测试直接覆盖纯 Dart 核心，跨端互操作测试也只针对核心层。
- 首个适配层（Android）的 Keystore/生物识别、相机扫码、截屏保护等能力不进入核心模块。
