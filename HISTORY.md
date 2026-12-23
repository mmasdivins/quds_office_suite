# CrispOffice Completed Plan History

Archive of completed tasks moved out of [PLAN.md](PLAN.md) so the active plan remains a lean, actionable todo list.

---

## Phase 1 — Transport & Protocol Parity (Completed 20 December 2026)

- **[x] Task 1 — CardDAV Contacts (`RFC 6352`)** (`011f8f9aa`)
  - Web-safe `CardDavConfiguration`, lossless vCard 3.0/4.0 codec (`packages/quds_mail_transport/lib/src/carddav/vcard.dart`), native `NativeCardDavContactProvider` (`PROPFIND Depth:1` + batched `addressbook-multiget` with ETag caching + `If-Match`/`If-None-Match` CRUD), Studio Contacts wiring (`studio_contacts.dart`), unit + live read-only test against `https://dav.mailbox.org/`.
- **[x] Task 2 — Microsoft 365 Graph Parity (Calendar, Contacts, OOF, Folders)** (`4ab5e809d`)
  - Opt-in OAuth scopes (`includeCalendar`, `includeContacts`, `includeMailboxSettings`), `MailOofProvider` + `MailFolderManagementProvider` + `MailMeetingResponder` on `ApiMailCloudProvider`, `ApiGraphCalendarReader`, `ApiGraphContactProvider`, Web-safe factories, unit tests (`254/254`).
- **[x] Task 3 — Google Calendar v3 & People v1** (`82981061a`)
  - Allowlisted `www.googleapis.com` & `people.googleapis.com`, `ApiGoogleCalendarReader`, `ApiGoogleContactProvider`, Web-safe factories, unit tests (`60/60`).
- **[x] Task 4 — Exchange Hybrid Auth, EWS Streaming Push & Discovery** (`4dfae7434`)
  - ActiveSync `MailEwsAuthentication.bearer`, EWS `MailFolderPushProvider` (`Subscribe` `StreamingSubscriptionRequest`, `GetStreamingEvents`, `Unsubscribe`), HTTPS-only credential-free `discoverMailServer` (Autoconfig XML, Autodiscover v2 JSON, RFC 6186/6764 DNS SRV). Unit + live read-only verified against `autoconfig.mailbox.org` & `autodiscover-s.outlook.com`.
- **[x] Task 5 — IMAP `IDLE` Push, `XOAUTH2`, & IMAP Folder Management** (`9b202c0fa`)
  - `MailFolderPushProvider` (`IDLE`/`DONE`), `MailFolderManagementProvider` (`CREATE`/`RENAME`/`DELETE` with `INBOX` protection), and `XOAUTH2` SASL on `NativeMailImapProvider`. Unit + live read-only verified against `imap.mailbox.org`.
- **[x] Task 6 — JMAP Core Mail (`RFC 8620`/`8621`) & S/MIME / OpenPGP Inspection** (`4fab95e9f`)
  - `createMailJmapProvider` (`Mailbox/get`/`set`, `Email/query`/`get`/`changes`/`set`/`import`, `Blob/download`/`upload`, `EmailSubmission/set`), `MailCryptoStatus` MIME envelope classification.

---

## Phase 2 — CLI + Studio GUI Parity, Push/iTIP/SMTP, Rules & Mobile OAuth (Completed 20 December 2026)

- **[x] Task 7 — CLI Parity (`crispoffice_cli`)** (`d748bd960`)
  - Extended `AccountCatalog` and `calendar_client.dart` for `carddav`, `jmap`, `imap`, `graph`, `google`; added `accounts discover`, `mail` (`folders`, `list`, `read`, `search`, `oof`, `folder-create`, `folder-rename`, `folder-delete`, `watch`), `contacts` (`list`, `search`, `add`, `delete`). Unit + live read-only verified against `mailbox.org`.
