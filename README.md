# RetroHive for iOS

A companion app for a RetroHive instance: browse a collection, edit it, and scan barcodes
standing in front of a shelf. Swift, SwiftUI, no dependencies. MIT — see "Licence" below for
why that differs from the server's GPL.

## How it talks to the server

Every screen reads the API. There is no local database and no sync: the app holds a token and
asks the engine for what it needs, when it needs it.

```mermaid
sequenceDiagram
    participant App
    participant S as retrohive-core (the engine)

    App->>S: POST /api/v1/auth/login {username, password}
    S-->>App: {"data": {"token": "..."}}
    App->>App: token kept in the Keychain, one per instance signed in to

    App->>S: GET /api/v1/items?library_id=…  Authorization: Bearer <token>
    S-->>App: {"data": [...]}

    App->>S: PATCH /api/v1/items/{id}  (an edit)
    S-->>App: {"data": {...}}
```

### Drafts, batch scanning, and offline browsing

Close the add form to keep a draft, then reopen it in the same library and section to
continue. Drafts are stored on this device with their selected photos. A compatible engine
can resume an interrupted create or upload using the original operation key. Older engines
still use a library or photo check before retrying an uncertain save.

Choose **Batch scan** from the barcode menu to collect codes without closing the camera.
Set a default platform, category, location, and condition for the batch, then review and
override them per item. For a known barcode, compare the existing copies by library,
location, and condition before opening one, adding another copy, or skipping the scan.
The saved queue belongs to the current account, library, and section.

Previously loaded shelf pages and opened entry details can be shown when the connection fails.
Search saved shelf entries by title or barcode and check the number of entries searched.
The app shows the saved timestamp and removes that account's browsing cache on sign-out.
Offline browsing is read-only. Live search, new saves, and uncached details need a connection.

### Checklists, matching, labels, and bulk edits

- Open **Set completeness** on an item to define its expected parts and mark what is present.
  Use **Missing parts only** in the catalogue filters to find incomplete sets. This feature
  requires an engine that supports set completeness.
- Open the scanner from the catalogue. A product barcode shows separate wishlist, owned,
  and other matches, including the condition of each owned copy.
- Use **QR label** on an item or **Location labels** in the catalogue actions menu. Print a
  4 × 2 in label or share its PDF. Scan the label in RetroHive while connected to the same server.
- Choose **Bulk edit** in the catalogue actions menu. Select editable entries from the
  loaded results, choose a location, status, or tags to add, and review the preview before
  applying changes. Each entry is reported individually if the batch partially succeeds.

### Shelf checks, moves, loans, and activity

- From **Catalogue actions**, open **Shelf Check**, pick a location, and scan item labels or
  barcodes. Review the owned entries that are accounted for, missing, on loan, or filed
  elsewhere. Select any location corrections you want to apply.
- In **Quick Move**, choose or scan a destination label, scan the entries to move, and
  review the proposed moves before applying them. Review outcomes individually or undo
  eligible moves together.
- On an item, use **Loans and returns** to record a borrower, an optional due date, or a
  return. An active loan is shown on the item and excluded from a shelf check's missing list.
- **Activity history** records changes made through the catalogue API to location, status,
  condition, tags, and set checklists, as well as loan and return events. Undo checks the
  affected fields on the server before restoring them. The bulk edit and move results also
  support per-entry undo across the batch.

These workflows require a Core server that advertises shelf activity support.

### Resuming checks and managing the library

- Use **Pause** during Shelf Check to keep scans, unresolved matches, and the original
  shelf snapshot on this device. Open Shelf Check in the same library to resume. The app
  flags changes to the recorded locations or loan status before offering corrections.
  **Finish** clears the saved check.
- **Library loans** groups active loans into overdue, due within seven days, and other.
  The menu on a loan lets permitted users record a return or extend the due date.
- **Library activity** filters by item, person, type, or batch. Open a past batch to review
  its entries and undo the changes that still match their recorded results.
- **Print label sheet** combines item and location labels on A4 or US Letter paper.
  **Find and reprint label** searches by title, catalogue number, or an exact item ID
  prefixed with #. The existing QR code is reused.

### Offline checks, reminders, and saved views

- **Download for offline use** prepares a selected shelf and the library’s owned-item
  scan index. You can scan from the download, queue unknown codes, and reconnect to
  review before applying moves. **Completed checks** keeps dated reports on this device
  and compares each check with the previous one for the same location.
- In **Print label sheet**, select a pre-cut or custom layout and set the first occupied
  position in row order. Print at actual size on matching stock.
- In **Library loans**, choose a reminder one or three days before the due date. Snooze
  from the dashboard or notification. Reminders are local to this device and reconcile
  with other clients’ loan changes when the app or dashboard refreshes.
- Use **Saved views** in the catalogue filter menu to name and reopen a set of filters.
  Views are stored on this device per library and catalogue section.

## Building it

```
make project   # xcodegen, after editing project.yml
make test      # the iOS test suite
make run       # boot a simulator
```

`BUILD.md` has the rest — connecting to a device, the icon variants, signing.

## Licence

MIT, not GPL like the server — the App Store's distribution terms are not compatible with the
GPL. See `LICENSE`.

## Support

RetroHive is free software and stays that way. If it saves you an afternoon of
spreadsheet work, it keeps the coffee going:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/R7P325M7NE)

## Releasing

See [RELEASING.md](RELEASING.md).
