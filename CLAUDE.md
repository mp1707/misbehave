# misbehave

iPhone app for couples. Two people link their iPhones and give each other points: +1 when something was nice, −1 when not. Every point needs a short note saying why. The partner gets a push right then ("+1 goodgirl point" with the note below it, no emoji of the app's own) and sees the score in a widget. The moment is the product: a point that arrives late or silently has missed its purpose, so **push and widget freshness matter more than anything else in the app**.

- Each person picks a role, `goodgirl` or `goodboy` (shown untranslated). It names the points they collect.
- A person can have several connections; each has its own score, strictly separate.
- A point can carry one photo (photo library only, no camera). It is compressed to 1440 px / JPEG 0.6 (about 150–450 KB), shows in the history bubble and replaces the mascot picture in the partner's notification.
- Each connection shows its history below the buttons: every point with its note, chat-style (partner's on the left under their mascot, own on the right), grouped by day.
- A person can give the partner a nickname per connection (pet names differ between couples). It is local only (`Connection.partnerNickname`) and wins over the partner's own name everywhere on that iPhone: list, widget, push.
- Free, no accounts, no own server, no ads, no tracking, no third-party code.
- It is a cozy little toy, not a utility. The default look: **girls are cats 🐱, boys are dogs 🐶, and everyone is pink** (never blue for boys). Mascots are emoji; the only image assets are the app icons.
- Everything is customizable, as playfully as possible: colours, background pattern, font, the emoji that fly when points change, and each person's mascot. Each connection has one shared look that both partners edit (their page, widgets, notification picture); the app has its own local look for everything else, and the app icon follows its colours.
- Not in scope for v1: rewards, streaks, iPad/Mac, more than two people per connection.

Bundle ID `com.mp17.mpapps.misbehave`, iPhone only, iOS 18+, English only (no translations and no language switch for now). Original plan (German, working title "Goodgirl/Goodboy"): https://claude.ai/code/artifact/c22d5ca8-3c7b-40b4-be29-318d8353497c (a Claude Doc; read it with the docs connector).

## Working mode

Marco writes in German; answer in German. Code, comments, commit messages and this file are English.

- **Finish the work.** Do everything that can be done without him, including commit and push to `origin main`. Don't ask before committing or pushing.
- **No Claude attribution** in commits or PRs (no `Co-Authored-By`, no "Generated with").
- **At the end of a task, ask whether to upload a build** to App Store Connect so it is in TestFlight. Don't upload unasked.
- **Check visual work in the simulator first** (or on the test device) instead of cutting a build per iteration. Look at the result yourself with a screenshot before reporting.
- **Keep this file current.** When the concept, the release process or a hard-won fact changes, update it in the same commit. Keep it lean: only what a new session needs, no changelog, no narration.
- Marco signs in to Apple sites himself; never enter credentials. Deploying a CloudKit schema to Production is his click (it is blocked for Claude). In a narrow browser pane the Console hides its sidebar; "Deploy Schema Changes…" is then under the Menu view.

## Architecture

Everything is Swift and Apple frameworks, Swift 6 language mode.

| Part | Path | Role |
| --- | --- | --- |
| App | `misbehave/` | SwiftUI UI, `AppModel` (single source of truth), `SyncCoordinator` (CloudKit) |
| Widget | `MisbehaveWidget/` | Per connection, chosen via App Intent: "Your points" (small, medium; lock screen as plain "2 goodgirl points"), "Both scores" (lock screen, two lines "2 You" / "3 Puppy") and "Latest note" (lock screen). Marco wants no comparison or scoreboard widgets and no buttons that give points from outside the app. |
| Notification extension | `MisbehaveNotificationService/` | Rewrites the neutral push into the real text and adds the mascot picture |
| Shared package | `MisbehaveKit/` | Models, local store, CloudKit schema, push wording, look (colours, mascots, moods), tests |
| Config | `Config/` | Info.plists, entitlements, `ExportOptions.plist` |

The Xcode project uses file-system-synchronized folders: a file added to a target's folder is in the target. Don't put Info.plists or entitlements in those folders.

### Look

- `MisbehaveKit/Look.swift`: `Look` (`Palette`, `Pattern`, `Typeface`, `Burst`), `ConnectionStyle` (look + mascot per side, synced as JSON) and the `look` environment value. Options decode unknown raw values as their default, so a newer app's option never breaks an older one. Shared by app, widget and notification extension.
- `MisbehaveKit/RoleStyle.swift`: the default pink `Cozy` colours and the scattered-symbol pattern (`PawPattern`). `Mood.swift`: a score maps to a badge and a line like "Purring loudly"; the mascot's face never changes with the score.
- `misbehave/Views/Theme.swift`: stickers, cards, buttons, the emoji burst; all read `@Environment(\.look)`. `.themed(look)` sets a look for a subtree (root: app look; connection page: its look). Use `.cozyFont(...)` for text in themed screens, not `.font(...)`: custom families (Marker Felt, Noteworthy, …) are resolved to real faces via UIFont, and a `fontDesign` must never sit on them or SwiftUI swaps in the system face. Don't style a screen from scratch.
- `misbehave/Views/LookEditor.swift`: the Customize sheet (connection page toolbar, Settings → Customize the app).
- App icons: one alternate per palette (`AppIcon-<palette>`), rendered by `swift Tools/make-app-icons.swift` from the primary icon and listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`. iOS shows its own alert on every icon change.
- Forms keep system colours. `.ink()` goes on text groups only: on a container it takes the tint from plain buttons and the red from destructive ones.

### Local state

JSON files in the App Group container (`group.com.mp17.mpapps.misbehave`), each with **exactly one writer** so no cross-process lock is needed:

- `store.json`: written only by the app. Holds the app's own look (`StoreState.look`) and the partner nicknames, which never leave the device.
- `inbox.json`: written only by the notification extension (what it fetched, plus its last run for diagnostics).
- `diagnostics.json`: written only by the app.
- `images/<event id>.jpg` and `-thumb.jpg` (`PointImages`): a photo never changes, so app and extension may both write it (same bytes, atomically); only the app deletes, and prunes orphans older than an hour on launch.

Readers (widget, extension) use `LocalStore.snapshot()`, which merges store and inbox. Local first: a tap is written to the device immediately and synced afterwards.

### CloudKit

Container `iCloud.com.mp17.mpapps.misbehave`. **A connection is a record zone** (`conn-<UUID>`) in the inviting person's private database, shared with exactly one partner through a zone-wide `CKShare`.

| Record type | Record name | Fields |
| --- | --- | --- |
| `Profile` | `owner` or `participant` | `role`, `displayName` |
| `PointFromOwner` | event id | `delta` (+1/−1), `createdAt`, `comment` (String), `image` (Asset) |
| `PointFromParticipant` | event id | `delta` (+1/−1), `createdAt`, `comment` (String), `image` (Asset) |
| `ConnectionStyle` | `style` | `payload` (String: `ConnectionStyle` as JSON) |

- A score is the sum of the other side's deltas. No counters, so no sync conflicts. The giver can change a point's note at any time and take the point back (delete the record) within 2 minutes (`AppConfig.deleteWindow`); the delta never changes. Both through a long press on the own bubble in the history.
- Changing a note saves on top of the server's record: its system fields come from the last save or from the `serverRecordChanged` conflict (kept in memory by `SyncCoordinator`). "Edited" is read from the record's `modificationDate` vs `creationDate`, so it needs no field. A deletion not yet confirmed stays in `Connection.pendingDeletions` so a fetch cannot bring the point back.
- Photos count against the iCloud storage of the inviting person (the zone lives in their private database), both directions. If iCloud refuses a photo (schema without `image`, or quota), the point goes out again without it for the rest of that launch; Diagnose shows the error. A downloaded asset file is only valid while the fetch result is handled, so it is copied into `images/` right there.
- `comment` is required in the UI but optional in the data (older points have none). If iCloud rejects a point because of the note (Production schema without the field), the app resends it without the note for the rest of that launch, so the point still arrives; Diagnose shows the error.
- The style record is written by both partners; on a conflict the newer `updatedAt` inside the JSON wins. New look options need no schema change, only a new JSON key.
- Which side a device is follows from the database the zone is in: private = owner, shared = participant. No local person id.
- Connections are always identified by zone id, never by name.
- Sync runs through two `CKSyncEngine` instances (private and shared). Invitations, accepting, subscriptions and "delete all" talk to CloudKit directly because they need the network right now.
- Invitation = closed share (`publicPermission = .none`) with one `oneTimeURLParticipant()`. The owner disconnects by deleting the zone, the participant by deleting the share record.

### Push and widget

1. Two `CKDatabaseSubscription`s filtered by record type: private database on `PointFromParticipant`, shared on `PointFromOwner`. So only the partner's points trigger a push. They are re-saved on every launch.
2. The push carries a neutral localized text (`push.neutral.body`), `mutable-content` and `content-available`.
3. The notification extension fetches the new points (and the connection's style) with its own change tokens, writes them to the inbox, sets the real text ("+1 goodboy point" and the notes), attaches the point's photo if it has one, else a picture of the receiver's mascot with the points in the connection's colours and pattern (`NotificationSticker`, the only part of a notification an app can colour) and reloads the widget.
4. `content-available` also wakes the app, which syncs and reloads the widget.
5. A changed note or a point taken back triggers the same push (a database subscription cannot tell them apart, and only the filtering entitlement could silence it); the extension then says "Changed a note: “…”" or "Took back the +1 goodgirl point". With the push's collapse id it replaces the earlier notification.
6. Fallback: if points arrive through a background sync and no remote notification was delivered, the app posts a local one.
7. While the app is in the foreground, real pushes show no banner (the score changes on screen); only the demo connection's does.

Nothing visible happens without notification permission, and the extension does not run either. The app therefore shows a full-screen prompt on every launch until iOS has been asked.

**Settings → Diagnose** in the app shows permission, push registration, both subscriptions with error text, and when the last sync, wake-up, extension run and fallback happened. Ask for a screenshot of it from both phones before guessing at a push problem.

## Build and test

```bash
# Package tests
cd MisbehaveKit && swift test

# Simulator build
xcodebuild -project misbehave.xcodeproj -scheme misbehave \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
```

- The simulator has no iCloud account: only onboarding, the demo connection, settings and the widget can be checked there. Anything involving a second person needs two iPhones with two iCloud accounts.
- The simulator never shows the picture attached to a notification (its QuickLook has no extension for it; SpringBoard logs "Was unable to generate thumbnail"). The attachment is fine; look at it on a real iPhone.
- Taps sent to the simulator by the tooling land two to three seconds late. Tap once, wait, then take the screenshot; a second tap is a second tap.
- A debug build on Marco's iPhone talks to the CloudKit **Development** environment and replaces the TestFlight install (same bundle ID, Production data on the device). Avoid it while he is testing with TestFlight; use the simulator for UI and TestFlight for CloudKit flows.
- Strings: the app is English only, on every device language. The `Localizable.xcstrings` catalogs stay (keys are the English text) but hold no translations; don't add any unless asked. Only keys that are not their own text carry a value: `push.neutral.body` in the app (used only by CloudKit, so it looks unused) and the `push.*`, `mood.*` and `partner.fallback` keys in the package.

## Release to TestFlight

App Store Connect app ID `6821730863`, team `PP2LXGF5L3`. Uploads work from the command line through the Apple ID signed in to Xcode; no API key.

1. Raise `CURRENT_PROJECT_VERSION` in `project.pbxproj` (two places, project level). Currently **13**.
2. Archive and upload (use a temp directory for the outputs):

```bash
xcodebuild -project misbehave.xcodeproj -scheme misbehave -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$TMP/misbehave.xcarchive" \
  -allowProvisioningUpdates archive

xcodebuild -exportArchive -archivePath "$TMP/misbehave.xcarchive" \
  -exportOptionsPlist Config/ExportOptions.plist -exportPath "$TMP/export" \
  -allowProvisioningUpdates
```

"Upload succeeded" means the build is processing; it shows up in TestFlight a few minutes later.

### CloudKit schema

- TestFlight and App Store builds use the **Production** environment, which never creates record types or fields on its own. A new type or field must exist in Development first, then be deployed in the CloudKit Console ("Deploy Schema Changes…").
- Development creates schema just in time when a debug build saves a record. To seed without a second person, save one record of each new type from a debug build into a throwaway zone and delete the zone.
- Production schema can only grow. Never rename or repurpose a record type or field; add new ones.
- Console: https://icloud.developer.apple.com/dashboard/database/teams/PP2LXGF5L3/containers/iCloud.com.mp17.mpapps.misbehave/environments/DEVELOPMENT/types

## Hard-won facts

- One-time links need the entitlement `com.apple.developer.icloud-extended-share-access` = `[InProcessOneTimeLinks]`. Without it CloudKit traps in `CKShare.addParticipant` instead of throwing.
- The Swift name `oneTimeURL(for:)` is marked iOS 26 in the SDK; the code calls `__oneTimeURL(forParticipantID:)`, available since iOS 18.
- When CloudKit crashes or misbehaves without an error, run the steps one by one from a debug build on the connected iPhone and print each result (`xcrun devicectl device process launch --console …`); crash logs can be pulled with `devicectl device copy from --domain-type systemCrashLogs`.
- Never call `CKSyncEngine.sendChanges`/`fetchChanges` from a plain `Task` started inside a delegate callback: the task inherits the callback's context and the engine traps (`…cannot_guarantee_serial_delegate_callbacks…`). Use `Task.detached`.
- The demo connection is local only and mirrors every tap; it exists so the app and its notification can be tried alone (also for App Review).

## Open

- Not yet seen on two real iPhones: a look changed on one phone reaching the other, its widget and the notification picture.
- The `image` field is not in the Production schema yet: create it in Development (Asset, on both point types), then Marco deploys. Until then TestFlight points arrive without their photo.
- Not yet seen on two real iPhones: a photo reaching the partner (history, notification picture).
- Not yet seen on two real iPhones: a changed note or a point taken back reaching the partner (app, widget, push text), and whether CloudKit pushes for a deleted record at all.


- Not yet seen on a real iPhone: the mascot picture next to the notification text.
- Never exercised on real devices: the owner detecting that the partner left (read from the share's participant list), "delete all data" against iCloud, account switch.
- Before the App Store: privacy policy and support URLs, store page, review notes with a pairing video, age rating, final icon (the current one is a placeholder).
