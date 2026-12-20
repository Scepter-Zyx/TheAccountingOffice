# PROJECT STATUS — The Accounting Office

Last Updated: December 20, 2026

## 1. Project Overview

**Project:** The Accounting Office  
**Platform:** Roblox  
**Language:** Luau (`--!strict`)  
**Development Method:** AI-assisted development  
**Primary Architect & Developer:** Gemini  
**Independent Code Reviewer & Secondary Developer:** Claude  
**Development Coordinator & Reviewer:** ChatGPT  
**Version Control:** GitHub (Private repository)  
**Project Synchronization:** Rojo 7.8.1  

The game is a four-player cooperative accounting simulation focused on office management, double-entry bookkeeping, financial investigation, and reconciliation.

## 2. Development Environment

| Tool | Status |
|---|---|
| Roblox Studio | Installed & Verified |
| Visual Studio Code | Installed & Verified |
| Git | Installed & Verified |
| GitHub Desktop | Installed & Verified |
| Rojo CLI (7.8.1) | Installed & Verified |
| Rojo Studio Plugin | Installed & Verified |
| Rojo synchronization | Verified |
| GitHub repository | Created (Private) |

## 3. Current Project Structure

```text
TheAccountingOffice/
├── src/
│   ├── client/
│   │   └── init.client.luau
│   ├── server/
│   │   ├── Services/
│   │   │   └── PlayerService.luau
│   │   ├── Util/
│   │   │   ├── Logger.luau
│   │   │   └── RateLimiter.luau
│   │   └── init.server.luau
│   └── shared/
│       ├── Config.luau
│       ├── Hello.luau
│       └── Remotes.luau
├── .gitattributes
├── .gitignore
├── aftman.toml
├── default.project.json
├── README.md
├── CLAUDE.md
└── PROJECT_STATUS.md
```

## 4. Current Development Stage

* **Stage 0 — Development Environment Setup:** COMPLETED & VERIFIED
* **Stage 1 — Core Multiplayer Foundation:** IN PROGRESS
* **Milestone 1A (Server Bootstrap Foundation):** COMPLETED, TESTED, COMMITTED & PUSHED
* **Milestone 1B (Multiplayer Foundation & Player Admission):** COMPLETED & TESTED (ready to commit and push)
* **Milestone 1C (Shared Game State & Safe Snapshots):** NEXT MILESTONE (not started)
* **Milestone 1D (Lobby, Readiness & Soft Roles):** PLANNED
* **Stage 2 — Game Clock (Milestone 1E):** PLANNED
* **Stages 3–8:** PLANNED

## 5. Completed Milestones

### Stage 0 — Development Environment Setup

Status: Completed, verified, and pushed to GitHub.

* [x] Installed Roblox Studio, Visual Studio Code, Git, GitHub Desktop, Rojo CLI 7.8.1, and Rojo Studio Plugin.
* [x] Created Rojo project structure (`src/server`, `src/client`, `src/shared`) and verified Studio synchronization.
* [x] Created private GitHub repository and pushed initial backup.

### Milestone 1A — Server Bootstrap Foundation

Status: Completed, tested in Roblox Studio, committed and pushed to GitHub.

**Files implemented:**

* `src/shared/Config.luau`
* `src/shared/Remotes.luau`
* `src/server/Util/Logger.luau`
* `src/server/init.server.luau`

**Tests completed:**

* Configuration validation: Passed.
* Invalid `MAX_PLAYERS` test: Passed.
* RemoteEvent creation (`StateSnapshot`, `Notice`, `ClientReady`, `SetReady`): Passed.
* Server startup and error handling: Passed.
* Final startup test after restoring configuration: Passed.
* Rojo build: Passed.

### Milestone 1B — Multiplayer Foundation

Status: Completed and tested in Roblox Studio (pending GitHub commit/push).

**Files created:**

* `src/server/Util/RateLimiter.luau`
* `src/server/Services/PlayerService.luau`

**Files modified:**

* `src/server/init.server.luau`
* `src/client/init.client.luau`
* `CLAUDE.md`
* `PROJECT_STATUS.md`

**Implemented features:**

* Server-authoritative `PlayerAdded` and `PlayerRemoving` lifecycle management.
* Existing-player registration loop during startup with `UserId` deduplication.
* Atomic server-side 4-player capacity enforcement (kicks any 5th player with `"This office is full (4/4 players)."` without altering the admitted roster count).
* `ALLOW_LATE_JOIN` foundation with a simple join-gate hook ready for Milestone 1C.
* Per-player, per-action sliding-window rate limiting (`RateLimiter`) with automatic disconnect cleanup.
* Untrusted `ClientReady` handshake (treated strictly as a script-loaded signal, never as proof of client trust).
* Validated, server-generated `Notice` messages (`info`, `warn`, `error`) with bounded client startup waits.

**Actual tests performed and results:**

