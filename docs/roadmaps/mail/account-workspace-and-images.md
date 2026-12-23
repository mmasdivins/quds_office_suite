# Mail workspace, remembered sign-in and image rendering

This is the delivery order for the next Mail workspace increments. The
[desktop parity roadmap](desktop-parity.md) tracks wider desktop Mail work.
The [connected account flow](connected-account-navigation.md),
[IMAP credential catalog](remembered-accounts.md), [EWS](exchange-ews.md)
and [HTML reader](html-rendering.md) describe their current implementations.

## Current behavior

- Native Studio Mail can open multiple accounts for each of IMAP/SMTP,
  Exchange, Gmail and Microsoft 365. The account menu in the folder pane
  lists open and configured accounts, including accounts outside the restored
  layout. **Add account** opens provider setup. Each open account retains its
  own folder, query, reader, drafts and Outbox.
- The connected message list remembers the scroll position for up to 12
  recently visited folders per mounted account pane. It restores the first
  visible message by its stable ID when new headers arrive above it. Search,
  filters and selection reset on folder changes.
- Exchange, Gmail and Microsoft 365 keep headers from up to four recently
  visited folders in each connected workspace. Revisiting a folder shows its
  headers during refresh. Message actions wait for a verified update. The
  refreshed first page replaces the cached rows and retains an overlapping
  older tail when the server reports more results.
- During a refresh of an already verified Exchange, Gmail or Microsoft 365
  folder, selecting a message can open its cached body while the server is
  still fetching headers. A message that is not cached yet is fetched over a
  second connection; if that fails, it opens after the refresh. Only a message
  that still belongs to the displayed folder is opened.
- IMAP keeps a header preview for up to four visited folders during the
  connection. The preview holds display data and disappears as soon as the
  server reports a different UIDVALIDITY. Message actions use the newly
  verified page.
- Manual IMAP refresh allows cached bodies to open after SELECT confirms
  the current UIDVALIDITY, while the new headers are still being fetched.
  Messages missing from the body cache are fetched over a second connection,
  or after the refresh if that fails, when their UID is still verified in the
  same mailbox generation.
- Native Studio groups Mail, Calendar, Tasks and [Contacts](contacts.md) in one app-bar menu. Each
  view keeps its own ribbon and account selector. Account Settings lists
  configured routes and supports a startup default per service.
- Calendar defaults to Month and restores the last range chosen from the
  ribbon. Opening an individual day from the month grid keeps the saved range.
- Calendar event details show the source, categories, schedule, recurrence
  and available participant details. Standalone appointments support category
  edits through CalDAV and Exchange. Passive Calendar credential reads leave
  any required Keychain interaction for explicit account actions.
- Calendar and Tasks can use a verified Mail Exchange session while it is
  connected, or reopen a Mail Exchange route with its explicitly saved
  sign-in. Calendar includes the first calendar for newly discovered
  Mail Exchange accounts in its automatic view. The task catalog stores
  neither a duplicate route nor a duplicate password. Verify combined
  operation against a live Exchange mailbox next.
- IMAP/SMTP has a remembered credential catalog. Exchange can save a
  Mail-entered password with explicit consent after a verified sign-in.
  Choose an Exchange account, select its authentication method and use
  **Connect with saved password**. Existing shared Calendar/Tasks routes
  can still reuse their own credentials. The local Mail directory stores
  only routing data and account identity.
- To, Cc and Bcc suggest recent contacts from the active account's retained
  mailbox views, Sent headers, and accepted Outbox records. The composer
  loads a bounded local sample once and filters it as the recipient changes.
  Exchange accounts add the mailbox's contacts and the organization directory.
- The rich reader admits CID images from supported message attachments.
  Remote images require an explicit load action. The host owns the bounded
  request and cancels it when its reader is retired.
- The current reader increment fixes Shift-click and drag-to-scroll at both
  vertical edges in plain-text and formatted messages. Regression tests
  drive mouse and keyboard events and verify that the copied selection
  includes newly revealed text. Formatted messages use their visible
  selection for Command-C and Command-A.

- The composer keeps supported pasted colors, font sizes and links. Drafts
  retain the selected Unicode plain text, HTML, or RTF format. RTF messages
  carry plain-text and HTML alternatives for clients that prefer them.
  To, Cc and Bcc suggest recent correspondents from account-scoped cached
  headers and accepted Outbox metadata.
