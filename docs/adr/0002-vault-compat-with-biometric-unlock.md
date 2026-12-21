# 与 Windows 完全兼容 .2fav，但安卓不生成 quick-unlock-v1

安卓端读写与 Windows 端完全相同的 `.2fav` 密钥库格式（同一 VaultEnvelope / VaultPayload JSON、Argon2id + AES-256-GCM、相同校验上限与保护模式字段），使现有 Windows 密钥库与备份可双向互通。但安卓端刻意不主动生成 `quick-unlock-v1` 密钥库：该模式仅用硬编码 pepper 派生密钥、与设备无关，任何拿到文件和应用的人都能恢复 TOTP 密钥，不适合手机丢失场景。安卓端所有密钥库均为 password 模式；便利解锁改由 **Biometric Unlock** 提供——密钥库文件保持不变，解锁密钥用 Android Keystore 绑定并以指纹/面容保护。为满足互通，安卓仍可打开 Windows 生成的 `quick-unlock-v1` 文件，解锁后提示风险并引导设置主密码升级。

## Consequences

- 安卓端创建密钥库与导出 **Backup** 必须设置 **Master Password**，绝不主动生成 `quick-unlock-v1`；修改主密码也不能清空为空密码。打开 Windows 生成的 `quick-unlock-v1` 密钥库后，在用户升级设置主密码前仍允许按原模式写回变更，同时持续提示风险并引导升级。
- 修改主密码或重置密钥库后，生物识别绑定失效，需要重新开启；**Import** 备份覆盖密钥库或清空条目沿用当前主密码，不使生物识别绑定失效。
- Argon2id 必须与 Windows 端参考实现逐字节一致，因此采用原生 C 参考实现的 FFI 绑定，并用 Windows 生成的测试向量做跨端验证。
