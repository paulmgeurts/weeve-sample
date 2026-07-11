# CloudKit Sync Design

## Goals

- Transcripts recorded on any device (Mac app, iPhone) appear on all of the
  user's devices.
- Offline-first: the app is fully functional without an iCloud account; sync
  is additive.
- The exact same sync code runs in the iOS and macOS apps.

## Shape

- **Private database**, custom zone `WeeveTranscripts`, container
  `iCloud.app.weeve.companion` (must match in both apps' entitlements —
  change it in `AppDependencies` + `project.yml` together).
- **`CKSyncEngine`** (iOS 17+/macOS 14+) drives everything: scheduling,
  batching, retries, account changes, and the push subscription. We only
  implement its delegate (`CloudKitTranscriptSync`). No manual
  `CKModifyRecordsOperation` code.
- **One record per transcript**, record name = transcript UUID. Scalar
  fields as record fields; `segments`/`summary` as JSON `Data` blobs because
  they are always read/written as a unit (`RecordMapping`).

## Local change detection

`CloudKitTranscriptSync` subscribes to the store's `changeStream()` and
diffs `modifiedAt` per transcript against the last state it saw
(`lastKnownModifications`), queueing `.saveRecord`/`.deleteRecord` pending
changes. Remote applies pre-record their timestamp in that map, which is
what prevents echo loops (remote change → store broadcast → re-upload).

## Conflict policy: last-writer-wins on `modifiedAt`

- Fetched remote record newer than local → overwrite local.
- Local newer (e.g. a summary generated while offline) → keep local and
  re-queue an upload.
- `serverRecordChanged` on send → adopt the server's system fields, then
  re-send if local is still newer.

This is per-transcript LWW, which is right for voice notes (single-user
personal data; concurrent edits to the *same* transcript on two devices are
rare). If field-level merging ever matters, split segments/summary into
separate records or merge per field in `handleFailedSave`.

Consequence for all code: **every mutation must bump `modifiedAt`**, or it
will lose conflicts and may never upload.

## State that survives relaunch

Stored under `Application Support/Weeve/SyncState/`:

- `account-binding.json` — a SHA-256 digest of the iCloud user record ID that
  owns the local workspace. A different account blocks sync before records
  are queued; the raw account identifier is never persisted.
- `sync-engine-state.json` — `CKSyncEngine.State.Serialization`, persisted on
  every `.stateUpdate` event. Losing it means a full re-fetch (safe, slower).
- `system-fields.json` — archived CKRecord system fields per transcript, so
  updates carry the server's change tag instead of blind-inserting.

## How the macOS app integrates (implemented — see WeeveMac target)

1. Depends on the same packages and compiles the same `Apps/Shared`
   composition root; `DeviceSource.current` resolves to `.mac`.
2. Starts `CloudKitTranscriptSync` with the same container identifier —
   the shared container is the entire integration.
3. Entitlements (project.yml): CloudKit + app sandbox with
   `network.client` and `device.audio-input` (mic recording).

## Operational notes

- The CloudKit schema is created lazily in the Development environment on
  first run; deploy the schema to Production in the CloudKit Console before
  shipping. Add the `Transcript` record type's queryable indexes there if
  you ever add queries (the sync engine itself needs none).
- Pushes are best-effort; `CKSyncEngine` also fetches at launch and polls
  opportunistically. The Library offers a deterministic manual fetch via
  `syncNow()` (app-injected `onRefresh` hook): pull-to-refresh on iOS, and
  a toolbar button with ⌘R everywhere (`.refreshable` renders nothing on
  macOS, so the button is the only affordance there).
- Local changes are sent eagerly (`sendChanges()` right after queueing)
  instead of waiting for the engine's discretionary scheduler — iOS
  otherwise defers uploads when the app backgrounds, which showed up as
  minutes of iPhone→Mac latency. Simulators never receive CloudKit pushes at all.
- The push entitlement key differs per platform: iOS uses `aps-environment`,
  macOS uses `com.apple.developer.aps-environment`. Getting this wrong
  fails silently — sync still works via launch fetches, just not live.
- Push registration requires the app itself to call
  `registerForRemoteNotifications()` (see `AppDelegate` in WeeveApp);
  CKSyncEngine only manages the subscription. Even with registration,
  development-environment push delivery to macOS was observed not to
  arrive at all — never architect for push as the only fetch trigger.
- Because of that, latency is bounded by defense in depth: eager sends on
  local changes, fetch on scene-active, send-flush on scene-background,
  a 30-second foreground poll (`startPeriodicFetch`), and the manual
  refresh (⌘R / pull). Worst case is ~30 s with everything else failing.
- `SyncStatus` (WeeveCore) surfaces engine activity to the Library UI —
  spinner while fetching/sending, "Updated at…" afterwards — driven by
  `.willFetchChanges`/`.didFetchChanges`/`.willSendChanges`/`.didSendChanges`
  events.
- Zone deletion (user resets iCloud data) is handled by recreating the zone;
  stale change tags are cleared and every local record is re-uploaded.
- One `CloudKitTranscriptSync` actor is constructed synchronously by the
  composition root. Launch, foreground, and manual-refresh entry points all
  call its idempotent `start()`, so actor reentrancy cannot create competing
  engines.
- Signing out keeps the local library and pauses CloudKit. Switching to a
  different account blocks sync until the user explicitly confirms using
  that account; confirmation clears only CloudKit metadata, never local
  transcripts, before rebinding and uploading.
- Upgrades fail closed: if no binding exists but transcripts or legacy sync
  metadata already exist, the same confirmation is required before the first
  account is bound. An empty new workspace binds automatically.