- The reader shows attachments once in a compact strip with file-level
  actions and Save All. Headers open selectable addresses and clipboard
  actions. Its format chooser offers a bounded, inert RTF projection when
  supplied by the message. Mailbox polling and older-mail loads report
  their active work and any known totals. An idle continuation keeps an
  explicit Load More action.
- Passive mail and account settings reads request no keychain UI and defer
  legacy catalog migration. An explicit unlock can use Touch ID for an
  enrolled encrypted credential vault on an entitled macOS build.

Saved mailbox routes are available in the account selector while the
credential store is opening, locked, or temporarily unavailable. The chooser
reports credential access separately. An already connected shared Exchange
session stays open during a temporary read failure in the same store. Changing
the selected store or revoking the connection's Mail access still retires that
session.

## 1. Image placement and explicit loading

- Render supported CID and admitted external raster images at the HTML image
  position, including within a sentence, a link, a block and a table cell.
  Honor bounded authored width, height, max-width and centering. Preserve
  aspect ratio and fit the reader as it narrows. Inline placement, centering,
  pixel dimensions and percentage width limits are implemented. Keep
  descriptive alternative text when an image is unavailable. Qualify linked
  images and more layout combinations with representative mail.
- Implemented separate commands to load one image or all outstanding images
  in the open message. The reader shows a placeholder while blocked or
  loading. Each failed placeholder shows its reason and offers a retry for
  that URL. Switching to plain text cancels its pending image request. Keep
  authorization scoped to the open message. A future sender override needs an explicit, reversible setting
  and a separate privacy decision.
- Continue to pass only inert HTML and validated bytes to the renderer.
  Keep bounded downloads, deadlines, redirect and destination checks,
  media-type and pixel validation, and navigation cancellation in the host.
  Add safe MIME coverage for linked CID and Content-Location where validated.
  Treat more formats, srcset, backgrounds and complex CSS as separate work.
- Exercise narrow/wide and scaled layouts, transactional tables, broken CID,
  repeated URLs, partial loads, cancellation and parser budgets with offline
  fixtures. Check a representative real mailbox.org receipt/newsletter in
  the installed app when a test account is available.

## 2. Remembered sign-in and account settings

- Implemented Remember, Connect with saved password and Forget on the
  Exchange setup screen. Choose the selected system store, custom keychain,
  encrypted vault or session store. A locked vault uses the existing
  unlock dialog. A storage failure leaves a verified manual sign-in usable.
- Passwords are scoped to the exact HTTPS endpoint, domain, login, mailbox
  address and authentication method. Basic and NTLM can be saved and
  forgotten independently. Manual replacement rotates the saved password
  only after verification and a new opt-in. A write is checked against the
  selected backend and the previously read revision. Forget leaves only a
  non-secret revision so an earlier connection cannot restore the password.
- A Mail-created account can be chosen from the verified directory on the
  Exchange setup screen. Switching to it still requires an explicit Connect
  action. Choosing or forgetting an entry does not remove drafts, server
  mail or the shortcut.
- Opening Mail and listing configured accounts use an already unlocked
  custom keychain. If macOS locked it, **Unlock saved sign-ins** in the
  account menu opens the system prompt. The selected storage and native
  lock policy still govern access.
- Keep provider-specific OAuth handling separate. Persist only permitted
  credential material through the secure store and recover with browser
  authorization on expiration or revocation. Scoped refresh and logout
  affect only the owning account.
- Cover session and restart behavior, keychain/vault lock, backend switches,
  rejected credentials, rotation and cross-account isolation with fake
  credential backends. Qualify against the installed macOS storage backends
  and a real EWS test route separately.

## 3. Simultaneous account sessions and inboxes

- Native Studio uses account identity for tabs. Selecting the same saved
  account focuses its existing tab, and manual sign-in reserves the same
  identity before authenticating to keep a second tab from acquiring its
  connection or draft owner. Extra tabs can close after saving and releasing
  their account. A cloud sign-in completion stays with its original tab.
- The sidebar account menu scrolls within its popup. There is no per-provider
  limit on open accounts.
  Resource use grows with connected accounts. The saved account directory and
  IMAP credential catalog still hold up to 100 and 20 entries respectively.
  IMAP owns the inbox, and SMTP provides outgoing delivery for that account.
  Different SMTP routes for an identical IMAP mailbox share its inbox identity.
- The inactive tab does not accept keyboard commands or issue scheduled IMAP
  polls. Hiding an armed Outbox pauses its schedule. Returning preserves its
  saved deadline and requires explicit Resume. An operation already dispatched
  still records its outcome under the original account.
