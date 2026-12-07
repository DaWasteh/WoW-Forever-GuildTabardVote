# Changelog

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