- **[x] Task 8 — iCalendar `.ics` iTIP Invites, JMAP `EventSource` SSE Push & SMTP `XOAUTH2`** (`0c56df002`)
  - RFC 5545/6047 `.ics` `METHOD:REQUEST` parser & `METHOD:REPLY` MIME builder (`quds_mail_mime/lib/src/ical_invite.dart`), JMAP `EventSource` SSE `MailFolderPushProvider`, verified TLS/STARTTLS SMTP submission provider (`PLAIN`, `XOAUTH2`, `OAUTHBEARER`).
- **[x] Task 9 — Studio GUI Wiring & Reader Crypto Badge** (`5b15e09e1`)
  - Surfaced `MailCryptoStatus` badge + tooltip in `quds_mail_ui`, wired `graph` & `google` into `studio_calendar.dart`, `studio_contacts.dart`, `studio_productivity_accounts.dart`, added **Auto-detect** + **Add CardDAV / JMAP** to `studio_connections_dialog.dart`.
- **[x] Task 10 — Server-Side Inbox Rules (EWS + Graph) & Deep CMS / OpenPGP Metadata** (`e7d2a58a6`)
  - `MailServerRulesProvider` on Graph & EWS + `crispoffice mail rules` CLI, bounded ASN.1 DER CMS/PKCS#7 signer CN/email/digest parser and RFC 4880 OpenPGP packet header parser in `crypto_inspect.dart`.
- **[x] Task 11 — Mobile OAuth2 PKCE Custom-Scheme Hook & Phase 2 Verification** (`1005cf9e2`)
  - `authorizeMobileMailCloud` / `authorizeMobileOAuthSession` enforcing RFC 8252 reverse-DNS custom schemes, PKCE S256, and strict state/callback validation. Full test suite + `CRISPOFFICE_LIVE_TESTS=1` pass.

---

## Phase 3 — Studio GUI Parity, CLI Completion, Real S/MIME & OpenPGP, Multi-Account Sync & Secondary Protocols (Completed 20 December 2026)

- **[x] Task 12 — JMAP in Studio Mail** (`2f86393b4`)
  - Added `StudioMailEwsDialog.jmap` + `StudioJmapProviderFactory` + `MailProviderKind.jmap` navigation/validation in `studio_mail_account_navigation.dart`, `studio_mail_ews.dart`, `studio_mail_native.dart`, and `quds_mail_store/lib/src/models.dart`.
- **[x] Task 13 — `.ics` iTIP RSVP Bar for IMAP / JMAP / Gmail in Studio Mail** (`2f86393b4`)
  - Wired `extractCalendarInvite` + `buildCalendarInviteReplyMime` Accept/Tentative/Decline RSVP banner into both `studio_mail_ews.dart` (JMAP/Gmail) and `studio_mail_native.dart` (IMAP).
- **[x] Task 14 — Server-Side Inbox Rules UI in Studio** (`2f86393b4`)
  - Added `showStudioServerRulesDialog` (list/create/delete rules backed by `MailServerRulesProvider`) to `studio_mail_rules_dialog.dart` and wired toolbar access into `studio_mail_ews.dart`.
- **[x] Task 15 — SMTP `XOAUTH2` in Studio Mail Send** (`2f86393b4`)
  - Wired `submitStudioMailSmtpOutbox` and automatic `mail.OauthAuthentication` → `createMailSmtpSubmissionProvider` (`MailImapAuthentication.xoauth2`) delegation into `studio_mail_submission.dart` and `studio_mail_native.dart`.
- **[x] Task 16 — Interactive OAuth Scope Checkboxes & Mobile Web-Auth Hook in Studio** (`2f86393b4`)
  - Added opt-in Calendar, Contacts, and Mailbox Settings scope checkboxes in `studio_mail_ews.dart` plus `studio_mobile_oauth.dart` MethodChannel hook (`crispoffice/mobile_oauth` → `authorizeMobileMailCloud`).
