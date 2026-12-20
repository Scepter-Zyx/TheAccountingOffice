# PROJECT STATUS — The Accounting Office

Last Updated: December 20, 2026

## 1. Project Overview

**Project:** The Accounting Office  
**Platform:** Roblox  
**Language:** Luau  
**Development Method:** AI-assisted development  
**Primary AI Developer:** Claude  
**Secondary AI Reviewer:** Gemini  
**Version Control:** GitHub  
**Project Synchronization:** Rojo  

The game is a four-player cooperative accounting simulation focused on office management, bookkeeping, financial investigation, and reconciliation.

## 2. Development Environment

| Tool | Status |
|---|---|
| Roblox Studio | Installed |
| Visual Studio Code | Installed |
| Git | Installed |
| GitHub Desktop | Installed |
| Rojo CLI | Installed |
| Rojo Studio Plugin | Installed |
| Rojo synchronization | Verified |
| GitHub repository | Created |
| GitHub visibility | Private |
| Initial project backup | Pushed |

## 3. Current Project Structure

```text
TheAccountingOffice/
├── src/
│   ├── client/
│   │   └── init.client.luau
│   ├── server/
│   │   └── init.server.luau
│   └── shared/
│       └── Hello.luau
├── .gitattributes
├── .gitignore
├── aftman.toml
├── default.project.json
├── README.md
├── CLAUDE.md
└── PROJECT_STATUS.md
```

## 4. Completed Development

### Development Environment

- [x] Installed Roblox Studio.
- [x] Installed Visual Studio Code.
- [x] Installed Git and GitHub Desktop.
- [x] Installed Rojo CLI version 7.8.1.
- [x] Installed Rojo Studio Plugin.
- [x] Created initial Rojo project structure.
- [x] Connected Rojo to Roblox Studio.
- [x] Verified synchronization.
- [x] Successfully executed a server script.
- [x] Successfully executed a client script.
- [x] Created private GitHub repository.
- [x] Pushed initial project to GitHub.

### Current Test Scripts

`src/server/init.server.luau`

```lua
print("THE ACCOUNTING OFFICE")
print("Server connection successful!")
print("Welcome to the accounting team.")
```

The server script has been verified in Roblox Studio Output.

The existing client initialization script also successfully prints:

```text
Hello world, from client!
```

### Known Warning

Roblox Studio displayed an asset permission warning:

`Asset is not approved for the requester`

The source of this warning has not yet been investigated. It is not currently preventing the tested scripts from running.

## 5. Current Development Stage

**Stage 0: Development Environment Setup**

Status: COMPLETED.

**Stage 1: Core Multiplayer Foundation**

Status: NOT STARTED.

## 6. Planned Development Roadmap

### Stage 1 — Core Foundation

- [ ] Server initialization.
- [ ] Player joining and leaving management.
- [ ] Four-player capacity management.
- [ ] Lobby system.
- [ ] Player readiness system.
- [ ] Shared game state.
- [ ] Basic multiplayer testing.

### Stage 2 — Game Clock

- [ ] Server-controlled game clock.
- [ ] Weekday schedule.
- [ ] Saturday schedule.
- [ ] Sunday rest day.
- [ ] Daily transitions.
- [ ] Workday deadlines.

### Stage 3 — Accounting System

- [ ] Chart of Accounts.
- [ ] Journal entry system.
- [ ] Debit and credit validation.
- [ ] General Ledger.
- [ ] Actual balance management.
- [ ] Recorded balance management.
- [ ] Transaction history.

### Stage 4 — Documents and Evidence

- [ ] Document generation.
- [ ] Document collection.
- [ ] Document verification.
- [ ] Document filing.
- [ ] Evidence cross-referencing.
- [ ] Document status management.

### Stage 5 — Office Operations

- [ ] Interactive computers.
- [ ] Printers.
- [ ] Photocopiers.
- [ ] Filing cabinets.
- [ ] Office supplies.
- [ ] Equipment maintenance.

### Stage 6 — Investigation and Reconciliation

- [ ] Discrepancy detection.
- [ ] Evidence investigation.
- [ ] Bank reconciliation.
- [ ] Correction approvals.
- [ ] Audit trail.

### Stage 7 — Weekly Progression

- [ ] Daily transaction generation.
- [ ] Random solvable events.
- [ ] Daily objectives.
- [ ] Saturday final audit.
- [ ] Final submission.
- [ ] Team performance rating.

### Stage 8 — Interface and Polish

- [ ] Main dashboard.
- [ ] Accounting terminal.
- [ ] Document interface.
- [ ] Reconciliation interface.
- [ ] Final submission interface.
- [ ] Sound and visual feedback.
- [ ] Performance optimization.
- [ ] PC and mobile testing.

## 7. Important Architecture Requirements

- Financial calculations must be server-authoritative.
- Actual balance must never be exposed to ordinary clients.
- Clients must not directly modify financial records.
- Journal entries must follow double-entry accounting.
- Transactions must be validated and protected against duplication.
- Shared equipment must be synchronized.
- Players must be able to join and leave without corrupting game state.

## 8. Current Next Task

Build the initial multiplayer foundation.

Recommended implementation order:

1. Review existing scripts and project configuration.
2. Create a server initialization module.
3. Implement player joining and leaving management.
4. Enforce a maximum of four players.
5. Implement a basic lobby and readiness system.
6. Test with multiple Roblox Studio clients.

Do not begin accounting mechanics until the multiplayer foundation is tested.

## 9. Session Handoff Instructions

At the end of every development session:

1. Update this document.
2. Record all created and modified files.
3. Record which features were successfully tested.
4. Record incomplete features and known bugs.
5. Record the exact next development task.
6. Identify any uncommitted or unpushed changes.

Never mark a feature as completed and tested unless it has actually been verified.

This file is the project's development progress reference. Always inspect it before continuing work.
## Milestone 1A — Complete

Status: Completed and tested in Roblox Studio.
GitHub: Committed and pushed.

### Files implemented
- src/shared/Config.luau
- src/shared/Remotes.luau
- src/server/Util/Logger.luau
- src/server/init.server.luau

### Tests completed
- Configuration validation: Passed.
- Invalid MAX_PLAYERS test: Passed.
- RemoteEvent creation: Passed.
- Server startup and error handling: Passed.
- Final startup test after restoring configuration: Passed.
- Rojo build: Passed.

### Known notes
- Creator Dashboard Maximum Visitor Count is set to 4.
- Roblox Studio still reports Players.MaxPlayers as 60 during testing.
- An unrelated Roblox asset permission warning appears in Output.
- No actual gameplay systems have been implemented yet.

### Next milestone
Milestone 1B — Multiplayer Foundation.
Do not begin until the Milestone 1A completion is recorded and reviewed.