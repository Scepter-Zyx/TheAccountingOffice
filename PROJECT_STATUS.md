# PROJECT STATUS — The Accounting Office

**Last Updated:** December 22, 2026

## 1. Project Overview

**Project:** The Accounting Office  
**Platform:** Roblox  
**Language:** Luau (`--!strict`)  
**Development Method:** AI-assisted development  
**Primary Architect & Developer:** Gemini  
**Independent Code Reviewer:** Claude  
**Development Coordinator & Reviewer:** ChatGPT  
**Version Control:** GitHub (Private repository)  
**Project Synchronization:** Rojo 7.8.1

The game is a four-player cooperative accounting simulation focused on office management, double-entry bookkeeping, financial investigation, teamwork, and reconciliation.

Players work together in a fictional accounting office to investigate and maintain a company's financial records throughout a simulated workweek.

The central gameplay concept is that the company's actual financial balance is hidden from players. Players must use available documents, transactions, accounting records, and evidence to identify discrepancies and maintain accurate financial statements.

The server must remain authoritative over all financial calculations and sensitive accounting information.

---

## 2. Development Environment

| Tool | Status |
|---|---|
| Roblox Studio | Installed and verified |
| Visual Studio Code | Installed and verified |
| Git | Installed and verified |
| GitHub Desktop | Installed and verified |
| Rojo CLI 7.8.1 | Installed and verified |
| Rojo Studio Plugin 7.8.1 | Installed and verified |
| Rojo synchronization | Verified |
| GitHub repository | Created (Private) |

**Local project folder:**

`C:\Users\chris\OneDrive\Documents\RobloxProjects\TheAccountingOffice`

**GitHub repository:**

`https://github.com/Scepter-Zyx/TheAccountingOffice`

**Rojo synchronization command:**

```powershell
& "C:\Rojo\rojo.exe" serve
```

**Rojo build command:**

```powershell
& "C:\Rojo\rojo.exe" build -o test-build.rbxl
```

The generated `test-build.rbxl` file is a local build artifact and should not be committed as part of ordinary source-code milestone commits.

---

## 3. Current Project Structure

```text
TheAccountingOffice/
├── src/
│   ├── client/
│   │   ├── Controllers/
│   │   │   └── LobbyController.luau
│   │   └── init.client.luau
│   ├── server/
│   │   ├── Services/
│   │   │   ├── GameStateService.luau
│   │   │   ├── LobbyService.luau
│   │   │   └── PlayerService.luau
│   │   ├── Util/
│   │   │   ├── Logger.luau
│   │   │   └── RateLimiter.luau
│   │   └── init.server.luau
│   └── shared/
│       ├── Config.luau
│       ├── Hello.luau
│       ├── Remotes.luau
│       └── Types.luau
├── .gitattributes
├── .gitignore
├── aftman.toml
├── default.project.json
├── README.md
├── CLAUDE.md
└── PROJECT_STATUS.md
```

**Important:** This is the recorded project structure at the completion of Milestone 1D (pending GitHub commit and push). Future milestones will add or modify files.

The `Hello.luau` file is retained in the recorded structure. Its removal or continued use has not been established as a milestone requirement.

---

## 4. Core Game Design

### 4.1 Player Capacity

- Maximum players: 4
- Minimum players to start: 1 (current configuration)
- Players may join the office while late joining is enabled.
- Server-side admission control must enforce the maximum player limit.

### 4.2 Workweek

The intended game schedule is:

| Day | Game Schedule | Game Duration |
|---|---|---|
| Monday–Friday | 9:00 AM–5:00 PM | 8 game hours per day |
| Saturday | 9:00 AM–7:00 PM | 10 game hours |
| Sunday | No work | Skipped |

**Time conversion:**

- 1 in-game hour = 2 real-world minutes.
- Total simulated workweek = 50 game hours.
- Total real-world workweek duration = 100 minutes.

The complete clock and workweek systems have not yet been implemented.

### 4.3 Accounting System

The intended accounting system uses US Dollars and integer cents.

Core financial relationships:

- Actual Balance = Starting Actual Balance + Actual Revenue − Actual Expenses
- Recorded Balance = Starting Recorded Balance + Recorded Revenue − Recorded Expenses
- Discrepancy = Actual Balance − Recorded Balance

The actual financial balance and other sensitive financial state must remain server-side.

