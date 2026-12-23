# CrispOffice credentials

The credential vault of CrispOffice in pure Dart, used by the app and by
[crispoffice_cli](../crispoffice_cli).

- `crispoffice_credentials.dart` has the `SecureStorage` interface and the vault
  format: AES-256-GCM values under a PBKDF2-HMAC-SHA256 master password. It also
  runs in a browser.
- `crispoffice_credentials_io.dart` adds the vault file with locking and atomic
  replacement.

A vault written by either program opens in the other one.
