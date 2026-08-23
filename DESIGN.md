# RetroHive for iOS — design

A companion app for a RetroHive instance. Not a second catalogue: the same one, in a pocket,
where the collection actually is.

**This document is the original proposal, kept for its reasoning rather than as a description of
the app.** Most of what it describes is built. The offline half is not: there is no local store,
no sync engine and no write queue, and `README.md` has the current picture. Anything below about
GRDB, an App Group container, queued writes or "every screen reads Local" describes a design that
was removed rather than one that exists.

It is kept because the *questions* it works through - what happens to an edit made twice, which
side wins, what a stale read costs - are the ones anybody bringing offline back would have to
answer again.

---

## What it is for

Three situations, in order of how often they happen:

1. **Standing in front of a shelf**, wanting to know whether you already have this. The answer
   has to arrive in under a second and be right when there is no signal — a flea market
   basement has neither Wi-Fi nor patience.
2. **Adding what you just bought**, on the way home, with the box in your hand and a camera.
3. **Looking something up** — what a machine has fitted, what a game came with, what you paid.

Everything else belongs on the web interface. Arranging the category tree, managing members,
configuring metadata sources: those are jobs for a keyboard, and building them twice is how
both get worse.

## Shape of the app

Four tabs, because the questions above do not nest inside each other.

Search was the fifth. It is not a tab any more: Browse carries the field at the top of the list,
and a tab that opens the same search over the same rows is a second door to one room.

```
┌──────────┬──────────┬───────────┬──────────┐
│ Browse   │   Add    │ Locations │ Account  │
└──────────┴──────────┴───────────┴──────────┘
```

**Browse** — the library you are working in, as a grid of covers or a list. Filter by machine,
by kind, by what is fitted where. The same filters the web browser has, because somebody who
learned one should not have to learn the other.

**Add** — a camera first, everything else after: photograph the box, type the title, pick the
library and the branch, save.

Barcode scanning is here after all, which this document argued against: most of what the
catalogue holds predates barcodes, and a feature that works on a 1994 Mega Drive box and nothing
on an Amiga shelf did not look worth a camera permission prompt. Two things changed the answer.
The prompt is already asked for, because photographing a box needs it. And the useful question
is not "catalogue this" but "do I already have this", which a scan answers in a shop before the
form is ever opened.

**Locations** — as they are at home. What is in the study, what is on the third shelf,
what is lent out and to whom.

**Account** — which instance, which library is the working one, what is queued, and the sign-out.
For an administrator it also holds users, libraries, instance settings, the log and the
maintenance jobs — which this document sends to the web interface. The line it draws is right in
spirit: arranging a category tree is a job for a keyboard. But reading the log and running a
repair are things you do while standing next to the machine that is misbehaving.

The library switcher is a menu in Browse's own title bar, not a tab. A tab per library reads well
with three and not at all with one, and one is the common case.

### One screen worth drawing

The entry, because it is where most of the time goes:

```
┌─────────────────────────────────────────┐
│  ‹ Amiga 2000                        ⋯  │
│  ┌───────────────────────────────────┐  │
│  │            photograph             │  │   swipe for the rest
│  └───────────────────────────────────┘  │
│  Commodore · 1987 · machine             │
│  Study › Shelf 2 · owned                │
│                                         │
│  FITTED INSIDE                          │
│    BigRAM 2008          W.A.W. 1992  ›  │
│    MNT ZZ9000           MNT 2019     ›  │
│                                         │
│  SPECIFICATION                          │
│    Processor      Motorola 68000        │
│    Memory         1 MB chip             │
│                                         │
│  NOTES / HISTORY / DOCUMENTS            │
└─────────────────────────────────────────┘
```

What is fitted inside comes first because that is the thing a spreadsheet cannot do, and the
reason this catalogue exists.

## How it talks to the server

The API is already there and this design adds nothing to it. Everything below is an endpoint
that exists today.

