# RetroHive for iOS

A companion app for a RetroHive instance: browse a collection offline and search it standing in
front of a shelf. Swift, SwiftUI, GRDB for the local copy. MIT — see "Licence" below for why
that differs from the server's GPL.

## How it talks to the server

Everything the app shows comes from its own local database, kept true by a sync — the app
almost never blocks on the network to show a screen.

```mermaid
sequenceDiagram
    participant App
    participant Local as Local store (GRDB)
    participant S as retrohive-core (the engine)

    App->>S: POST /api/v1/auth/login {username, password}
    S-->>App: {"data": {"token": "..."}}
    App->>App: token kept in the Keychain, one per instance signed in to

    loop periodic / pull-to-refresh
        App->>S: GET /api/v1/sync?since=<cursor>  Authorization: Bearer <token>
        S-->>App: {"data": [...changes], "meta": {"cursor": "..."}}
        App->>Local: apply changes, including deletions
    end

    Note over App,Local: every screen reads Local, not the network

    App->>S: PATCH /api/v1/items/{id}  (an edit)
    S-->>App: {"data": {...}}
    App->>Local: write the confirmed result back
```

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