* 1-player solo playtest: Passed.
* 2-player local server test: Passed.
* 4-player local server test: Passed (all four clients received welcome notifications showing roster progression from 1/4 through 4/4).
* 5-player local server capacity test: Passed based on four client welcome notifications and the fifth player's confirmed kick message. Server-side admission logs were not independently captured during this final test.
* `ClientReady` handshake: Passed.
* Welcome notifications (`Notice`): Passed.
* Rojo build: Passed.
* Server startup: Passed.

## 6. Known Limitations, Untested Behavior & Open Notes

* **Rate limiter stress testing:** `RateLimiter.luau` is implemented, wired to `ClientReady`, and cleans up on disconnect, but rapid-fire spam throttling has not yet been explicitly stress-tested with a simulated spam client.
* **Late-join rejection & mid-game sync:** `ALLOW_LATE_JOIN` is configured (`true`) and the join-gate hook exists in `PlayerService`, but mid-game rejoining and current-day state synchronization are intentionally deferred to Milestone 1C once shared game state exists.
* **Studio `Players.MaxPlayers` value:** Creator Dashboard Maximum Visitor Count is set to 4, but Roblox Studio still reports `Players.MaxPlayers` as 60 during local testing (expected warning logged at startup; `PlayerService` enforces the 4-player cap on the server).
* **Asset permission warning:** An unrelated Roblox Studio warning (`Asset is not approved for the requester`) still appears in Output. It has not yet been investigated and is not blocking script execution.
* **Unused starter file:** `src/shared/Hello.luau` from the initial Rojo template still exists in the repository and is unused.
* **Gameplay systems:** No lobby countdown, game clock, accounting engine, documents, or UI systems have been implemented yet.

## 7. Planned Development Roadmap

### Stage 1 — Core Foundation (Remaining)

* [ ] **Milestone 1C — Shared Game State & Safe Snapshots:** Central server game state, phase machine, safe `StateSnapshot` broadcasting (stripping all server-only secrets), and live mid-game rejoin synchronization.
* [ ] **Milestone 1D — Lobby, Readiness & Soft Roles:** `SetReady` toggle, lobby countdown (`LOBBY_COUNTDOWN_SECONDS`), suggested soft role selection, and minimal PC/mobile lobby UI.

### Stage 2 — Game Clock (Milestone 1E)

* [ ] Server-controlled game clock (`REAL_SECONDS_PER_GAME_HOUR`, Studio-only `DEV_TIME_MULTIPLIER`, periodic resync).
* [ ] Weekday schedule (Monday–Friday, 9 AM–5 PM) and Saturday schedule (9 AM–7 PM).
* [ ] Sunday rest day / end-of-week transition and workday deadlines.

### Stage 3 — Accounting System

* [ ] Chart of Accounts and integer-cent USD (`$`) currency utilities.
* [ ] Double-entry journal entry system and debit/credit validation.
* [ ] General Ledger, transaction IDs, duplicate prevention, and audit trail.
* [ ] Server-only Actual Balance and client-visible Recorded Balance management.

### Stage 4 — Documents and Evidence

* [ ] Document generation, collection, verification, filing, cross-referencing, and status management.

### Stage 5 — Office Operations

* [ ] Interactive computers, printers, photocopiers, filing cabinets, office supplies, and equipment maintenance with shared usage locks.

### Stage 6 — Investigation and Reconciliation

* [ ] Discrepancy detection (`Actual - Recorded`), evidence investigation, bank reconciliation, correction approvals, and audit trail.

### Stage 7 — Weekly Progression

* [ ] Daily transaction generation, solvable random events, daily objectives, Saturday final audit (with 2-player confirmation when multiple players are present), final submission, and team performance rating.

### Stage 8 — Interface and Polish

* [ ] Main dashboard, accounting terminal, document interface, reconciliation interface, final submission interface, sound/visual feedback, performance optimization, and PC/mobile testing.

## 8. Approved Architecture & Design Decisions

* All financial calculations and critical game logic are server-authoritative.
* **Actual Balance** is strictly server-only and must never be exposed to ordinary clients or replicated objects.
* Currency is displayed in **US Dollars ($)** and stored internally as **integer cents** (e.g., `1250` = `$12.50`).
* Every client request is validated independently on the server with per-action rate limiting; `ClientReady` never grants trust.
* Soft roles are used across the office; final Saturday audit submission requires second-player confirmation when multiple players are present.
* `MIN_PLAYERS_TO_START` stays at `1` during development for solo testing.
* Each Monday–Saturday workweek is a self-contained session initially (no mid-week DataStore saving in Stages 1–7).

## 9. Next Milestone

**Milestone 1C — Shared Game State & Safe Snapshots**

Planned scope (do not begin until Milestone 1B is committed and Milestone 1C design is approved):

1. Create shared snapshot types (`src/shared/Types.luau`) and `src/server/Services/GameStateService.luau`.
2. Define the server game phase machine (`Lobby`, `Countdown`,