```mermaid
sequenceDiagram
    participant A as iOS app
    participant S as RetroHive

    A->>S: POST /api/v1/auth/login  {username, password, device_name}
    S-->>A: {token, token_type: Bearer, expires_at}
    Note over A: token to the Keychain, never to UserDefaults

    A->>S: GET /api/v1/sync            (first run: everything)
    S-->>A: items, images, categories, platforms, companies…

    loop when opened, and on pull-to-refresh
        A->>S: GET /api/v1/sync?since=2026-08-02T04:00:00Z
        S-->>A: what changed, and what was deleted
    end

    A->>S: POST /api/v1/items          (queued while offline)
    A->>S: POST /api/v1/items/{id}/images
```

### More than one instance

An account belongs to an instance, not to the app. That is a small decision with a long tail,
so it is made now rather than retrofitted:

```
  Instance ──┬── address        https://retrohive.example
             ├── token          in the Keychain, keyed by instance
             ├── account        who you are there
             └── its own copy   items, images, categories, sync cursor
```

Every local row carries the instance it came from, and every query is filtered by the active
one. Retrofitting that column later means rewriting every query in the app and migrating a
database on somebody's phone — an afternoon now against a week and a bug then.

The switcher lives in **Account**, not in a tab bar: it is a rare action, and one that changes
what every other screen means. Nothing is shared between instances — not the sync cursor, not
the outbox, not the image cache. Two instances that both have an "Amiga 500" have two entries,
because they are two collections.

### Authentication

`POST /api/v1/auth/login` with a device name, which is what appears under **App access** on the
web interface, so a lost phone can be revoked by name rather than by guessing. The token goes
in `Authorization: Bearer …` on every later call, and into the Keychain — not UserDefaults,
which is a plist anybody with the backup can read.

**Or a pasted token.** The first screen offers both: an address with a username and password,
or an address with a token issued under **App access** on the web. Some people would rather not
type a password into an app they did not build, and on a shared instance the token is the
better answer anyway — it can be revoked without changing anything else. Both end in the same
place, a token in the Keychain; the app does not keep the password.

### Which library you are working in

**The phone keeps its own, and so does every other device.** It is stored locally, not on the
server, and sent explicitly as `library_id` on every write.

That is not a workaround: a token request carries no browser session, so the web interface's
working library never applied to it in the first place. Making it explicit means the phone can
sit on the shelf you are standing in front of while the desk stays on whatever it was doing,
and a second phone can be somewhere else again.

### What the app may change

Entries, and only entries.

| | |
|---|---|
| Browse, search, read | everything |
| Create, edit, delete | software titles, machines, peripherals |
| Photographs | add, reorder, remove |
| Loans, condition, notes, prices | yes |
| Categories, models, companies, locations, platforms | **read-only — pick from what is there** |
| Libraries, members, metadata sources | not at all |

The API agrees with this shape already: creating an entry takes **ids** for its category,
model and maker, not names, so the app can offer what exists and cannot invent structure by
accident.

Which leaves one honest gap. Buying a card from a maker the catalogue has never heard of, in a
car park, the app cannot add the maker. It saves the entry without one and says so — *"the
company can be set on the web"* — rather than refusing the entry or silently dropping the name
somebody typed. A field that quietly discards what you wrote is worse than one that is not
there.

**Deleting is allowed**, and the server's rules come with it: something fitted inside a machine
cannot go until it is taken out, and the app shows that refusal as it arrives rather than
predicting it. Photographs go with the entry, and the confirmation says so, because on a phone
that is one tap from a mistake.

### Sync

`GET /api/v1/sync?since=…` returns what changed and, separately, what was **deleted** — the
tombstones exist for exactly this, so a local copy does not keep showing an entry that is gone.

The local store is the truth the app reads from. The network is how it gets updated. That
order matters: every screen renders from SQLite, so the app works whole on a train, and a
failed request is a banner rather than an empty screen.

