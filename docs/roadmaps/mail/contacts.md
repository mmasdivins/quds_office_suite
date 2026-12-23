# Contacts

Contacts is a view beside Mail, Calendar and Tasks in the app-bar menu. The
first version works with Exchange Server (EWS).

## Everyday use

- The list shows the mailbox's own Contacts folder. Searching filters names,
  companies, addresses and phone numbers on the device while typing.
- **Search the organization directory**, or Enter in the search field, looks for
  people on the server. They can be opened, written to and added to the contacts.
- **New contact** and **Edit** cover first, last and display name, company, job
  title, three e-mail addresses and three phone numbers. The display name
  follows the first and last name until someone enters a different one.
- **Write mail** opens Mail and starts a message to that address as soon as a
  mailbox is connected. Going to another view first drops the request.
- **Delete** asks first and moves the contact to Deleted Items.

To, Cc and Bcc in an Exchange account suggest people from recent mail first,
then contacts. With three or more characters and a short pause in typing, people
from the directory follow, unless the list is already full.

## Accounts

Contacts uses the same connections as Calendar and Tasks: a connected Mail
Exchange session, a Mail Exchange account with a saved sign-in, or an Exchange
account from Connections. It never asks for keychain access by itself. With more
than one account, a selector switches between them.

## Changes on the server

- An edit sends only the changed properties. Notes, postal addresses, pictures,
  categories and everything else Exchange stores stay as they are. The name that
  Outlook sorts by follows the new name unless it was set separately.
- Before a change or deletion, the current version is read. If the contact was
  changed elsewhere, nothing is sent and the entered text stays in the editor.
- After an unconfirmed change, the app says so and asks for a refresh instead of
  sending it again.

Contacts and directory results are kept in memory only.

## Next

1. Try it against a real Exchange mailbox. The tests use a simulated server.
2. Additional contact folders and distribution lists, which are not shown yet.
3. Notes, postal addresses and birthdays.
4. Contacts without a connection.
5. CardDAV, Google People and Microsoft Graph.
