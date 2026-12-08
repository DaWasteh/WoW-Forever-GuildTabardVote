# Changelog

## v1.0 (2026-12-08)

### True 1-Click Simultaneous 2D + 3D Loading & Exact View Position Preservation
- **True 1-Click Simultaneous 2D & 3D Update Without Second `"Laden"` Press (`TabardSync.lua`, `UI_MemberWindow.lua`):**
  - Root cause: In `v0.9`, `SetUnit("player")` ran on the *exact same Lua frame* as `CycleVariation`, before WoW's C++ DX12 renderer had completed an end-of-frame pass to decode and bind the newly selected `.blp` FileDataIDs (which is why pressing `"Laden"` a second time — when `0` `CycleVariation` calls ran and the `.blp` textures were already bound — immediately displayed the new tabard).
  - Added 6 hidden `.blp` preload regions (`Texture:IsObjectLoaded()`) plus a post-seek `BAKE_SETTLE` phase (`>= 2` rendered frames with `0` `CycleVariation` calls + texture load readiness, ~45 ms) followed by an automatic confirm pass 3 rendered frames later — so **one single click** on **`"Laden"`**, **`"Ansehen"`**, **`"3D ansehen"`**, **`"Zufällig"`**, **`"Aktuelles laden"`**, **`"Übernehmen"`**, or Designer **`<` / `>`** arrows updates **2D and 3D together**.
- **100% Locked 3D View Position, Zoom, Pan & Rotation Across Tabard Loads (`TabardSync.lua`):**
  - Removed all internal mutation of `panY` / `panZ` during calibration (`zoomX`, `panY`, `panZ`, and `rotation` are now modified *exclusively* by user mouse controls or the explicit `"Reset"` button).
  - Enforced the full C++ camera baseline (`SetPortraitZoom(0)` -> `SetCamDistanceScale(1.0)` -> `SetPosition(zoomX, panY, panZ)` -> `SetRotation(rotation, false)` + `SetFacing(rotation)`) synchronously after `SetUnit("player")`, inside `OnModelLoaded`, and across a 4-frame post-load camera lock (`0` idle CPU afterwards) so loading another tabard never shifts or resets the user's 3D view.

## v0.9 (2026-12-08)

### Synchronized Same-Click 2D & 3D Tabard Loading
- **Fixed 3D Preview Lagging One Click Behind 2D Preview on `"Laden"` & Design Switches (`TabardSync.lua`, `UI_MemberWindow.lua`, `UI_LeaderPanel.lua`, `Protocol.lua`):**
  - Root cause: In `v0.8`, `model:ReloadAndSeek(...)` called `SetUnit("player")` *before* `SeekModel(...)` stepped `CycleVariation` to the newly selected tabard. Because `CGTabardModelFrame::SetUnit("player")` in WoW: Forever `1.60.1` immediately composites whichever tabard variations `TabardModel` *currently* holds onto the 3D character torso, calling `SetUnit("player")` first baked the *previously* loaded design onto the 3D character while `SeekModel` parked the new design in memory for the next click.
  - Fixed pipeline order: standalone 3D models now seek all 5 O(1)-decoded tabard axes (`BG` -> `BorderStyle` -> `BorderColor` -> `EmblemStyle` -> `EmblemColor`, max 291 steps) **synchronously in a single frame** and invoke `model:BakeCurrentTabard(target)` (`SetUnit("player")` + `ApplyCamera()`) **immediately after** `SeekModel` reaches `target` — so clicking **`"Laden"`**, **`"Ansehen"`**, **`"3D ansehen"`**, **`"Zufällig"`**, **`"Aktuelles laden"`**, **`"Übernehmen"`**, or Designer **`<` / `>`** arrows updates **both the 2D preview and the 3D character view together on the very first click**, while preserving camera rotation, zoom, and pan.
  - Fixed initial cold-open 3D character torso rendering bare chest armor before the first edit and calibrated initial 3D camera framing only once the character `.m2` mesh is loaded (`unitLoaded == true`), centering the character cleanly in both the Member Window and the standalone Leader Panel.

## v0.8 (2026-12-07)

