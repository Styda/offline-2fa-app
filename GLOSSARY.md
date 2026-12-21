# 2FA Authenticator

An offline TOTP authenticator whose accounts live in a local encrypted vault. The Windows and Android apps are separate projects that share one domain and one vault file format.

## Language

### Vault

**Vault（密钥库）**:
A single `.2fav` file that holds a user's **Entries** together with the protection metadata required to unlock it.
_Avoid_: 仓库, 保险箱, database

**Vault Envelope**:
The unencrypted outer layer of a **Vault** that declares its protection mode and key-derivation parameters.
_Avoid_: header, metadata

**Vault Payload**:
The encrypted content of a **Vault**: its format version and the list of **Entries**.
_Avoid_: content, data

**Entry（条目）**:
One TOTP account inside a **Vault**: issuer, account name, shared secret, digits, period, and algorithm.
_Avoid_: 账户, 记录, token

**Duplicate Entry（重复条目）**:
An **Entry** whose issuer, account name, and secret all match an existing **Entry**. On Android it is never added or imported.
_Avoid_: duplicate account, same entry

**TOTP Code（验证码）**:
The short numeric code that an **Entry** produces for the current time step.
_Avoid_: OTP, 一次性密码

**Remaining Seconds（剩余秒数）**:
The time left in the current time step before a **TOTP Code** changes.

### Protection

**Master Password（主密码）**:
The user-chosen secret that protects a **Vault** under password protection.
_Avoid_: 密码, 解锁密码, PIN

**Protection Mode（保护模式）**:
How a **Vault**'s encryption key is obtained: either `password` (via **Master Password**) or `quick-unlock-v1` (via **Quick Unlock**).

**Quick Unlock（快速解锁）**:
The Windows protection mode that unlocks a **Vault** without a **Master Password**, offering only basic file protection.
_Avoid_: Android 快速解锁

**Biometric Unlock（生物识别解锁）**:
The Android convenience unlock for a password-protected **Vault**. The **Vault** file stays in password protection mode; a device-bound copy of its unlock key is released only after the device confirms the user's fingerprint or face.

**Auto-Lock（自动锁定）**:
Automatic locking of an unlocked **Vault** to clear its in-memory **Entries** and unlock secret when the device screen turns off, when the app stays in the background past the configured grace period, or after prolonged foreground inactivity.

**Vault Location（密钥库位置）**:
Where a **Vault** file lives. On Windows it is a folder next to the executable; on Android it is the app-private storage area.
_Avoid_: vault path, storage folder

### Operations

**Backup（备份）**:
A **Master Password**-protected copy of a **Vault** exported to a `.2fav` file for safekeeping or moving between devices.
_Avoid_: 导出仓库

**Recovery Copy（恢复副本）**:
An automatic copy of the current **Vault** written before a destructive operation such as importing another vault.

**Entry Export（条目导出）**:
Sharing a single **Entry** as an `otpauth://` URI or QR code. Distinct from a **Backup**.

**otpauth URI**:
The standard `otpauth://totp/...` text form of a single **Entry**, used for import and for **Entry Export**.
_Avoid_: OTP URI, secret URL

**Import（导入）**:
Adding data to the current **Vault**: either a single **Entry** from an `otpauth://` URI or QR code, or a whole **Vault** from a **Backup**.
_Avoid_: 导入仓库
