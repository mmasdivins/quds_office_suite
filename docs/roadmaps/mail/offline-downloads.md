# Explicit offline downloads for synchronized mail

This increment builds on [durable folder synchronization](durable-sync.md).
Synchronized headers now have a direct path to retained message content, so a
user can prepare mail for offline reading without first finding every message
in the separate foreground browser. Native IMAP, Exchange EWS, Gmail and
Microsoft 365 share the same download runner and owned local cache.

## User workflow

1. Connect an account, select a folder and open **Offline mail**. Use **Save
   message list** to keep subjects, senders and dates or **Update saved list**
   to refresh them. Opening the dialog or selecting an existing copy reads
   local state only.
2. Choose **Download messages on this page** for bodies and attachments, or
   **Download this message** when the selected message has no offline copy.
   The **About offline mail** button explains the scope, limits and how to
   continue.
3. Read the downloaded, already saved and remaining counts. Close the dialog
   or press **Esc** to return to the mailbox while explicit downloads continue.
   Each account keeps one pending page or message. **Stop** removes the pending
   request and keeps saved messages. **Resume download** retries a paused
   request. A reconnect or restart resumes saved requests after sign-in.
4. Open **Offline settings and storage** for the selected account's copy
   policy and storage caps. From **Cached mail**, existing downloaded bodies
   and attachments remain accessible without credentials or a provider.

Ordinary inbox refresh belongs in the live workspace. While the provider checks
for changes, keep the current folder tree, list, selection and already opened
body on screen. Show refresh activity near the list and preserve the last valid
view if a request fails. Neither reading an offline copy nor downloading one
marks the message as read.

Offline mail reports how many entries in the saved folder list have a locally
readable message. Coverage counts refer to the committed list and its exact
message identities. New cached copies preserve the inert RTF alternative
alongside plain text and HTML when the message contains it.

IMAP, Exchange EWS, Gmail and Microsoft 365 let each folder inherit the
Inbox default, use manual downloads, or download from the last 30, 90 or 365
days or all dates.
Rules survive restart and share the account's enable switches and quotas.
A configured rule considers the captured browse window (up to 1,000 loaded
headers), skips existing bodies, and saves up to 100 messages per pass. The
Inbox default saves the newest 100 loaded messages in one pass. Background
copies use the same size limit as opening a message. A message the server
cannot deliver is skipped and tried last in the next pass.
The age filters use the sent date. Undated messages are eligible under All
dates. A rule applies
on the next connected browse or refresh of that folder. Automatic downloads
respect server retry delays and pause briefly after a network failure.
The connected Exchange and cloud workspace can continue the next batch from
its current captured window after a successful Inbox check, even when the
Inbox has no new headers. Gmail and Microsoft 365 use a separate read
connection under the connected account's OAuth session. Account settings
show the last verified Inbox check per account, including after reconnect,
and indicate a failed check without losing that timestamp.

The live message-list footer shares space with the load-more control. It
shows explicit download progress, automatic caching, or a retry deadline.
When idle it shows readable bodies over headers in the synchronized folder,
with exact counts in the tooltip. Live header fetches take priority in the
same footer.

For an explicit date range or All dates, IMAP, Exchange EWS, Gmail and
Microsoft 365 discover older messages after a successful Inbox check or
same-folder refresh. Each pass handles the open folder and up to one other
configured folder. The other folders take turns and can be downloaded even
when they have never been opened in the current connection. Saved rules apply
to folders in the connected account's mailbox list.

Each folder pass can commit up to 24 headers and try up to four missing bodies.
The date range controls which bodies are downloaded. The sync checkpoint and
body scan position resume after reconnect or restart. Completed bodies are
skipped, and changing a folder's age rule resets its body scan position.
Switching folder or opening the explicit Offline Mail workflow retires the
current history pass. The browse window and open reader keep their own state.
IMAP history opens a separate connection for each request and checkpoints
bounded UID ranges, including empty ranges in sparse folders. The transport
checks UIDVALIDITY before reading bodies and reconciles a changed generation
through the existing sync store. Recent IMAP messages still get the normal
saved-window prefetch when opening or refreshing a folder.

Explicit requests save only the account, synchronized folder and bounded
list of local message IDs. On resume, the app resolves those IDs in the
current synchronized membership and skips intact cached bodies. The
connected account owns the read connection and the job. A stopped request
cannot save a late response.

## Bounded and recoverable behavior

