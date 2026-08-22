# Building and running it

There is no `.xcodeproj` in this repository. Xcode generates that file, a change to one is
unreadable in a diff, and it names your paths and team id — so what is kept here is the source,
and you make the project once in about five minutes.

A Swift package **cannot** produce an iOS app: no Info.plist, no entitlements, no simulator
target. So the app is an Xcode target and everything else is a library it uses.

## The short way

```
brew install xcodegen        # once
make open                    # generates the project and opens Xcode
```

Then ⌘R, with any simulator selected.

`make build` and `make test` do the same without opening Xcode, which is quicker when you only
want to know whether it compiles.

Neither names a phone. `make build` asks for the simulator SDK rather than a device, so it
works on a machine with no simulators installed; `make test` needs something to run on and
takes the newest iPhone you have. Name one to override it, and `make destinations` lists what
is installed:

```
make test SIM='iPhone 17 Pro'
make test SIM='iPad Air 11-inch (M4)'
```

For a real phone rather than a simulator, see **Putting it on a phone** in
[README.md](README.md). Signing needs a team, and a team id is the one thing that cannot live in
`project.yml`, so it is passed as `make device TEAM=...` instead.

The project file is generated from `project.yml` and is not in the repository: Xcode rewrites
it constantly, it names your paths and team id, and a change to one is unreadable in a diff.
Regenerate it whenever files are added — `make project` — and never edit it by hand, because
the next generate discards that.

## The long way, without xcodegen

1. **Xcode → File → New → Project → iOS → App.**
   - Product name: `RetroHive`
   - Interface: **SwiftUI**, Language: **Swift**, Storage: **None**
   - Save it *beside* this folder, not inside it.

2. **Delete** the `ContentView.swift` and `RetroHiveApp.swift` that Xcode made. This
   repository has its own.

3. **Drag in** `App/` and `RetroHive/` from this folder, with **Add to target: RetroHive**
   ticked.

4. **Add GRDB.** File → Add Package Dependencies…
   ```
   https://github.com/groue/GRDB.swift
   ```
   Up to Next Major from `6.29.0`. Add the **GRDB** product to the app target.

5. **Deployment target: iOS 17.**

6. **⌘R.**

## The App Group

Neither path adds it, and nothing needs it yet: without the group the database falls back to
Application Support and the app works exactly the same. It is what a widget will need, and the
file is put there from the first version so that nobody has to migrate a database off somebody
else's phone later.

To add it: target → Signing & Capabilities → **+ Capability** → App Groups →
`group.se.retrohive`. That needs a signing team, which is why it is not on by default — the
simulator does not need one.

## Signing in from the simulator

The simulator shares your Mac's network, so a public address works as it does in Safari:

```
https://retrohive.example
```

Username and password, or a token from **App access** on the web.

### Against a server on your own machine

`localhost` in the simulator means the simulator, not your Mac. Use the Mac's address on the
LAN — `http://192.168.1.20:8080` — and, because that is plain HTTP, add an exception in the app
target's Info tab:

```
App Transport Security Settings
  └── Allow Arbitrary Loads   YES      ← development only, remove before shipping
```

Nothing is needed for a real Let's Encrypt certificate.

## Tests

```
make test
```

They decode JSON captured from a live RetroHive rather than fixtures written beside the code,
so they fail if the API changes shape — which is the whole point of them.

`swift test` does not run these: they need the iOS toolchain, and `Package.swift` describes the
library rather than the app.

## What to expect on the first build

It compiles and the tests pass. What it had never done until then was *run*, and two things
turned up the first time it did:

- **The Keychain refused to store anything** — every save came back `-34018`,
  `errSecMissingEntitlement`. The iOS keychain decides what an app may read from its
  entitlements, and this project asked Xcode not to sign the app at all, so it was built with
  none. It signs ad-hoc now, against `RetroHive.entitlements`. No team and no account are
  needed for that.
- **A pasted token failed to decode.** `/auth/me` answers with the user *and* the token, and
  the client decoded `data` as a bare user. `MeResponse` is the shape the server actually
  sends, and there is a test for it now.

Both were the kind of thing only running finds: neither stops the compiler, and neither shows
up in a decoding test written from the same understanding as the code.