- Native Mail restores saved inbox tabs in their previous order and selects
  the last active saved account. The layout stores only local account IDs.
  Removed accounts are skipped. Additional restored tabs initialize on first
  selection. Reconnect from each account’s setup with its existing saved
  sign-in or provider authorization.

- Continue extracting reusable account-owned session and subscription logic
  from the native host. Add more than one folder tab per account and share
  that account's session across those views. Keep independent navigation state
  for each folder view and preserve drafts when closing it.
- Bound work across accounts. Prioritize visible folders, pause idle work,
  apply per-provider rate limits and retry/backoff, and cancel retired
  requests. Keep one bounded synchronization schedule per account and
  refresh shared views from repository events. Resume visible sessions
  after offline periods or sleep with independent status per account.
- Preserve exact account attribution for sending, reply, move, drafts and
  Outbox, even if a different tab becomes active mid-operation. Extend
  restoration to per-account folder views once they exist. Protect uncertain
  sends and pending journal entries through logout, account removal and shutdown.
- Test race cases with concurrent fake IMAP and EWS sessions and native
  UI tests. Installed acceptance opens mailbox.org (IMAP for the Inbox,
  SMTP for sending) and Exchange EWS, switches repeatedly without
  reauthentication, verifies isolated selections and drafts, and confirms
  that an offline or disconnected account leaves the other Inbox usable.

## 4. Unified Inbox and everyday parity

- The account menu now opens a Unified Inbox. It combines the recent Inbox
  pages held by connected account tabs, sorts by message date, and keeps each
  row tied to its source account. Its coverage dialog shows each loaded count,
  last successful check, older-history availability, and refresh failures.
  Refresh checks the connected accounts in sequence and keeps the last successful
  rows on partial failure. The reader opens saved bodies through the source
  account's cache. Opening the source account preserves its existing folder,
  reader and draft.
- **Load saved Inbox messages** reads chronological local pages from the
  connected accounts' Inbox folders. It combines saved browse windows and
  durable sync memberships, skips duplicate rows, and uses the existing
  account cache to open saved bodies. Each request releases up to 50 saved
  rows in date order across all connected accounts. A bounded lookahead per
  account keeps slower or failed reads from pushing older rows ahead of newer
  ones. If a local read fails, previously released rows stay visible and the
  next click retries the failed read. The view holds up to 1,000 saved headers
  per account. The coverage dialog reports saved-history progress separately
  from server checks.
- **Include offline accounts** adds locally known disconnected accounts to
  the scope of **Load saved Inbox messages** for the current Unified Inbox.
  The same global paging covers connected and offline sources. Offline reads
  use short cache leases and never start provider sign-in. Existing IMAP and
  Gmail caches can resolve their protocol Inbox IDs. EWS and Microsoft 365
  caches need an Inbox saved by a build that records the verified folder ID.
- **Conversations** groups loaded Unified Inbox messages across connected
  and offline accounts using explicit reply headers. The conversation picker
  shows each message's account and opens its own cached copy. It works over
  the loaded pages, with normal Inbox paging available to load older replies.
- While Unified Inbox is open, each connected account keeps its own Inbox
  check interval and opt-out. Due checks run one at a time alongside the
  aggregate's manual refresh and update its recent rows. Leaving the view
  drops queued checks. Account panes resume their existing polling when
  selected, and offline accounts continue to use local cache reads.
- **Open in account** hands a connected Unified Inbox selection to the exact
  owning account and opens its verified Inbox row for normal message actions.
  It can refresh the newest Inbox page once when the row is outside the
  current window. Offline selections can open the account separately.
- Unified Inbox's message-actions menu changes read and flagged status on a
  verified row in its connected source Inbox. It uses the account's existing
  command journal and updates the aggregate on confirmation. Messages outside
  the verified source window use **Open in account** for a foreground check.
  Continue with older-window handoff and source-scoped move, archive and delete.
- Exchange drafts can be
  [continued in other programs](multiple-drafts.md#drafts-in-the-mailbox-exchange).
  Follow with drafts for the other providers, Sent reconciliation, provider tags and rules,
  shared and delegated mailboxes, aliases, and scalable offline retention.
  Preserve local conflict and uncertain-send recovery and qualify capabilities
  separately per provider. The wider desktop roadmap tracks calendar,
  signatures, security and distribution work.