- **[x] Task 17 — CLI `mail send`, `mail reply`, and `mail rsvp`** (`2f86393b4`)
  - Added `openMailSubmissionClient` (SMTP/`XOAUTH2`, EWS, ActiveSync, Graph, Gmail, JMAP) and `mail send`/`reply`/`rsvp` commands in `crispoffice_cli`.
- **[x] Task 18 — CLI `tasks` and `notes`** (`2f86393b4`)
  - Added `crispoffice tasks` (`lists`, `list`, `add`, `done`, `delete` across CalDAV, Graph, Google, EWS) and `crispoffice notes` (`notebooks`, `list`, `read`, `add`, `delete` over `EwsNotesProvider`).
- **[x] Task 19 — Real S/MIME & OpenPGP Cryptography & Keyring** (`73e0be2eb`)
  - Implemented pure-Dart real cryptographic RSA keygen, X.509 v3 DER/PEM builder/parser/verifier, CMS/PKCS#7 S/MIME RSA-SHA256 sign/verify + AES-256-CBC EnvelopedData encrypt/decrypt, and RFC 4880 OpenPGP v4 RSA-SHA256 sign/verify + PKESK/SEIPD/MDC encrypt/decrypt in `quds_mail_mime/lib/src/crypto_engine.dart`, plus `crispoffice mail keys` and `--sign`/`--encrypt`/`--verify`/`--decrypt` CLI flags and `MailCryptoStatus.details` tooltips in `quds_mail_ui`.
- **[x] Task 20 — True Multi-Account Concurrent Mail Sync in Studio** (`d0f13c72f`)
  - Implemented `StudioMailMultiAccountSyncCoordinator` (`studio_mail_multi_account_sync.dart`) syncing multiple accounts concurrently with per-account error isolation, merged Unified Inbox sorting, and concurrent `MailFolderPushProvider` push watchers.
- **[x] Task 21 — OS Background Sync & Mobile Push Hooks** (`d0f13c72f`)
  - Implemented `MailBackgroundSyncDispatcher` (`packages/quds_mail_transport/lib/src/background/background_sync.dart`) with deduplicated per-account wakes, hard timeouts, and `StudioBackgroundSyncChannel` (`crispoffice/background_sync` for iOS `BGTaskScheduler`/APNs and Android `WorkManager`/FCM).
- **[x] Task 22 — Exchange Enterprise Edge Cases (SPNEGO, Public Folders, Multi-Mailbox)** (`2c1f716e1`)
  - Added `MailEwsAuthentication.negotiate` (SPNEGO/Kerberos token provider + 401 challenge handling), `EwsPublicFolderProvider` (`FindFolder` over `publicfoldersroot`), `MailEwsConfiguration.forSharedMailbox`, and CLI `--mailbox` / `--public-folders`.
- **[x] Task 23 — Secondary Protocols (ManageSieve, POP3, JMAP Contacts & Calendars)** (`5e752b88e`)
  - Implemented ManageSieve (`RFC 5804` + `MailServerRulesProvider` RFC 5228 Sieve translator), POP3 (`RFC 1939` over TLS/STLS), JMAP Contacts (`RFC 9610` `ContactCard/*`), and JMAP Calendars (`RFC 8984` `Calendar/*` & `CalendarEvent/*`), all Web-safe with loopback TLS tests.
- **[x] Task 24 — Expanded Live Read-Only Qualification & Final Verification** (`9d2336682`)
  - Added opt-in live read-only probes (`phase3_live_smoke_test.dart`: live SMTP TLS `EHLO` on `smtp.mailbox.org:465`, live POP3 TLS on `pop3.mailbox.org:995`, live ManageSieve STARTTLS on `imap.mailbox.org:4190`) and verified full test suites across `quds_mail_core`, `quds_mail_mime`, `quds_mail_transport`, `quds_mail_ui`, `crispoffice_cli`, and `quds_office_editor/example`.

---

