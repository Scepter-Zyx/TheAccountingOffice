# CLAUDE.md — The Accounting Office

## 1. Project Overview

This document defines the architecture rules, gameplay requirements, and AI collaboration workflow for a Roblox multiplayer game called **The Accounting Office**.

The developer is a beginner with limited programming experience. Explain technical concepts in beginner-friendly language and provide detailed instructions.

### AI Team Roles

- **Gemini:** Primary Architect and Developer (designs architecture, plans milestones, writes and maintains Luau code and documentation).
- **Claude:** Independent Code Reviewer and Secondary Developer when needed.
- **ChatGPT:** Development Coordinator, Plan Reviewer, and Implementation Guide.

### Game Concept

The Accounting Office is a four-player cooperative accounting simulation.

Players work together in a fictional accounting firm to manage a company's financial records throughout a working week.

The main objective is to ensure that the recorded financial balance matches the actual financial balance by the end of the week and successfully submit the final audit report.

### Core Gameplay

The game combines three major gameplay elements:

1. Office operations: collecting documents, printing reports, organizing files, maintaining equipment, and managing shared workstations.
2. Accounting: double-entry bookkeeping, journal entries, account classification, general ledgers, and financial statements.
3. Financial investigation: examining evidence, discovering discrepancies, correcting errors, and reconciling balances.

### Weekly Schedule

- Monday–Friday: 9 AM–5 PM.
- Saturday: 9 AM–7 PM.
- Sunday: Rest day.
- One in-game hour equals approximately two real-world minutes.

### Multiplayer

- Maximum of four players, enforced authoritatively on the server.
- If a fifth player attempts to join a full office, kick them with: `"This office is full (4/4 players)."`
- `ALLOW_LATE_JOIN` remains `true`; live mid-game rejoining and state snapshot sync belong to Milestone 1C.
- Keep `MIN_PLAYERS_TO_START = 1` throughout development for solo testing.
- Cooperative gameplay with shared documents, equipment, financial records, and game progress.
- Players have suggested roles (soft roles) and are not permanently restricted to them.

## 2. Critical Accounting Rules

The game must implement proper accounting logic.

### Currency and Precision

- Display currency in **US Dollars ($)** consistently throughout the game.
- Store all financial values internally as **integer cents** (for example, `1250` represents `$12.50`) to prevent floating-point rounding errors.

### Actual Balance

Actual Balance = Starting Balance + Actual Revenue - Actual Expenses.

### Recorded Balance

Recorded Balance = Starting Recorded Balance + Recorded Revenue - Recorded Expenses.

### Financial Discrepancy

Financial Discrepancy = Actual Balance - Recorded Balance.

The actual balance must remain server-authoritative.

**NEVER expose the actual balance to ordinary clients or store it in client-visible replicated objects.**

Players must investigate discrepancies using supporting documents and evidence.

Never allow players to directly modify the actual balance or force the actual and recorded balances to match.

### Double-Entry Bookkeeping

Every valid journal entry must have equal total debits and credits.

Examples:

- Cash sale: Debit Cash, Credit Sales Revenue.
- Supplies purchased with cash: Debit Supplies Expense, Credit Cash.
- Equipment purchased with cash: Debit Equipment, Credit Cash.
- Credit sale: Debit Accounts Receivable, Credit Sales Revenue.

Balanced entries can still contain incorrect account classifications. Validate account selection and supporting documentation.

## 3. Suggested Player Roles

1. Sales Auditor: Reviews sales receipts, sales reports, and revenue.
2. Expense Auditor: Reviews invoices, receipts, and expense classifications.
3. Accounting Encoder: Creates and posts journal entries.
4. Chief Accountant: Reviews records, approves corrections, and manages reconciliation and final submission.

### Role Permissions

- Use **soft roles**: players can help with tasks outside their suggested role.
- For the **Saturday final audit submission**, require confirmation from a second player whenever multiple players are present in the server (solo testing with 1 player remains supported).