### Automatic 3D Character Tabard Preview Without Manual Reset
- **Automatic 3D Torso Texture Bake on `"Ansehen"`, `"3D ansehen"`, `"Laden"`, `"Zufällig"`, and Designer Edits (`TabardSync.lua`, `UI_MemberWindow.lua`, `UI_LeaderPanel.lua`, `Protocol.lua`):**
  - Root cause: In WoW: Forever `1.60.1`, a standalone `TabardModel` outside an NPC Guild Registrar (`OPEN_TABARD_FRAME`) interaction updates its internal FileDataID getters on `CycleVariation`, while only uploading a freshly baked 3D character torso composite texture as part of a `SetUnit("player")` + `InitializeTabardColors()` load cycle (which is why pressing `"Ansehen"` followed by `"Reset"` loaded the tabard onto the 3D character in `v0.7`).
  - Added `model:ReloadAndSeek(...)` and `model:IsDesignBaked(...)`: clicking **`"Ansehen"`**, **`"3D ansehen"`** (GM tab), **`"Laden"`** (Saved designs), **`"Zufällig"`**, **`"Aktuelles laden"`**, or **`"Übernehmen"`** (standalone Leader Panel) now automatically runs the proven `SetUnit("player")` + `InitializeTabardColors()` + `+1` `SeekModel` bake pipeline (~0.1 s, zero idle `OnUpdate` overhead) while **preserving your current 3D camera rotation, zoom, and pan** — no manual `"Reset"` click required!
  - Deferred initial 3D bake by 1 render tick (`30 ms`) when the 3D stage transitions from hidden to visible so WoW's DX12 viewport layout is live on screen before baking, and coalesced rapid multi-clicks cleanly.
  - Added O(1) pure-Lua `TabardSync:StepDesign` for the Designer `<` / `>` arrows so rapid arrow clicks update the 2D preview instantaneously (`0 ms`, zero lost clicks) and automatically bake onto the 3D character `160 ms` after your last click.

## v0.7 (2026-12-07)

### Eliminated 3D Sync Hang, Exponential `OnModelLoaded` Feedback Loop & All Idle Frame Overhead
- **Fixed Progressive FPS Collapse While `/wappen` Is Open (`TabardSync.lua`, `Core.lua`, `UI_MemberWindow.lua`, `UI_LeaderPanel.lua`):**
  - Removed `NudgeVisualComposite` and the `OnModelLoaded` timer feedback loop introduced in `v0.6`: in WoW's C++ `TabardModel`, calling `CycleVariation` rebuilds the character composite texture and fires `OnModelLoaded` itself — so nudging `+1` / `-1` across two frames spawned two new `OnModelLoaded` timers per run (`1 -> 2 -> 4 -> 8 -> 16 -> 32 -> 64...` every 20 ms) AND caught intermediate `+1` frames as mismatched designs, continuously restarting `SeekModel` and collapsing game FPS.
  - Guarded `CycleVariation` with `_inCycle` so composite-rebuild `OnModelLoaded` callbacks exit in nanoseconds without camera resets or timers, while handling the single initial asynchronous `SetUnit("player")` `.m2` load cleanly once (`_awaitingUnitLoad`).
  - Removed all idle per-frame `OnUpdate` handlers across the entire AddOn: 3D model mouse drag `OnUpdate` attaches *only* while a mouse button is actively held down, and 15-second poll/GM UI refreshes now use a zero-idle-cost `C_Timer.NewTicker` active only while the window is shown.
- **Fixed 3D Character Synchronization Hanging Forever (`TabardSync.lua`, `UI_MemberWindow.lua`):**
  - Switched automated seeking strictly to **pure forward `+1` (`CycleVariation(varIndex, 1)`) single-axis stepping** across all 5 O(1)-decoded axes (`BG` -> `BorderStyle` -> `BorderColor` -> `EmblemStyle` -> `EmblemColor`), eliminating `delta = -1` stalls at index `0` and C++ color-clamping mismatches that previously dumped seeks into a multi-thousand-step 2D fallback scan (~140 steps average / ~0.1s at 24 steps/frame!).
  - Removed `UNIT_MODEL_CHANGED` reload storms and wired `win.syncHint` (`"Synchronisiere 3D-Vorschau..."`) directly to `model.onSeekStateChanged` with hard step (`4200`) and wall-clock (`4.0s`) caps plus cancellation cleanup (`onDone(false, true)`), making a stuck sync indicator impossible.
  - Fixed `Protocol:StartLeaderSession` broadcasting `{0,0,0,0,0,0}` when opened while the leader's 3D `TabardModel` is still completing its asynchronous `SetUnit("player")` load; it now automatically broadcasts the initial tabard design as soon as the 3D model becomes ready.