Players should discover discrepancies through evidence and accounting work rather than receiving direct access to hidden financial information.

### 4.4 Player Roles

The planned cooperative roles are:

1. Sales Auditor
2. Expense Auditor
3. Accounting Encoder
4. Chief Accountant

Roles are intended to be soft assignments. Players should be able to assist one another rather than being permanently restricted to one task.

### 4.5 Planned Gameplay Systems

The following systems are part of the overall game vision but have not yet been implemented:

- Workweek clock
- Daily work phases
- Double-entry bookkeeping
- Chart of Accounts
- Transaction and document management
- Shared office equipment
- Financial investigation
- Expense and revenue auditing
- Bank reconciliation
- Accounting corrections
- Final Saturday audit
- Weekly results and completion
- Future persistence systems

---

## 5. Architecture and Security Requirements

These requirements apply to all future milestones.

### 5.1 Server Authority

- The server owns authoritative game state.
- The server performs all financial calculations.
- Clients must never receive the actual hidden financial balance.
- Clients must not be trusted to determine accounting correctness.
- Client interfaces display only approved public information.

### 5.2 RemoteEvent Security

- All client requests must be validated on the server.
- Player identity must come from the server-provided player argument, not client-submitted identity.
- Requests must be checked against the current game phase and player permissions.
- Rate limits must be enforced server-side.
- Invalid requests must fail safely.
- Important actions should be protected against duplicate processing and race conditions where applicable.

### 5.3 Code Quality

- Use strict Luau typing (`--!strict`).
- Keep services responsible for clearly defined systems.
- Avoid circular dependencies.
- Keep shared modules free of server-only secrets.
- Use consistent logging and error handling.
- Validate configuration values.
- Avoid unnecessary client authority.

### 5.4 Persistence

Mid-week DataStore saving is not part of the initial implementation scope.

Persistence requirements will be designed and implemented in a later milestone when appropriate.

---

## 6. Completed Milestones

### Milestone 1A — Server Foundation

**Status: COMPLETE**

Implemented:

- Shared configuration module.
- Configuration validation.
- RemoteEvent creation and management.
- Server logging utility.
- Initial server bootstrap.
- Startup validation and error handling.

Files created:

- `src/shared/Config.luau`
- `src/shared/Remotes.luau`
- `src/server/Util/Logger.luau`
- `src/server/init.server.luau`

Verification:

- Rojo build completed successfully.
- Server startup tested in Roblox Studio.
- Configuration validation tested using an invalid maximum-player setting.
- Configuration restored and startup verified.
- RemoteEvent creation verified.

Git commit:

`Complete Milestone 1A - Server Foundation`

A subsequent documentation update was also committed.

### Milestone 1B — Multiplayer Foundation

**Status: COMPLETE**

Implemented:

- Server-side player admission.
- Four-player maximum admission enforcement.
- Client readiness handshake.
- Server-side request rate limiting.
- Player cleanup on departure.
- Multiplayer admission handling.

Files created:

- `src/server/Util/RateLimiter.luau`
- `src/server/Services/PlayerService.luau`

Files replaced:

- `src/server/init.server.luau`
- `src/client/init.client.luau`
- `CLAUDE.md`

Verification:

| Test | Result |
|---|---|
| One-player test | Passed |
| Two-player test | Passed |
| Four-player test | Passed |
| Five-player admission test | Passed |

The five-player test confirmed that four players could be admitted and the additional player was kicked with:

`This office is full (4/4 players).`

The fifth-player test was verified through client-side output and the kick message. Independent server-side admission logs were not captured for that final test.

Git commit:

`Complete Milestone 1B - Multiplayer Foundation`

### Milestone 1C — Shared Game State

**Status: COMPLETE**

Implemented:

- Shared game-state types.
- Server-authoritative game phase management.
- Revision-based state snapshots.
- Public player roster snapshots.
- Snapshot validation on the client.
- Snapshot revision checks.
- Safe state broadcasting.
- Player admission and readiness integration.
- Join-gate integration.
- Game phase transition validation.

Files created:

- `src/shared/Types.luau`
- `src/server/Services/GameStateService.luau`

Files replaced:

- `src/server/Services/PlayerService.luau`
- `src/server/init.server.luau`
- `src/client/init.client.luau`

Supported game phases:

1. Lobby
2. Countdown
3. Workday
4. DayEnd
5. FinalAudit
6. WeekComplete