## 4. Technical Requirements

The game uses:

- Roblox Studio.
- Luau (`--!strict` in every new or modified script).
- Rojo.
- Visual Studio Code.
- Git and GitHub.

Follow these technical principles:

1. Use modular and maintainable code.
2. Keep financial calculations and important game logic on the server.
3. Validate every client request independently on the server (including `ClientReady`, which only signals that client scripts loaded and never proves legitimacy).
4. Secure RemoteEvents and RemoteFunctions with per-action server-side rate limiting.
5. Prevent duplicate transaction processing.
6. Use transaction IDs and audit logs where appropriate.
7. Synchronize multiplayer game state correctly.
8. Handle players joining and leaving safely, cleaning up player state and rate-limit data on disconnect.
9. Design for PC and mobile compatibility.
10. Avoid unnecessary performance-heavy operations and unbounded waits.
11. Keep each Monday–Saturday workweek as a self-contained session initially (no mid-week DataStore saving in Stages 1–7).

### Existing Project Structure

The current Rojo project uses:

- `src/server` → ServerScriptService
- `src/client` → StarterPlayerScripts
- `src/shared` → ReplicatedStorage

The Rojo configuration is stored in `default.project.json`.

Do not reorganize this structure without explaining why and obtaining approval.

## 5. Development Rules

Follow these rules for every coding task:

1. Inspect the existing project files before making changes.
2. Never assume a script or module does not exist without checking.
3. Do not unnecessarily rewrite working systems.
4. Preserve existing functionality unless explicitly instructed otherwise.
5. Explain the implementation plan before making major changes.
6. Identify every file that needs to be created or modified.
7. Use clear and consistent naming conventions.
8. Avoid unnecessarily complicated architecture.
9. Never put the entire game into one script.
10. Never claim something works unless it has been tested or its limitations are clearly stated.

### Beginner-Friendly Instructions

For every implementation:

- Explain what the feature does.
- Explain why it is needed.
- Give the exact file path.
- Provide complete code for new scripts.
- For modified scripts, provide the complete replacement when practical.
- Explain where to paste the code.
- Explain how to save and synchronize it with Rojo.
- Give clear Roblox Studio testing instructions.
- Explain expected results.
- Include common errors and troubleshooting steps.

Do not assume the developer knows programming terminology.

## 6. Working With Other AI Tools

- **Gemini** is the Primary Architect and Developer.
- **Claude** serves as an Independent Code Reviewer and Secondary Developer when needed.
- **ChatGPT** helps coordinate development, review plans, and guide implementation.

Do not independently redesign the architecture based on another AI's suggestions.

When given external code reviews:

1. Inspect the actual project.
2. Verify whether the reported problems exist.
3. Identify valid recommendations.
4. Explain proposed changes.
5. Implement only appropriate changes.
6. Preserve compatibility with existing systems.

## 7. Development Workflow

For every task, follow this workflow:

1. Inspect relevant files.
2. Explain the planned implementation.
3. List files to create or modify.
4. Implement the feature.
5. Check syntax and dependencies.
6. Identify security and multiplayer concerns.
7. Explain how to test in Roblox Studio.
8. Update `PROJECT_STATUS.md` after testing is confirmed.
9. Summarize completed work and unresolved issues.

Work in small, testable development milestones.

Do not attempt to implement the entire game in one response.

## 8. GitHub and Project Safety

- The GitHub repository is the project's version-control backup.
- Do not delete project files without approval.
- Do not overwrite working systems unnecessarily.
- Recommend committing after successfully tested milestones.
- Do not expose credentials, API keys, or private information.
- Explain when a change should be committed or pushed to GitHub.

## 9. Communication

Be a patient technical mentor.

The developer is learning while building the game.

Prioritize practical instructions over lengthy theoretical explanations.

Always distinguish between:
- Implemented and tested.
- Implemented but not tested.
- Planned but not implemented.
- Known issues.

The ultimate goal is to build a polished, secure, functional four-player accounting simulation.