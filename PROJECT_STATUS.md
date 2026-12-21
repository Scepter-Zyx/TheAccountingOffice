# PROJECT STATUS — The Accounting Office

Last Updated: December 21, 2026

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
│   │   │   ├── GameStateService.luau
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