The allowed phase transitions are controlled by the server.

**Important design limitation:** Saturday-only enforcement for `FinalAudit` is deferred to the future clock and workweek system.

Verification:

| Test | Result |
|---|---|
| Rojo build | Passed |
| One-player snapshot | Passed |
| Two-player synchronization | Passed |
| Player departure update | Passed |
| Four-player synchronization | Passed |
| Five-player admission rejection | Passed |
| Phase transition sequence | Passed by observed client snapshots |

The four-player test confirmed that all four clients converged on:

`rev=8, phase=Lobby, players=4/4 (ready=4).`

The phase transition test produced the following client updates:

```text
rev=3, phase=Countdown
rev=4, phase=Workday
rev=5, phase=Lobby
```

The invalid transition from Lobby directly to WeekComplete was indirectly verified as rejected based on the subsequent observed transition sequence. Direct server-side test output was not captured.

The following were not independently verified:

- Direct server-side logging of invalid phase rejection.
- `ALLOW_LATE_JOIN=false` behavior.
- Late joining during an active Workday.
- Empty-office reset from a non-Lobby phase.
- Malformed, duplicate, or outdated snapshot rejection through dedicated tests.
- RateLimiter stress testing.
- Automated Luau static analysis.

Git commit:

`Complete Milestone 1C - Shared Game State`

The milestone and updated project documentation were pushed to the private GitHub repository.

### Milestone 1D — Lobby & Player Readiness

**Status: IMPLEMENTED & TESTED (Not yet committed or pushed to GitHub)**

Implemented:

- `LobbyService` and `LobbyController`.
- Server-authoritative player readiness and suggested roles.
- Lobby countdown and cancellation behavior.
- Countdown cancellation when a player joins or leaves.
- Readiness reset for remaining players after a departure during countdown.
- Role changes during countdown without cancelling it.
- Responsive lobby UI, including portrait and landscape layouts with scrolling.
- Independent rate limits for `SetReady`, `SetRole`, and `ClientReady`.
- Transactional lobby-state updates and post-commit error handling.
- Protected notification delivery so one recipient failure does not prevent other recipients from receiving notices.
- Corrected the corrupted disconnect-notice punctuation.

Files created:

- `src/server/Services/LobbyService.luau`
- `src/client/Controllers/LobbyController.luau`

Files replaced:

- `src/shared/Config.luau`
- `src/shared/Remotes.luau`
- `src/shared/Types.luau`
- `src/server/Services/PlayerService.luau`
- `src/server/Services/GameStateService.luau`
- `src/server/init.server.luau`
- `src/client/init.client.luau`

Verification:

| Test | Result |
|---|---|
| Rojo build after final `LobbyService` revision | Passed |
| Server startup and service initialization | Passed |
| All five RemoteEvents confirmed in Studio | Passed |
| Solo-player countdown start and cancellation | Passed |
| Role changes during countdown | Passed |
| `SetReady` and `SetRole` rate limiting | Passed |
| Two-player and four-player lobby synchronization | Passed |
| Four-player countdown start and completion | Passed |
| Unready during countdown | Passed |
| Player departure during countdown (remaining players reset to Not Ready) | Passed |
| Final two-player regression test for disconnect notice | Passed |
| Portrait and landscape UI layouts | Passed |

The final two-player regression test confirmed the exact notice:

`Player2 left the lobby. Countdown cancelled - please ready up again.`

Remaining unverified cases (not runtime-tested and not claimed as passed):

- Runtime late-join behavior during an active `Workday` was not directly tested.
- Deliberate transaction commit-failure injection was not performed.
- Deliberate snapshot-delivery and post-commit `Notice` failure injection was not performed.
- Gemini's final independent review covered the current `LobbyService`, `GameStateService`, and `PlayerService` only. It did not inspect every shared/configuration module.

Git commit:

Pending (Milestone 1D has not yet been committed or pushed to GitHub).

---

## 7. Current Configuration and Remote Events

### 7.1 Configuration

The current configuration includes:

| Setting | Current Value |
|---|---:|
| MAX_PLAYERS | 4 |
| MIN_PLAYERS_TO_START | 1 |
| ALLOW_LATE_JOIN | true |
| LOBBY_COUNTDOWN_SECONDS | 5 |
| RATE_LIMIT_MAX_REQUESTS | 5 |
| RATE_LIMIT_WINDOW_SECONDS | 2 |