## v0.6 (2026-12-07)

### Fixed 3D Character Tabard Rendering & Eliminated Fast-Drag DX12 Artifacts
- **Fixed Tabard Not Loading Onto the 3D Preview Character (`TabardSync.lua`, `UI_MemberWindow.lua`):**
  - Fixed the GM-tab startup race where opening `/wappen` directly on the `GM-Auswertung` tab briefly showed and immediately hid the 3D stage on the same frame — aborting WoW's asynchronous `SetUnit("player")` while leaving `unitInitialized = true` permanently stuck. `stage` now starts hidden, tab visibility is applied *before* `f:Show()`, and `OnHide` resets `unitInitialized` if hidden before `OnModelLoaded` completes.
  - Switched `TabardSync:SeekModel` and Designer `Zufällig` strictly to **Blizzard-native `CycleVariation(varIndex, ±1)` calls only** (never passing `|delta| > 1` which some WoW C++ `TabardModel` builds clamp/ignore or fail to composite visually), while keeping the O(1) FileDataID decoder so full switches stay ultra-fast (~60 gentle steps at ≤ 12/frame instead of 3,332!).
  - Restored exact Blizzard 1-argument `SetUnit("player")` + `InitializeTabardColors()` and added a 1-frame-separated visual composite re-bake after `OnModelLoaded` so the custom guild tabard is always rendered onto the 3D character mesh.
- **Eliminated Random Artifacts When Dragging Fast Across the Screen (`Core.lua`, `TabardSync.lua`, `UI_MemberWindow.lua`, `UI_LeaderPanel.lua`):**
  - Automatically pauses/hides the legacy DX12 `TabardModel` viewport while dragging the window (`StartMoving()`), snaps the window to exact integer pixels on `StopMovingOrSizing()`, and cleanly refreshes (`ZeroCachedCenterXY()` + `RefreshCamera()` + `ApplyCamera()`) upon release.
  - Added an opaque dark backing behind the 3D viewport (`alpha = 1.0`) so DX12 alpha compositing never bleeds through.
  - Hardened 3D character drag rotation & panning: passes `SetRotation(rad, false)` (disabling interpolation fighting), clamps per-frame mouse deltas, normalizes rotation angles, checks `IsMouseButtonDown` if cursor leaves the frame, and tightens pan/zoom limits to prevent camera near-plane clipping artifacts.

## v0.5 (2026-12-07)

### Reliable 3D/2D Tabard Loading, Zero Overlapping Views & WoW: Forever 1.60.1 Hardening
- **Completely Rewritten Tabard 3D Model Sync (`TabardSync.lua`):**
  - **Fixed Critical `EnsureReady` Method Bug (`model:EnsureReady(false)`):** Previously `ensureUnit(forceRefresh)` lacked a `self` parameter, so colon calls passed the `model` table itself as `forceRefresh` (always truthy!), forcing `model:SetUnit("player")` to destroy and asynchronously reload the 3D character model on *every single click, arrow step, design load, and tab switch* — directly causing glitched/blank 3D tabard textures and mismatched designs!
  - Added exact O(1) WoW Guild Tabard FileDataID decoding for all 51 backgrounds, 6/10 borders (17 colors), and 196 emblems (17 colors), eliminating the old brute-force 3,332-call scan that spammed ~400 `CycleVariation` calls per frame and glitched WoW's 3D tabard texture compositor.
  - Added a self-calibrating per-axis stepper that automatically adapts to multi-step `delta` (5 calls total, instant!), `±1`-clamped clients (gently paced at max 10 calls/frame), broken negative deltas, non-numeric orders, and unknown custom FileDataIDs — always verified with a strict final 6-FileDataID match check.
  - Fixed 3D model loading race conditions: waits cleanly for `OnModelLoaded` / `InitializeTabardColors`, preserves `desiredDesign` across `OnShow`, `OnModelLoaded`, and `UNIT_MODEL_CHANGED` (never snapshotting a half-seeked intermediate design!), reuses a single seek driver frame per model, and reloads/resyncs cleanly via the `Reset` button.