### Writing while offline

Changes go into an outbox and are sent in order when there is signal. Two rules, both learned
the hard way by every offline app:

- **A photograph is not lost because the upload failed.** It lives in the outbox until the
  server has it.
- **The server wins on conflict, and says so.** If an entry changed on both sides the app keeps
  the server's copy and shows what it discarded, rather than silently choosing.

### Metadata lookup, which this once said it would not do

It does. `GET /api/v1/metadata/search` and `POST /api/v1/metadata/apply`, field by field, with the
same "take this one" review the web offers — because the reason not to was that choosing between
nine sources is a desk job, and the answer to that is a screen that shows what each one said rather
than a platform that cannot ask.

The offer is not made everywhere. Sources are switched on per branch of the category tree and
inherit downward, so `can_look_up` comes on the entry and the button appears only where somebody
would answer — a branch nobody is asked about must not offer to ask.

### What the app does not do

- No editing of the category tree, models, companies, locations, libraries, members or
  metadata sources. They are offered to pick from and nothing more.
- No editing of what a *source* is asked about. Which branches a provider answers for is decided
  in the category editor on the web, where the branches are.
- No second copy of the access rules. The server decides; the app reflects what it is told and
  greys out what a token cannot do.

## Technical shape

| | |
|---|---|
| Language | Swift 5.9, SwiftUI |
| Minimum | iOS 17 |
| Local store | SQLite via GRDB, in an App Group container |
| Networking | URLSession, async/await, no third-party client |
| Images | Cached to disk by URL, thumbnails from the server |
| Auth | Keychain, `kSecAttrAccessibleAfterFirstUnlock` |
| Testing | XCTest against a recorded fixture server |

No dependency that is not doing real work. An app of this size does not need a networking
library, and every one of them is a thing to update when Apple changes something.

## Order of building

1. **Sign in, sync, browse.** Read-only, offline, correct. If this is not pleasant nothing else
   matters.
2. **Search.** Local, instant.
3. **The entry screen**, including what is fitted inside.
4. **Editing an existing entry**, online only — the smallest possible write, and the one that
   proves the token, the permissions and the conflict rule before an outbox hides any of them.
5. **Add**, with the camera.
6. **Offline writes and the outbox.**
7. Shelves, loans, statistics.

A second instance should be added at step 1 and left there — an app that has only ever seen one
instance grows assumptions about there being one, and they are found at step 6.

Each step should be usable on its own. A half-finished app that browses correctly is worth
more than a whole one that syncs badly.

## Decided

1. **Certificates.** Real ones, from Let's Encrypt. No trust-on-first-use, no pinning, no
   exception in the app's transport security — a self-signed instance is out of scope until
   somebody has one. This removes the ugliest screen in the design.
2. **What is held locally.** Thumbnails for everything, full images fetched when an entry is
   opened and evicted oldest-first above a cap. The database is small; the photographs are not.
3. **Several instances.** Supported from the first version, as above.
4. **Barcodes.** Skipped. The endpoint exists when the collection grows a shelf of cased
   console games.
5. **Signing in.** Both: a username and password, or a token pasted from the web.
6. **The working library is the device's own**, kept locally and sent explicitly.
7. **Entries are read-write; structure is read-only.** Software titles, machines and
   peripherals can be created, edited and deleted from the phone. Categories, models, companies
   and locations are picked from, never made.
8. **Widgets.** Not now. One decision is taken for them anyway: the SQLite file lives in an
   **App Group container** rather than the app's own documents directory. A widget cannot read
   the second, and moving a database somebody already has is a migration nobody enjoys. It
   costs a line today.

## Still open

- **What an entry looks like while it is queued.** An outbox needs a visible state — a badge, a
  greyed row, something — and it is worth drawing before it is built, because "did that save?"
  is the question an offline app is judged on.
- **How much of the shelf hierarchy to show on a phone.** Locations nest four deep in a house;
  a phone screen does not.