`MailBodyDownloadRunner` is a reusable pure-Dart core API. Its immutable input
contains at most 100 distinct local/remote message identities in one mailbox.
The run freezes this list, rejects cross-account/mixed-provider/mixed-IMAP-
generation inputs, and uses one session lease throughout. A provider result
must match the exact requested remote identity before it is rebound to the
canonical saved-header ID. The existing `studio-mail-cache-v1` encoding stays
unchanged.

Every message goes through the provider's existing MIME read budget: by
default 32 MiB raw, 32 MiB decoded payload, 8 MiB selected body text, 16 MiB per
attachment and 128 attachments, with the existing parser nesting/header/node
limits. The runner also verifies actual returned payload sizes. A Studio run
retains at most **64 MiB** of original raw bytes plus selected UTF-8 body/HTML
text and decoded attachment content. Metadata and database overhead remain
subject to the separate repository quota. This is a retained-content limit,
not a claim about exact network transfer or peak memory usage.

When the remaining run allowance cannot fit the next complete message, the
run pauses without saving a partial body. A subsequent explicit request skips
the saved prefix. A single message that exceeds the entire allowance reports
a quota failure; another message can be selected independently. Provider,
authentication, identity and storage failures stop further requests and retain
previous successes. There is no automatic retry. Reports retain acknowledged
commits even if cancellation arrives immediately afterward.

`StudioMailBodyDownloadCache` adapts the existing exclusively owned repository.
Its successful save atomically retains raw/body/attachment payloads, checks the
lease inside the transaction, and leaves drafts, Outbox records and synchronization
checkpoints intact. No schema migration or second repository owner is required.
Cache hits require a complete, exact-identity snapshot. Missing bodies remain
explicit; header counts never claim complete offline content coverage.

Account retirement, a replaced synchronized membership, dialog disposal or Stop
invalidates outstanding work. Paging and synchronization cannot race an active
download in the dialog. IMAP fetches retain their UIDVALIDITY checks and
`BODY.PEEK[]` behavior. EWS/Gmail/Graph keep their provider-owned identities and
complete-MIME checks; partial parsing is never presented as a retained success.

## Native Quit and draft preservation

The same intake included a native-menu change that directly popped Mail and
its dialogs. Native Quit now requests each route's guarded closure and waits
for an accepted transition to dispose before advancing. The composer therefore
saves the latest edit before its account owner closes, including an edit made
before the autosave timer fires. A pending or failed save keeps the composer
open and refuses native window closure. Once the save completes, Quit can be
requested again; a failed save remains retryable. No force-pop bypasses its
save guard.

## Qualification and next increments

The [local work record](../../validation/mail-offline-retention-20261121/README.md)
records the exact source checkpoints, captured branch intake and executed
tests. Live-provider credentials and installed-device acceptance remain separate
qualification work; deterministic provider seams do not establish them.

Connected Mail offers [indexed search across saved folders](indexed-search.md).
It reports index coverage separately from matches and links each result to its
observed folders and retained content.

The implemented paths cover local browsing, explicit offline downloads and
bounded Inbox downloads while using the app. Continue with these acceptance
items:

1. Consolidate the separate foreground/synchronized paths into the reusable
   `QudsMailWorkspace`, retaining current account/folder authority, selection,
   error states and reader/composer ownership.
2. Extend the [Unified Inbox](account-workspace-and-images.md#4-unified-inbox-and-everyday-parity)
   from globally paged saved Inbox history and loaded cross-account
   conversations, exact account handoff, and direct read and flag actions to
   source-scoped membership commands. Extend indexed words to
   attachment text and multi-account search.
3. Extend the existing command journal to move/archive/delete with
   provider-specific destinations and uncertain-outcome recovery.
4. Continue server Drafts conflicts, signatures/templates, rich composition,
   undo/delayed sending, rules/categories and Office attachment workflows.

Offline retained content is a deliberate prerequisite: Thunderbird distinguishes
header synchronization from downloaded content needed for offline reading and
body search; Outlook documents scoped offline storage and offline workflows.
eM Client's mail capability list informs the later organization/composition work.
Official comparison sources checked 21 November 2026:

- [Thunderbird IMAP synchronization](https://support.mozilla.org/en-US/kb/imap-synchronization)
- [Outlook offline workflows](https://support.microsoft.com/en-gb/outlook/getstarted/how-to-work-offline-in-outlook-for-windows)
- [eM Client email features](https://www.emclient.com/features-email)

The dependency order is a Quds engineering choice. Provider/edition differences
remain explicit; no comparator defines a universal identical feature set.