- **Fixed Wrong Design Loading into Preview (`UI_MemberWindow.lua`):**
  - Unified all 2D/3D preview state around a single source of truth (`currentDesign`, `selectedDesignId`, `openSeq`, `seekSeq`).
  - Removed the rogue 50 ms `OpenTab` timer and tab-switch `CancelSeek` bug that previously aborted mid-seek and overwrote the 2D/3D preview with an unrelated design.
  - Fixed `OpenAndPreviewDesign` double-seeking, `Gespeichert -> Laden` stale selection banners, manual Designer / Randomize edits colliding with active seeks, and saving/submitting while a seek is still in progress.
  - Fixed `UI_LeaderPanel:GetActiveModel()` targeting hidden models when applying a design from GM Results.
- **Eliminated All Overlapping Views (`UI_MemberWindow.lua`, `UI_GMMenu.lua`, `UI_LeaderPanel.lua`, `Core.lua`):**
  - Integrated **„GM-Auswertung“** cleanly as the dedicated 5th tab directly inside the main window instead of spawning a second overlapping popup window on top of `/wappen` (fixing the z-order interleaving and overlapping title/list/buttons!).
  - Added `SetToplevel(true)` and `Raise()` across all top-level windows (`MemberWindow`, `LeaderPanel`, `Prompt`, `UpdateFrame`), non-overlapping standalone window transitions, clean side-by-side layout in `/wappen test`, and tightened row column widths with `SetWordWrap(false)` to prevent text collisions.
- **WoW: Forever 1.60.1 (`16001`) Compatibility & Accuracy:**
  - Added `issecretvalue` guards for `CHAT_MSG_ADDON` and `TabardModel` getters, `C_ChatInfo.SendChatMessage` fallback, updated TOC interfaces (`16001, 11509, 20506, 120105, 120107`), and fixed `GetBoardStats()` so deleted designs' stale ballots no longer inflate active voter counts.

## v0.4 (2026-11-23)

### Dedicated Guild Master Results Menu & Reliable Throttled Sync
- **New Dedicated Guild Master Zusatzmenü (`UI_GMMenu.lua` — „GM-Auswertung“):**
  - Prominent gold **„GM-Auswertung (N)“** button right in the top bar of `/wappen` (and `/wappen gm` slash command, plus **„Auswertung“** button in the Leader Panel), visible **strictly to the Guild Master** (and in `/wappen test`).
  - Opens a full-size ranked anonymous leaderboard of ALL submitted guild designs (`#1`, `#2`, `#3`...) with 2D thumbnails, big green/red split vote bars per design, clear `Hoch / Runter / Score / Gesamt` counts, overall KPI strip (`Designs / Wähler / Enthalten`), **„3D ansehen“**, **„Übernehmen“**, **„Merken“**, **„Stimmen leeren“**, and **„Sieger melden“**.
  - When the Guild Master runs `/wappen` and designs already exist, the dedicated GM Results overview opens automatically alongside the main window.
- **Fixed Dropped Votes Under WoW Addon Message Throttling (`Protocol.lua`):**
  - Replaced unthrottled fire-and-forget `C_ChatInfo.SendAddonMessage` bursts (which silently dropped `GB_BALLOT` votes when Blizzard returned `AddonMessageThrottle` / `ChannelThrottle`!) with a **reliable priority send queue** that checks `SendAddonMessageResult` and automatically retries throttled messages with backoff.
  - Prioritized sending anonymous ballots (`GB_BALLOT`) BEFORE deletion tombstones (`GB_DEL`) during snapshots.
  - Added 1-click **„Stimmen abrufen“ (`GB_SYNC_REQ`)** button in the GM Results menu so the Guild Master can immediately pull every online guild member's anonymous ballot (1 tiny packet per member) with a live response counter!
- **Stopped Accidental Live Invite Spam:** Opening the standalone Leader Panel no longer auto-broadcasts a Live Session invite until the GM actually clicks **„Live starten“**.
- **Diagnostics Command (`/wappen status`):** Prints addon version, guild name, rank, `IsGuildLeader` detection, registered prefix, active scope, design/voter counts, and send queue length for instant troubleshooting.

## v0.3 (2026-11-23)

- Cross-realm canonical `"BOARD"` scope, checksum-based peer sync, atomic `GB_BALLOT` replication, and test-mode cleanup.

## v0.2 (2026-11-23)

- Always-open persistent Guild Design Board, native clickable vote buttons, inline toast feedback, and `/wappen update` + `update.ps1`.

## v0.1 (2026-11-23)

- Initial release for World of Warcraft: Forever (`16001`).