## Phase 3b — Studio Crypto/Enterprise GUI Polish & Native iOS/Android Runner Glue (Completed 20 December 2026)

- **[x] Studio S/MIME & OpenPGP Keyring UI, Reader Verify/Decrypt & Compose Sign/Encrypt**
  - Added `StudioMailCryptoKeyringStore` + `showStudioMailKeyringDialog` (`studio_mail_crypto_keyring.dart`, sharing `crispoffice.mail.crypto.keyring.v1` with `crispoffice_cli`), Compose Sign/Encrypt mode selectors (`studio_mail_compose.dart`, `studio_mail_draft.dart`), automatic reader verification/decryption, and outbound signing/encryption in `studio_mail_ews.dart`.
- **[x] Studio Unified Inbox Multi-Account Sync & Exchange Public Folders / Shared Mailbox UI**
  - Wired `StudioMailMultiAccountSyncCoordinator` into Unified Inbox activation in `studio_mail_native.dart` and added Exchange Public Folders browser & Shared Mailbox delegation actions to `studio_mail_ews.dart`.
- **[x] Native iOS & Android Runner Glue (`crispoffice/mobile_oauth` & `crispoffice/background_sync`)**
  - Implemented iOS `ASWebAuthenticationSession`, `BGTaskScheduler`, and APNs remote-notification wake bridge in `ios/Runner/AppDelegate.swift` + `ios/Runner/Info.plist`, and Android Custom Tabs OAuth callback + `JobScheduler` (`CrispOfficeBackgroundSyncJobService`) in `android/.../MainActivity.kt` + `AndroidManifest.xml`.
- **[x] Expanded Real-World Read-Only Live Qualification**
  - Verified live read-only suites (`CRISPOFFICE_LIVE_TESTS=1`) across `mailbox.org` (IMAP TLS `993`, SMTP TLS `465`, POP3 TLS `995`, ManageSieve STARTTLS `4190`, CardDAV `dav.mailbox.org`, CalDAV Calendar & VTODO Tasks `dav.mailbox.org`), corporate Exchange ActiveSync (Mail, Calendar, Contacts, Tasks, Notes) + EWS Rules/Public Folders probe, and Microsoft 365 Autodiscover v2 (`phase3_live_smoke_test.dart` `7/7`, `carddav_test.dart` `3/3`, `mailbox_live_smoke_test.dart` `1/1`).

---

## Phase 4 — Full CLI & Studio End-to-End Wiring (Completed 20 December 2026)

- **[x] Task 25 — CLI Wiring for POP3, ManageSieve Rules, JMAP Contacts & JMAP Calendars**
  - Added `Account.pop3` + `--provider pop3` + `POP3_HOST`/`SIEVE_HOST` env support in `crispoffice_cli`, wired `openServerRulesClient` (ManageSieve RFC 5804 + `--create-name`/`--sender`/`--subject`/`--move-to`/`--mark-read`/`--delete`) into `mail rules`, and wired `createJmapContactProvider` (RFC 9610) & `createJmapCalendarReader` (RFC 8984) into `contacts` & `calendar`.
- **[x] Task 26 — Studio Calendar & Contacts for JMAP + POP3 Account Support**
  - Wired `createJmapCalendarReader` into `studio_calendar.dart`, `createJmapContactProvider` into `studio_contacts.dart`, updated `studio_productivity_accounts.dart` & `studio_connections_dialog.dart` (Add CardDAV / JMAP with Calendar+Contacts toggles / POP3), and added `StudioMailEwsDialog.pop3` + `MailProviderKind.pop3` navigation in `studio_mail_account_navigation.dart`, `studio_mail_ews.dart`, and `studio_mail_native.dart`.
- **[x] Task 27 — Studio IMAP Crypto (Keyring/Sign/Encrypt/Verify/Decrypt) & ManageSieve Rules UI**
  - Wired `showStudioMailKeyringDialog`, automatic `verifyOrDecryptStudioMessage`, outbound `applyStudioOutboundCrypto` (outbox + direct send), and ManageSieve `showStudioServerRulesDialog` into `studio_mail_native.dart`.
