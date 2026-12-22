--!strict
--[[
	GameStateService.luau  (server service)

	Sole authoritative owner of:
	  - currentPhase (6-phase state machine)
	  - revision (+1 per committed logical state change)
	  - StateSnapshot construction, invariant validation, and failure-safe delivery

	TRANSACTIONAL MODEL (Prepare -> Validate -> Commit):
	  1. All candidate state (phase, lobby state object, optional staged ClientReady)
	     is validated BEFORE any live state is mutated.
	  2. On validation failure, live state is untouched and revision does NOT change.
	  3. On commit, the single-assignment commitFn executes first; only if it succeeds
	     do currentPhase and revision update.
	  4. After commit, all post-commit operations (StateSnapshot delivery, Notice
	     delivery, and logging) are exception-safe and per-recipient isolated so a
	     delivery or logging failure never propagates out, never rolls back
	     authoritative server state, and never blocks remaining recipients.
	  5. If emergency departure recovery or an unrecoverable countdown failure occurs,
	     markLobbyUnhealthy() locks further lobby mutations and launches safely.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Types = require(ReplicatedStorage.Shared.Types)
local Logger = require(script.Parent.Parent.Util.Logger)
local PlayerService = require(script.Parent.PlayerService)

local log = Logger.new("GameStateService")

export type TransitionGuard = (fromPhase: Types.GamePhase, toPhase: Types.GamePhase) -> (boolean, string?)

export type LobbyPlayerState = {
	isReady: boolean,
	role: Types.SuggestedRole?,
}

export type LobbyStateObject = {
	players: { [number]: LobbyPlayerState },
	countdownSeconds: number?,
	countdownToken: number,
}

export type PostCommitNotice = {
	message: string,
	level: PlayerService.NoticeLevel,
}

export type PreparedLobbyChange = {
	nextLobbyState: LobbyStateObject,
	nextPhase: Types.GamePhase?,
	commitFn: () -> (),
	postCommitNotice: PostCommitNotice?,
}

export type LobbyIntegration = {
	getLiveState: () -> LobbyStateObject,
	preparePlayerAdmitted: (player: Player, currentPhase: Types.GamePhase) -> PreparedLobbyChange,
	preparePlayerRemoved: (player: Player, currentPhase: Types.GamePhase) -> PreparedLobbyChange,
	prepareEmergencyRecovery: (admittedUserIds: { number }) -> PreparedLobbyChange,
}

export type StateTransaction = {
	reason: string,
	nextPhase: Types.GamePhase?,
	proposedLobbyState: LobbyStateObject?,
	commitFn: (() -> ())?,
	stagedReadyUserId: number?,
	allowUnhealthyRecovery: boolean?,
}

local VALID_NOTICE_LEVELS: { [string]: boolean } = table.freeze({
	info = true,
	warn = true,
	error = true,
})

-- Structural phase transition whitelist.
-- Schedule-specific restrictions (such as Saturday-only FinalAudit) are added
-- in Milestone 1E via setTransitionGuard().
local ALLOWED_TRANSITIONS: { [Types.GamePhase]: { [Types.GamePhase]: boolean } } = table.freeze({
	Lobby = table.freeze({
		Countdown = true,
	}),
	Countdown = table.freeze({
		Lobby = true,
		Workday = true,
	}),
	Workday = table.freeze({
		DayEnd = true,
		FinalAudit = true,
		Lobby = true,
	}),
	DayEnd = table.freeze({
		Workday = true,
		FinalAudit = true,
		Lobby = true,
	}),
	FinalAudit = table.freeze({
		WeekComplete = true,
		Lobby = true,
	}),
	WeekComplete = table.freeze({
		Lobby = true,
	}),
})

local started = false
local stateSnapshotRemote: RemoteEvent? = nil
local currentPhase: Types.GamePhase = Types.Phases.LOBBY
local revision = 0
local transitionGuard: TransitionGuard? = nil
local lobbyIntegration: LobbyIntegration? = nil
local lobbyIntegrationHealthy = true

local GameStateService = {}

local function isFiniteWholeNumber(value: unknown): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
		and value % 1 == 0
end

local function isValidPhase(value: unknown): boolean
	return type(value) == "string" and Types.ValidPhases[value] == true
end

local function isValidRoleValue(value: unknown): boolean
	return value == nil or (type(value) == "string" and Types.ValidRoles[value] == true)
end

-- Validates a post-commit notice and delivers it per-recipient inside individual pcalls.
-- Never throws back to callers and never lets one recipient's error block other recipients.
local function notifyEligiblePlayers(notice: unknown, context: string)
	local resolvedContext = if type(context) == "string" and context ~= "" then context else "unspecified context"

	if type(notice) ~= "table" then
		pcall(log.warn, "Skipped post-commit notice (%s): notice payload is not a table.", resolvedContext)
		return
	end

	local noticeTable = notice :: { [string]: unknown }
	local message = noticeTable.message
	local level = noticeTable.level

	if type(message) ~= "string" or string.match(message, "%S") == nil then
		pcall(log.warn, "Skipped post-commit notice (%s): message must be non-empty text.", resolvedContext)
		return
	end

	if type(level) ~= "string" or VALID_NOTICE_LEVELS[level] ~= true then
		pcall(log.warn, "Skipped post-commit notice (%s): invalid notice level '%s'.", resolvedContext, tostring(level))
		return
	end

	local validMessage = message :: string
	local validLevel = level :: PlayerService.NoticeLevel

	local listOk, recipients = pcall(function(): { Player }
		return Players:GetPlayers()
	end)
	if not listOk or type(recipients) ~= "table" then
		pcall(
			log.warn,
			"Skipped post-commit notice (%s): failed to read player list: %s",
			resolvedContext,
			tostring(recipients)
		)
		return
	end

	for _, player in recipients :: { Player } do
		local ok, err = pcall(function()
			if player.Parent == Players and PlayerService.isAdmitted(player) and PlayerService.isClientReady(player) then
				PlayerService.sendNotice(player, validMessage, validLevel)
			end
		end)
		if not ok then
			pcall(
				log.warn,
				"Failed post-commit notice delivery (%s) for %s: %s",
				resolvedContext,
				tostring(player),
				tostring(err)
			)
		end
	end
end

-- Validates candidate lobby state against the authoritative admitted roster and builds
-- a brand-new whitelist-only StateSnapshot. Returns (nil, errorReason) on any invariant violation.
local function buildAndValidateCandidateSnapshot(
	proposedPhase: Types.GamePhase,
	nextRevision: number,
	lobbyState: unknown,
	stagedReadyUserId: number?
): (Types.StateSnapshot?, string?)
	if type(lobbyState) ~= "table" then
		return nil, "lobby state is not a table"
	end

	local lobbyTable = lobbyState :: { [string]: unknown }

	if not isFiniteWholeNumber(lobbyTable.countdownToken) or (lobbyTable.countdownToken :: number) < 0 then
		return nil, "lobby countdownToken must be a non-negative whole number"
	end

	local countdownSeconds = lobbyTable.countdownSeconds
	if proposedPhase == Types.Phases.COUNTDOWN then
		if
			not isFiniteWholeNumber(countdownSeconds)
			or (countdownSeconds :: number) < 1
			or (countdownSeconds :: number) > Config.LOBBY_COUNTDOWN_SECONDS
		then
			return nil, "Countdown phase requires whole countdownSeconds between 1 and LOBBY_COUNTDOWN_SECONDS"
		end
	else
		if countdownSeconds ~= nil then
			return nil, "non-Countdown phase must have countdownSeconds = nil"
		end
	end

	if type(lobbyTable.players) ~= "table" then
		return nil, "lobby players map is not a table"
	end

	local lobbyPlayers = lobbyTable.players :: { [any]: unknown }
	local admittedRecords = PlayerService.getAdmittedPlayers()

	if #admittedRecords > Config.MAX_PLAYERS then
		return nil, "admitted roster exceeds Config.MAX_PLAYERS"
	end

	local admittedUserIds: { [number]: boolean } = {}
	local publicPlayers: { Types.PublicPlayerInfo } = {}

	for _, record in admittedRecords do
		local uid = record.userId
		admittedUserIds[uid] = true

		local rawLobbyEntry = lobbyPlayers[uid]
		if type(rawLobbyEntry) ~= "table" then
			return nil, "missing lobby state record for admitted UserId " .. tostring(uid)
		end

		local lobbyEntry = rawLobbyEntry :: { [string]: unknown }
		if type(lobbyEntry.isReady) ~= "boolean" then
			return nil, "invalid isReady value for UserId " .. tostring(uid)
		end

		if not isValidRoleValue(lobbyEntry.role) then
			return nil, "invalid role value for UserId " .. tostring(uid)
		end

		local effectiveClientReady = if stagedReadyUserId ~= nil and uid == stagedReadyUserId
			then true
			else record.clientReady

		table.insert(publicPlayers, {
			userId = uid,
			name = record.name,
			displayName = record.displayName,
			clientReady = effectiveClientReady,
			isReady = lobbyEntry.isReady :: boolean,
			role = lobbyEntry.role :: Types.SuggestedRole?,
		})
	end

	-- Reject orphaned/stale player records in lobby state that are not in the admitted roster.
	for key in pairs(lobbyPlayers) do
		if type(key) ~= "number" or not admittedUserIds[key] then
			return nil, "stale or orphaned lobby record for UserId " .. tostring(key)
		end
	end

	-- Keep roster ordering consistent across all clients.
	table.sort(publicPlayers, function(a: Types.PublicPlayerInfo, b: Types.PublicPlayerInfo): boolean
		return a.userId < b.userId
	end)

	local snapshot: Types.StateSnapshot = {
		revision = nextRevision,
		phase = proposedPhase,
		maxPlayers = Config.MAX_PLAYERS,
		playerCount = #publicPlayers,
		players = publicPlayers,
		allowLateJoin = Config.ALLOW_LATE_JOIN,
		countdownSeconds = countdownSeconds :: number?,
	}

	return snapshot, nil
end

-- Failure-safe delivery: protects player-list lookup and each recipient's eligibility
-- checks + FireClient inside individual pcalls. Individual delivery failures are logged
-- safely, never block remaining recipients, and never roll back committed server state.
local function broadcastSnapshotSafely(snapshot: Types.StateSnapshot): number
	if stateSnapshotRemote == nil then
		return 0
	end

	local remote = stateSnapshotRemote

	local listOk, recipients = pcall(function(): { Player }
		return Players:GetPlayers()
	end)
	if not listOk or type(recipients) ~= "table" then
		pcall(
			log.warn,
			"Failed to read player list for StateSnapshot rev %d: %s",
			snapshot.revision,
			tostring(recipients)
		)
		return 0
	end

	local deliveredCount = 0

	for _, player in recipients :: { Player } do
		local ok, sentOrErr = pcall(function(): boolean
			if player.Parent == Players and PlayerService.isAdmitted(player) and PlayerService.isClientReady(player) then
				remote:FireClient(player, snapshot)
				return true
			end
			return false
		end)

		if ok then
			if sentOrErr == true then
				deliveredCount += 1
			end
		else
			pcall(
				log.warn,
				"Failed to deliver StateSnapshot rev %d to %s: %s",
				snapshot.revision,
				tostring(player),
				tostring(sentOrErr)
			)
		end
	end

	return deliveredCount
end

local function isValidPreparedChange(value: unknown): boolean
	if type(value) ~= "table" then
		return false
	end

	local prepared = value :: { [string]: unknown }
	if type(prepared.nextLobbyState) ~= "table" or type(prepared.commitFn) ~= "function" then
		return false
	end

	if prepared.nextPhase ~= nil and not isValidPhase(prepared.nextPhase) then
		return false
	end

	return true
end

function GameStateService.getPhase(): Types.GamePhase
	return currentPhase
end

function GameStateService.getRevision(): number
	return revision
end

function GameStateService.isLobbyHealthy(): boolean
	return lobbyIntegrationHealthy
end

function GameStateService.markLobbyUnhealthy(reason: string)
	if lobbyIntegrationHealthy then
		lobbyIntegrationHealthy = false
		log.error("Lobby integration marked UNHEALTHY (fail-closed lock active): %s", tostring(reason))
	else
		log.error("Lobby integration remains UNHEALTHY: %s", tostring(reason))
	end
end

-- Lobby and Countdown are pre-match phases; newcomers may still join within MAX_PLAYERS
-- (and cancel an active countdown). Workday, DayEnd, FinalAudit, and WeekComplete are in-match.
function GameStateService.isMatchInProgress(): boolean
	return currentPhase ~= Types.Phases.LOBBY and currentPhase ~= Types.Phases.COUNTDOWN
end

function GameStateService.canTransitionTo(nextPhase: Types.GamePhase): boolean
	if not isValidPhase(nextPhase) then
		return false
	end

	if nextPhase == currentPhase then
		return false
	end

	local allowedForCurrent = ALLOWED_TRANSITIONS[currentPhase]
	return allowedForCurrent ~= nil and allowedForCurrent[nextPhase] == true
end

--[[
	GameStateService.setTransitionGuard(guard?)
	Optional server-only hook for Milestone 1E+ (e.g. blocking FinalAudit before
	Saturday ends). Returning false or raising an error fails closed.
]]
function GameStateService.setTransitionGuard(guard: TransitionGuard?)
	transitionGuard = guard
end

function GameStateService.setLobbyIntegration(integration: LobbyIntegration?)
	lobbyIntegration = integration
end

--[[
	GameStateService.commitTransaction(tx) -> (boolean, string?)
	Core Prepare -> Validate -> Commit entry point.
	Validates phase transitions, guards, and the full candidate StateSnapshot
	BEFORE invoking commitFn or updating currentPhase/revision.
]]
function GameStateService.commitTransaction(tx: StateTransaction): (boolean, string?)
	if not started then
		local message = "GameStateService has not been started yet"
		log.error("Transaction rejected (%s): %s.", tostring(tx.reason), message)
		return false, message
	end

	if not lobbyIntegrationHealthy and tx.allowUnhealthyRecovery ~= true then
		local message = "lobby integration is unhealthy (fail-closed lock active)"
		log.error("Transaction rejected (%s): %s.", tostring(tx.reason), message)
		return false, message
	end

	local proposedPhase = if tx.nextPhase ~= nil then tx.nextPhase else currentPhase
	local phaseIsChanging = (proposedPhase ~= currentPhase)

	if phaseIsChanging then
		if not isValidPhase(proposedPhase) then
			local message = "Unknown game phase '" .. tostring(proposedPhase) .. "'"
			log.warn("Transaction rejected (%s): %s.", tx.reason, message)
			return false, message
		end

		if not GameStateService.canTransitionTo(proposedPhase) then
			local message = string.format("Transition %s -> %s is not allowed", currentPhase, proposedPhase)
			log.warn("Transaction rejected (%s): %s.", tx.reason, message)
			return false, message
		end

		if transitionGuard ~= nil then
			local ok, allowed, guardReason = pcall(transitionGuard, currentPhase, proposedPhase)
			if not ok then
				local message = "Transition guard errored (fail-closed): " .. tostring(allowed)
				log.error("Transaction rejected (%s): %s", tx.reason, message)
				return false, message
			end

			if type(allowed) ~= "boolean" then
				local message = "Transition guard returned non-boolean (fail-closed)"
				log.error("Transaction rejected (%s): %s", tx.reason, message)
				return false, message
			end

			if not allowed then
				local message = if type(guardReason) == "string" and guardReason ~= ""
					then guardReason
					else "Blocked by transition guard"
				log.warn("Transaction rejected (%s): %s", tx.reason, message)
				return false, message
			end
		end
	end

	local lobbyStateToValidate: unknown = tx.proposedLobbyState
	if lobbyStateToValidate == nil then
		if lobbyIntegration == nil then
			local message = "no LobbyIntegration is registered (fail-closed)"
			log.error("Transaction rejected (%s): %s.", tx.reason, message)
			return false, message
		end

		local ok, liveState = pcall(lobbyIntegration.getLiveState)
		if not ok then
			local message = "LobbyIntegration.getLiveState() errored: " .. tostring(liveState)
			log.error("Transaction rejected (%s): %s.", tx.reason, message)
			return false, message
		end
		lobbyStateToValidate = liveState
	end

	local nextRevision = revision + 1
	local candidateSnapshot, validationError =
		buildAndValidateCandidateSnapshot(proposedPhase, nextRevision, lobbyStateToValidate, tx.stagedReadyUserId)

	if candidateSnapshot == nil then
		local message = "snapshot validation failed: " .. tostring(validationError)
		log.error("Transaction rejected (%s): %s.", tx.reason, message)
		return false, message
	end

	-- A proposed LobbyService state must always have a matching commit
	-- function. Otherwise, the snapshot could be broadcast without the
	-- corresponding live lobby state being committed.
	if tx.proposedLobbyState ~= nil and tx.commitFn == nil then
		local message = "Proposed lobby state requires a commit function."
		log.error("Transaction rejected (%s): %s", tx.reason, message)
		return false, message
	end

	-- Synchronous commit phase (zero yields).
	if tx.commitFn ~= nil then
		local ok, err = pcall(tx.commitFn)
		if not ok then
			local message = "commitFn threw an error: " .. tostring(err)
			log.error("Transaction aborted before phase/revision update (%s): %s.", tx.reason, message)
			return false, message
		end
	end

	local previousPhase = currentPhase
	currentPhase = proposedPhase
	revision = nextRevision

	-- Authoritative commit is complete. All post-commit operations below are strictly
	-- exception-safe so no broadcast or logging error can propagate out or trigger rollback.
	if phaseIsChanging then
		pcall(log.info, "Phase changed: %s -> %s (%s).", previousPhase, currentPhase, tx.reason)
	end

	local broadcastOk, deliveredOrErr = pcall(broadcastSnapshotSafely, candidateSnapshot)
	local delivered = 0
	if broadcastOk and type(deliveredOrErr) == "number" then
		delivered = deliveredOrErr
	elseif not broadcastOk then
		pcall(
			log.warn,
			"Unexpected error during post-commit StateSnapshot broadcast (rev %d, %s): %s",
			candidateSnapshot.revision,
			tx.reason,
			tostring(deliveredOrErr)
		)
	end

	pcall(
		log.debug,
		"State rev %d (%s): phase=%s, players=%d/%d, countdown=%s, sentTo=%d ready client(s).",
		candidateSnapshot.revision,
		tx.reason,
		candidateSnapshot.phase,
		candidateSnapshot.playerCount,
		candidateSnapshot.maxPlayers,
		tostring(candidateSnapshot.countdownSeconds),
		delivered
	)

	return true, nil
end

--[[
	GameStateService.setPhase(nextPhase, reason?) -> (boolean, string?)
	Convenience wrapper around commitTransaction() for direct phase changes.
]]
function GameStateService.setPhase(nextPhase: Types.GamePhase, reason: string?): (boolean, string?)
	local changeReason = if type(reason) == "string" and reason ~= ""
		then reason
		else string.format("phase %s -> %s", currentPhase, tostring(nextPhase))

	return GameStateService.commitTransaction({
		reason = changeReason,
		nextPhase = nextPhase,
	})
end

function GameStateService.getPublicSnapshot(): Types.StateSnapshot?
	if lobbyIntegration == nil then
		return nil
	end

	local ok, liveState = pcall(lobbyIntegration.getLiveState)
	if not ok then
		log.error("getPublicSnapshot() failed: %s", tostring(liveState))
		return nil
	end

	local snapshot, err = buildAndValidateCandidateSnapshot(currentPhase, revision, liveState, nil)
	if snapshot == nil then
		log.error("getPublicSnapshot() validation failed: %s", tostring(err))
		return nil
	end

	return snapshot
end

-- Transactional admission handler registered with PlayerService.
-- Pre-commit failures return false so PlayerService rolls back admission.
-- Once committed, post-commit notice delivery is isolated and never invalidates admission.
local function handlePlayerAdmission(player: Player): (boolean, string?)
	if not lobbyIntegrationHealthy then
		return false, "lobby integration is unhealthy"
	end

	if lobbyIntegration == nil then
		return false, "no LobbyIntegration is registered"
	end

	local ok, prepared = pcall(lobbyIntegration.preparePlayerAdmitted, player, currentPhase)
	if not ok or not isValidPreparedChange(prepared) then
		local detail = if not ok then tostring(prepared) else "invalid PreparedLobbyChange returned"
		return false, "preparePlayerAdmitted failed: " .. detail
	end

	local change = prepared :: PreparedLobbyChange
	local committed, commitErr = GameStateService.commitTransaction({
		reason = "player admitted: " .. player.Name,
		nextPhase = change.nextPhase,
		proposedLobbyState = change.nextLobbyState,
		commitFn = change.commitFn,
	})

	if not committed then
		return false, commitErr
	end

	if change.postCommitNotice ~= nil then
		notifyEligiblePlayers(change.postCommitNotice, "post-commit admission for " .. player.Name)
	end

	return true, nil
end

-- Transactional ClientReady handler registered with PlayerService.
local function handleClientReady(player: Player, commitReady: () -> ()): (boolean, string?)
	return GameStateService.commitTransaction({
		reason = "client ready: " .. player.Name,
		commitFn = commitReady,
		stagedReadyUserId = player.UserId,
	})
end

-- Transactional emergency departure recovery (never mutates live state before validation).
local function runEmergencyDepartureRecovery(departedPlayerName: string)
	if lobbyIntegration == nil then
		GameStateService.markLobbyUnhealthy("Departure recovery failed: no LobbyIntegration registered")
		return
	end

	local admittedRecords = PlayerService.getAdmittedPlayers()
	local admittedUserIds: { number } = {}
	for _, record in admittedRecords do
		table.insert(admittedUserIds, record.userId)
	end

	local ok, prepared = pcall(lobbyIntegration.prepareEmergencyRecovery, admittedUserIds)
	if not ok or not isValidPreparedChange(prepared) then
		local detail = if not ok then tostring(prepared) else "invalid PreparedLobbyChange from emergency recovery"
		GameStateService.markLobbyUnhealthy("prepareEmergencyRecovery failed: " .. detail)
		return
	end

	local recovery = prepared :: PreparedLobbyChange
	local recoveryPhase: Types.GamePhase? = if currentPhase == Types.Phases.COUNTDOWN
			or (#admittedUserIds == 0 and currentPhase ~= Types.Phases.LOBBY)
		then Types.Phases.LOBBY
		else nil

	local committed, commitErr = GameStateService.commitTransaction({
		reason = "emergency departure recovery after " .. departedPlayerName,
		nextPhase = recoveryPhase,
		proposedLobbyState = recovery.nextLobbyState,
		commitFn = recovery.commitFn,
		allowUnhealthyRecovery = true,
	})

	if not committed then
		GameStateService.markLobbyUnhealthy("Emergency recovery commit failed: " .. tostring(commitErr))
		return
	end

	if #admittedUserIds > 0 then
		notifyEligiblePlayers({
			message = "Lobby state was reset after a player disconnect. Please ready up again.",
			level = "warn",
		}, "emergency departure recovery after " .. departedPlayerName)
	end
end

local function handlePlayerRemoved(player: Player)
	local remainingCount = PlayerService.getAdmittedCount()

	if lobbyIntegration ~= nil and lobbyIntegrationHealthy then
		local ok, prepared = pcall(lobbyIntegration.preparePlayerRemoved, player, currentPhase)
		if ok and isValidPreparedChange(prepared) then
			local change = prepared :: PreparedLobbyChange
			local targetPhase: Types.GamePhase? = change.nextPhase
			local reason = "player removed: " .. player.Name

			if remainingCount == 0 and currentPhase ~= Types.Phases.LOBBY then
				targetPhase = Types.Phases.LOBBY
				reason = reason .. " + empty-office reset to Lobby"
			end

			local committed, commitErr = GameStateService.commitTransaction({
				reason = reason,
				nextPhase = targetPhase,
				proposedLobbyState = change.nextLobbyState,
				commitFn = change.commitFn,
			})

			if committed then
				if change.postCommitNotice ~= nil and remainingCount > 0 then
					notifyEligiblePlayers(change.postCommitNotice, "post-commit departure for " .. player.Name)
				end
				return
			end

			log.error(
				"Normal departure transaction failed for %s: %s. Running emergency recovery.",
				player.Name,
				tostring(commitErr)
			)
		else
			local detail = if not ok then tostring(prepared) else "invalid PreparedLobbyChange"
			log.error(
				"preparePlayerRemoved failed for %s: %s. Running emergency recovery.",
				player.Name,
				detail
			)
		end
	end

	runEmergencyDepartureRecovery(player.Name)
end

--[[
	GameStateService.start(remotes)
	Called once by init.server.luau in Step 4, before LobbyService (Step 5) and PlayerService (Step 6).
]]
function GameStateService.start(remotes: { [string]: RemoteEvent })
	if started then
		error("GameStateService.start() has already been called", 0)
	end

	if type(remotes) ~= "table" then
		error("GameStateService.start() requires the remotes table returned by Remotes.createAll()", 0)
	end

	local snapshotEvent = remotes[Remotes.Names.STATE_SNAPSHOT]
	if typeof(snapshotEvent) ~= "Instance" or not snapshotEvent:IsA("RemoteEvent") then
		error("GameStateService requires the '" .. Remotes.Names.STATE_SNAPSHOT .. "' RemoteEvent", 0)
	end

	started = true
	stateSnapshotRemote = snapshotEvent
	lobbyIntegrationHealthy = true

	-- Wire join gate and transactional lifecycle handlers on PlayerService.
	PlayerService.setJoinGate(GameStateService.isMatchInProgress)
	PlayerService.setAdmissionHandler(handlePlayerAdmission)
	PlayerService.setClientReadyHandler(handleClientReady)
	PlayerService.onPlayerRemoved(handlePlayerRemoved)

	log.info("GameStateService started (initial phase=%s, revision=%d).", currentPhase, revision)
end

return table.freeze(GameStateService)