These values describe the configuration at the completion of Milestone 1D (`LOBBY_COUNTDOWN_SECONDS` validation requires a whole number between 1 and 60 inclusive). Later milestones may modify or extend them.

### 7.2 Existing RemoteEvents

The existing remote system includes:

- `StateSnapshot`
- `Notice`
- `ClientReady`
- `SetReady`
- `SetRole`

---

## 8. Known Limitations and Outstanding Work

The following items must not be treated as completed features.

### 8.1 Testing Limitations

- No independent automated test suite exists yet.
- No confirmed strict Luau static-analysis report has been produced.
- Some earlier multiplayer tests were verified through client output rather than independent server logs.
- Dedicated malformed-snapshot tests remain outstanding.
- Runtime late-join behavior during an active `Workday` (including with `ALLOW_LATE_JOIN=false`) has not been directly tested.
- Deliberate transaction commit-failure injection has not been performed.
- Deliberate snapshot-delivery and post-commit `Notice` failure injection has not been performed.
- Gemini's final independent review of Milestone 1D covered `LobbyService`, `GameStateService`, and `PlayerService` only and did not inspect every shared/configuration module.

### 8.2 Gameplay Limitations

- No workweek clock exists yet.
- No accounting transaction system exists yet.
- No actual financial investigation system exists yet.
- No final audit gameplay exists yet.

### 8.3 Studio and Build Notes

- A generated `test-build.rbxl` file may appear as an untracked file in GitHub Desktop. Do not include it in normal source-code milestone commits.
- Roblox Studio has previously displayed a `Players.MaxPlayers=60` warning during local testing despite the configured four-player admission system. Server-side PlayerService admission enforcement was tested separately.
- An asset warning was observed for `rbxassetid://11569877547`, stating that the asset was not approved for the requester. This remains unresolved and is separate from the verified milestone systems.

---

## 9. Current Development Status

**Latest implemented and tested milestone:** Milestone 1D — Lobby & Player Readiness (pending GitHub commit and push)

**Next milestone:** Milestone 1E — Workweek Clock & Schedule

Milestone 1D has been implemented and tested in Roblox Studio, with remaining unverified edge cases documented honestly in Sections 6 and 8.1. It has not yet been committed or pushed to GitHub.

Milestone 1E has not been designed, approved, or implemented yet.

---

## 10. Milestone 1E — Workweek Clock & Schedule (Planned)

The intended scope includes:

- Server-authoritative workweek clock and time progression (`REAL_SECONDS_PER_GAME_HOUR`, Studio-only `DEV_TIME_MULTIPLIER`, periodic client resync).
- Weekday schedule (Monday–Friday, 9:00 AM–5:00 PM) and Saturday schedule (9:00 AM–7:00 PM), with Sunday skipped.
- Workday-to-`DayEnd` transitions and Saturday-only `FinalAudit` transition guard registered with `GameStateService`.
- Public clock state synchronization and lightweight client clock display.

No Milestone 1E code has been designed, approved, or implemented yet.

The Milestone 1E design must be reviewed and approved before code is written.

---

## 11. Development and Verification Rules

For every future milestone:

1. Inspect the current source files before designing changes.
2. Identify the exact files to create, replace, or modify.
3. Produce a design proposal before implementation.
4. Have the design independently reviewed.
5. Resolve architectural and security issues before approval.
6. Implement only the approved milestone scope.
7. Provide complete file contents and exact file paths.
8. Guide installation and replacement carefully.
9. Build with Rojo.
10. Test in Roblox Studio using progressive test cases.
11. Record actual results and clearly identify untested areas.
12. Update this document after the milestone is verified.
13. Commit and push the approved source and documentation changes.

Do not mark a feature complete simply because code has been written or reviewed. Completion requires the agreed implementation and verification evidence.

---

## 12. Documentation Accuracy

This file is the central project-status record.

All future updates must:

- Preserve verified milestone history.
- Record actual test results.
- Distinguish implementation from design.
- Identify incomplete testing.
- Avoid claiming that unverified features work.
- Record the current source structure accurately.
- Keep the next milestone clearly identified.

When project structure changes, update Section 3.

When a milestone is completed, update Sections 6, 8, 9, and any relevant milestone-specific sections.

**End of Project Status**