- **[x] Task 28 — Studio Background Sync Lifecycle Wiring**
  - Added `StudioBackgroundSyncService.instance` in `studio_background_sync.dart` and started it in `main.dart` to connect native iOS `BGTaskScheduler`/APNs and Android `JobScheduler` wakes to `MailBackgroundSyncDispatcher` & `StudioMailMultiAccountSyncCoordinator`.
- **[x] Task 29 — Verification & Native Lint**
  - Verified `crispoffice_cli` unit + live read-only `mailbox.org` tests (`6/6`), Studio UI tests (`7/7`), `dart analyze` (`0` issues), and iOS/Android native syntax checks.
- **[x] Phase 4b — Live Background Sync Auto-Registration, POP3 Store Validation, Pure-Web Mobile OAuth & iOS SDK Typecheck**
  - Fixed `MailLocalAccountRecord.isValid` in `quds_mail_store/lib/src/models.dart` for `MailProviderKind.pop3` (`pop3`/`pop3s`), added `JMAP`/`POP3` labels to `studio_mail_local_accounts_dialog.dart`, removed `dart:io` from `studio_mobile_oauth.dart` for Wasm/Web cleanliness, and cleaned all remaining `quds_mail_ui` analyzer infos (`0` issues across all 7 mail/tasks/CLI packages).
  - Auto-registered live connected accounts in `studio_mail_ews.dart` and `studio_mail_native.dart` with `StudioBackgroundSyncService.instance` & `StudioMailMultiAccountSyncCoordinator` (with guaranteed unregistration on disconnect/dispose) and verified `AppDelegate.swift` against the real iOS Simulator SDK (`swiftc -typecheck -parse-as-library`).

---

## Phase 5 — Productivity MCP Server & Real-World Scale Hardening (Completed 20 December 2026)

- **[x] Read-Only Productivity MCP Tools (`crispoffice mcp --productivity`)**
  - Added 16 bounded, read-only MCP tools in `packages/crispoffice_cli/lib/src/cli_mcp_productivity.dart` (`accounts_list`, `accounts_discover`, `mail_folders`, `mail_list`, `mail_read` with S/MIME & OpenPGP verify/decrypt, `mail_search`, `mail_rules_list`, `calendar_list`, `calendar_events`, `contacts_list`, `contacts_search`, `tasks_lists`, `tasks_list`, `notes_notebooks`, `notes_list`, `notes_read`), opt-in via `crispoffice mcp --root <dir> --productivity` with strict secret redaction and unit + live read-only JSON-RPC 2.0 tests (`mcp_productivity_test.dart` passing live against `mailbox.org` IMAP/CalDAV/CardDAV and all 5 Exchange ActiveSync services).
- **[x] Real-World Scale & ActiveSync CLI Fixes**
  - Raised CLI IMAP `MailTransportLimits` (`maxProtocolLineBytes: 1 MiB`, `maxDiscoveredUids: 100000`, `boundedSyncDiscovery: true`) for large real-world inboxes, wired `maxContacts` through `openContactClient` for fast bounded CardDAV reads, and unified `cliEwsConfiguration` (ActiveSync basic auth + inactivity-lock attestation across CLI Mail, Calendar, Contacts, Tasks, Notes).
- **[x] Opt-In Live Qualification Harnesses for Graph, Google & JMAP**
  - Added ready-to-run opt-in read-only live suites in `packages/quds_mail_transport/test/phase3_live_smoke_test.dart` for Microsoft 365 Graph (`CRISPOFFICE_LIVE_GRAPH_*`), Google (`CRISPOFFICE_LIVE_GOOGLE_*`), and JMAP (`JMAP_URL`/`JMAP_LOGIN`/`JMAP_TOKEN`).
