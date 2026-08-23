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

### It does not work offline

Said plainly because this file used to say the opposite. It described a GRDB local store kept
true by `GET /api/v1/sync`, and every screen reading that store rather than the network — which
was true once and has not been for some time. `Package.swift` records why the dependency went:
the app reads everything live, so there was nothing left to store.

The engine still serves `/api/v1/sync`, so the half that is hard is already built. Nothing in
this client uses it. If offline browsing comes back, this section is the first thing to change,
and this paragraph is here so the next person finds out from the README rather than from a shop
with no signal.

## Building it

```
make project   # xcodegen, after editing project.yml
make test      # the decoding test suite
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
