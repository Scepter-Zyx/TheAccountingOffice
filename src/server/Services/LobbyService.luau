--!strict
--[[
	LobbyService.luau  (server service)

	Owns lobby readiness, optional soft role selection, and the server-authoritative
	lobby countdown.

	ARCHITECTURE & SAFEGUARDS:
	  1. Stores all lobby state inside ONE frozen LobbyStateObject reference
	     (players, countdownSeconds, countdownToken). Every mutation builds a
	     brand-new frozen replacement and commits via a single reference swap
	     inside GameStateService.commitTransaction().
	  2. Uses independent RateLimiter buckets for SetReady and SetRole.
	  3. Role changes are permitted in Lobby and Countdown and NEVER cancel the countdown.
	  4. Disconnecting during Countdown triggers Cancel & Unready (remaining players
	     return to Lobby as Not Ready).
	  5. Immediately before Countdown -> Workday, all 6 launch conditions are rechecked.
	  6. If a countdown tick failure, Workday transition failure, or cancellation
	     fallback cannot commit cleanly, LobbyService marks the integration unhealthy,
	     prevents the old countdown loop from launching, and blocks further lobby mutations.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Types = require(ReplicatedStorage.Shared.Types)
local Logger = require(script.Parent.Parent.Util.Logger)
local RateLimiter = require(script.Parent.Parent.Util.RateLimiter)
local PlayerService = require(script.Parent.PlayerService)
local GameStateService = require(script.Parent.GameStateService)

local log = Logger.new("LobbyService")

local started = false

-- Single immutable state object reference. Never mutate fields in place.
local liveLobbyState: GameStateService.LobbyStateObject = table.freeze({
	players = table.freeze({}),
	countdownSeconds = nil,
	countdownToken = 0,
})

local LobbyService = {}

local function createFrozenLobbyState(
	playersMap: { [number]: GameStateService.LobbyPlayerState },
	countdownSeconds: number?,
	countdownToken: number
): GameStateService.LobbyStateObject
	local frozenPlayers: { [number]: GameStateService.LobbyPlayerState } = {}
	for userId, entry in pairs(playersMap) do
		frozenPlayers[userId] = table.freeze({
			isReady = entry.isReady,
			role = entry.role,
		})
	end

	return table.freeze({
		players = table.freeze(frozenPlayers),
		countdownSeconds = countdownSeconds,
		countdownToken = countdownToken,
	})
end

local function clonePlayersMap(
	source: { [number]: GameStateService.LobbyPlayerState }
): { [number]: GameStateService.LobbyPlayerState }
	local copy: { [number]: GameStateService.LobbyPlayerState } = {}
	for userId, entry in pairs(source) do
		copy[userId] = {
			isReady = entry.isReady,
			role = entry.role,
		}
	end
	return copy
end

-- Single-reference commit closure: makes partial multi-field mutation impossible.
local function makeSwapCommit(nextState: GameStateService.LobbyStateObject): () -> ()
	return function()
		liveLobbyState = nextState
	end
end

-- Delivers a lobby notice per-recipient inside individual pcalls so an unexpected
-- error on one player never blocks remaining recipients or escapes to callers.
local function notifyEligiblePlayers(message: string, level: PlayerService.NoticeLevel)
	local listOk, recipients = pcall(function(): { Player }
		return Players:GetPlayers()
	end)
	if not listOk or type(recipients) ~= "table" then
		pcall(
			log.warn,
			"Skipped lobby notice: failed to read player list: %s",
			tostring(recipients)
		)
		return
	end

	for _, player in recipients :: { Player } do
		local ok, err = pcall(function()
			if player.Parent == Players and PlayerService.isAdmitted(player) and PlayerService.isClientReady(player) then
				PlayerService.sendNotice(player, message, level)
			end
		end)
		if not ok then
			pcall(
				log.warn,
				"Failed lobby notice delivery for %s: %s",
				tostring(player),
				tostring(err)
			)
		end
	end
end

local function areAllAdmittedPlayersReady(playersMap: { [number]: GameStateService.LobbyPlayerState }): (boolean, string?)
	local admitted = PlayerService.getAdmittedPlayers()
	local count = #admitted

	if count < Config.MIN_PLAYERS_TO_START then
		return false,
			string.format("player count (%d) is below MIN_PLAYERS_TO_START (%d)", count, Config.MIN_PLAYERS_TO_START)
	end

	if count > Config.MAX_PLAYERS then
		return false, string.format("player count (%d) exceeds MAX_PLAYERS (%d)", count, Config.MAX_PLAYERS)
	end

	for _, record in admitted do
		local entry = playersMap[record.userId]
		if entry == nil then
			return false, "missing lobby record for UserId " .. tostring(record.userId)
		end
		if not entry.isReady then
			return false, record.name .. " is not ready"
		end
	end

	return true, nil
end

-- Attempts a clean transactional Cancel & Unready back to Lobby.
-- Returns true only if the cancellation transaction committed cleanly.
local function attemptFallbackCancelToLobby(reason: string, noticeMessage: string?): boolean
	if GameStateService.getPhase() ~= Types.Phases.COUNTDOWN then
		return false
	end

	local nextPlayers = clonePlayersMap(liveLobbyState.players)
	for _, entry in pairs(nextPlayers) do
		entry.isReady = false
	end

	local nextState = createFrozenLobbyState(nextPlayers, nil, liveLobbyState.countdownToken + 1)
	local committed, err = GameStateService.commitTransaction({
		reason = reason,
		nextPhase = Types.Phases.LOBBY,
		proposedLobbyState = nextState,
		commitFn = makeSwapCommit(nextState),
	})

	if not committed then
		log.error("Fallback countdown cancellation failed (%s): %s", reason, tostring(err))
		return false
	end

	if noticeMessage ~= nil then
		notifyEligiblePlayers(noticeMessage, "warn")
	end

	return true
end

-- Mandatory 6-condition check immediately before transitioning Countdown -> Workday.
local function validateFinalLaunchConditions(expectedToken: number): (boolean, string?)
	if liveLobbyState.countdownToken ~= expectedToken then
		return false, "countdown token no longer matches active countdown"
	end

	if not GameStateService.isLobbyHealthy() then
		return false, "lobby integration is unhealthy"
	end

	if GameStateService.getPhase() ~= Types.Phases.COUNTDOWN then
		return false, "phase is no longer Countdown"
	end

	local admittedCount = PlayerService.getAdmittedCount()
	if admittedCount < Config.MIN_PLAYERS_TO_START then
		return false, "admitted count dropped below MIN_PLAYERS_TO_START"
	end

	if admittedCount > Config.MAX_PLAYERS then
		return false, "admitted count exceeds MAX_PLAYERS"
	end

	local allReady, readyReason = areAllAdmittedPlayersReady(liveLobbyState.players)
	if not allReady then
		return false, tostring(readyReason)
	end

	if not GameStateService.canTransitionTo(Types.Phases.WORKDAY) then
		return false, "GameStateService cannot transition to Workday"
	end

	return true, nil
end

local function spawnCountdownLoop(expectedToken: number)
	task.spawn(function()
		while true do
			task.wait(1)

			-- Exit immediately if cancelled, replaced, unhealthy, or no longer in Countdown.
			if
				not GameStateService.isLobbyHealthy()
				or liveLobbyState.countdownToken ~= expectedToken
				or GameStateService.getPhase() ~= Types.Phases.COUNTDOWN
				or liveLobbyState.countdownSeconds == nil
			then
				return
			end

			local nextSeconds = (liveLobbyState.countdownSeconds :: number) - 1

			if nextSeconds >= 1 then
				local nextPlayers = clonePlayersMap(liveLobbyState.players)
				local nextState = createFrozenLobbyState(nextPlayers, nextSeconds, expectedToken)

				local committed, err = GameStateService.commitTransaction({
					reason = string.format("countdown tick (%d)", nextSeconds),
					proposedLobbyState = nextState,
					commitFn = makeSwapCommit(nextState),
				})

				if not committed then
					log.error("Countdown tick (%d) transaction failed: %s", nextSeconds, tostring(err))
					local recovered = attemptFallbackCancelToLobby(
						"countdown tick failure fallback",
						"Countdown interrupted due to a server state error. Please ready up again."
					)
					if not recovered then
						GameStateService.markLobbyUnhealthy(
							"Countdown tick failed and fallback cancellation could not commit: " .. tostring(err)
						)
					end
					return
				end
			else
				-- Final tick reached 0: recheck ALL 6 launch conditions synchronously.
				local canLaunch, failReason = validateFinalLaunchConditions(expectedToken)
				if not canLaunch then
					log.warn("Final launch validation failed: %s", tostring(failReason))
					if GameStateService.getPhase() == Types.Phases.COUNTDOWN then
						local recovered = attemptFallbackCancelToLobby(
							"final launch validation failed: " .. tostring(failReason),
							"Launch cancelled. Please ready up again."
						)
						if not recovered then
							GameStateService.markLobbyUnhealthy(
								"Final launch validation failed and fallback cancellation could not commit"
							)
						end
					end
					return
				end

				-- Reset isReady to false (preserving soft roles) and transition to Workday.
				local nextPlayers = clonePlayersMap(liveLobbyState.players)
				for _, entry in pairs(nextPlayers) do
					entry.isReady = false
				end

				local nextState = createFrozenLobbyState(nextPlayers, nil, expectedToken + 1)
				local committed, err = GameStateService.commitTransaction({
					reason = "lobby countdown complete",
					nextPhase = Types.Phases.WORKDAY,
					proposedLobbyState = nextState,
					commitFn = makeSwapCommit(nextState),
				})

				if not committed then
					log.error("Countdown -> Workday transition failed: %s", tostring(err))
					local recovered = attemptFallbackCancelToLobby(
						"Workday transition failure fallback",
						"Could not start the workday. Please ready up again."
					)
					if not recovered then
						GameStateService.markLobbyUnhealthy(
							"Workday transition failed and fallback cancellation could not commit: " .. tostring(err)
						)
					end
				end

				return
			end
		end
	end)
end

local function handleSetReady(player: Player, desiredReady: unknown)
	local userId = player.UserId

	if not RateLimiter.check(userId, Remotes.Names.SET_READY) then
		log.warn("Rate-limited SetReady from %s (UserId %d).", player.Name, userId)
		PlayerService.sendNotice(player, "You are toggling Ready too quickly. Please wait a moment.", "warn")
		return
	end

	if not GameStateService.isLobbyHealthy() then
		log.warn("Blocked SetReady from %s: lobby integration is unhealthy.", player.Name)
		return
	end

	if not PlayerService.isAdmitted(player) then
		log.warn("Ignored SetReady from non-admitted player %s (UserId %d).", player.Name, userId)
		return
	end

	local phase = GameStateService.getPhase()
	if phase ~= Types.Phases.LOBBY and phase ~= Types.Phases.COUNTDOWN then
		log.debug("Ignored SetReady from %s outside Lobby/Countdown (phase=%s).", player.Name, phase)
		return
	end

	if type(desiredReady) ~= "boolean" then
		log.warn("Rejected invalid SetReady payload from %s (got %s).", player.Name, typeof(desiredReady))
		return
	end

	local currentEntry = liveLobbyState.players[userId]
	if currentEntry == nil then
		log.error("Missing lobby record for admitted player %s (UserId %d) during SetReady.", player.Name, userId)
		return
	end

	-- Avoid unnecessary revisions and broadcasts if readiness has not changed.
	if currentEntry.isReady == desiredReady then
		return
	end

	local nextPlayers = clonePlayersMap(liveLobbyState.players)
	nextPlayers[userId].isReady = desiredReady

	if phase == Types.Phases.LOBBY then
		local shouldStartCountdown = false
		if desiredReady and liveLobbyState.countdownSeconds == nil then
			local allReady = areAllAdmittedPlayersReady(nextPlayers)
			shouldStartCountdown = allReady
		end

		if shouldStartCountdown then
			local nextToken = liveLobbyState.countdownToken + 1
			local nextState = createFrozenLobbyState(nextPlayers, Config.LOBBY_COUNTDOWN_SECONDS, nextToken)

			local committed, err = GameStateService.commitTransaction({
				reason = string.format("player ready (%s) -> start countdown", player.Name),
				nextPhase = Types.Phases.COUNTDOWN,
				proposedLobbyState = nextState,
				commitFn = makeSwapCommit(nextState),
			})

			if committed then
				spawnCountdownLoop(nextToken)
			else
				log.error(
					"Failed to start countdown on SetReady from %s (UserId %d): %s",
					player.Name,
					userId,
					tostring(err)
				)
				PlayerService.sendNotice(
					player,
					"Could not start the lobby countdown right now. Please try again.",
					"warn"
				)
			end
		else
			local nextState = createFrozenLobbyState(nextPlayers, nil, liveLobbyState.countdownToken)
			local committed, err = GameStateService.commitTransaction({
				reason = string.format("setReady=%s (%s)", tostring(desiredReady), player.Name),
				proposedLobbyState = nextState,
				commitFn = makeSwapCommit(nextState),
			})

			if not committed then
				log.error(
					"Failed to commit SetReady(%s) for %s (UserId %d): %s",
					tostring(desiredReady),
					player.Name,
					userId,
					tostring(err)
				)
				PlayerService.sendNotice(
					player,
					"Could not update your Ready status right now. Please try again.",
					"warn"
				)
			end
		end
	elseif phase == Types.Phases.COUNTDOWN and not desiredReady then
		-- Unreadying during Countdown cancels the countdown and returns to Lobby.
		local nextToken = liveLobbyState.countdownToken + 1
		local nextState = createFrozenLobbyState(nextPlayers, nil, nextToken)

		local committed, err = GameStateService.commitTransaction({
			reason = string.format("player unready (%s) -> cancel countdown", player.Name),
			nextPhase = Types.Phases.LOBBY,
			proposedLobbyState = nextState,
			commitFn = makeSwapCommit(nextState),
		})

		if committed then
			notifyEligiblePlayers(player.DisplayName .. " is no longer ready. Countdown cancelled.", "warn")
		else
			log.error("Failed to cancel countdown on SetReady(false) from %s: %s", player.Name, tostring(err))
			local recovered = attemptFallbackCancelToLobby(
				"SetReady(false) cancellation fallback",
				"Countdown cancelled due to a server state error. Please ready up again."
			)
			if not recovered then
				GameStateService.markLobbyUnhealthy(
					"SetReady(false) cancellation and fallback both failed: " .. tostring(err)
				)
			end
		end
	end
end

local function handleSetRole(player: Player, desiredRole: unknown)
	local userId = player.UserId

	if not RateLimiter.check(userId, Remotes.Names.SET_ROLE) then
		log.warn("Rate-limited SetRole from %s (UserId %d).", player.Name, userId)
		PlayerService.sendNotice(player, "You are changing roles too quickly. Please wait a moment.", "warn")
		return
	end

	if not GameStateService.isLobbyHealthy() then
		log.warn("Blocked SetRole from %s: lobby integration is unhealthy.", player.Name)
		return
	end

	if not PlayerService.isAdmitted(player) then
		log.warn("Ignored SetRole from non-admitted player %s (UserId %d).", player.Name, userId)
		return
	end

	local phase = GameStateService.getPhase()
	if phase ~= Types.Phases.LOBBY and phase ~= Types.Phases.COUNTDOWN then
		log.debug("Ignored SetRole from %s outside Lobby/Countdown (phase=%s).", player.Name, phase)
		return
	end

	local validatedRole: Types.SuggestedRole? = nil
	if desiredRole ~= nil then
		if type(desiredRole) ~= "string" or Types.ValidRoles[desiredRole] ~= true then
			log.warn("Rejected invalid SetRole payload from %s: %s", player.Name, tostring(desiredRole))
			return
		end
		validatedRole = desiredRole :: Types.SuggestedRole
	end

	local currentEntry = liveLobbyState.players[userId]
	if currentEntry == nil then
		log.error("Missing lobby record for admitted player %s (UserId %d) during SetRole.", player.Name, userId)
		return
	end

	-- Avoid unnecessary revisions and broadcasts if role has not changed.
	if currentEntry.role == validatedRole then
		return
	end

	-- Role changes during Countdown are allowed and NEVER cancel or alter the countdown.
	local nextPlayers = clonePlayersMap(liveLobbyState.players)
	nextPlayers[userId].role = validatedRole

	local nextState = createFrozenLobbyState(nextPlayers, liveLobbyState.countdownSeconds, liveLobbyState.countdownToken)
	local roleLabel = tostring(validatedRole or "None")

	local committed, err = GameStateService.commitTransaction({
		reason = string.format("setRole=%s (%s)", roleLabel, player.Name),
		proposedLobbyState = nextState,
		commitFn = makeSwapCommit(nextState),
	})

	if not committed then
		log.error(
			"Failed to commit SetRole(%s) for %s (UserId %d): %s",
			roleLabel,
			player.Name,
			userId,
			tostring(err)
		)
		PlayerService.sendNotice(
			player,
			"Could not update your role right now. Please try again.",
			"warn"
		)
	end
end

-- Pure LobbyIntegration callbacks registered with GameStateService (zero mutation before commit).

local function preparePlayerAdmitted(
	player: Player,
	currentPhase: Types.GamePhase
): GameStateService.PreparedLobbyChange
	local nextPlayers = clonePlayersMap(liveLobbyState.players)
	nextPlayers[player.UserId] = {
		isReady = false,
		role = nil,
	}

	if currentPhase == Types.Phases.COUNTDOWN then
		local nextState = createFrozenLobbyState(nextPlayers, nil, liveLobbyState.countdownToken + 1)
		return {
			nextLobbyState = nextState,
			nextPhase = Types.Phases.LOBBY,
			commitFn = makeSwapCommit(nextState),
			postCommitNotice = {
				message = player.DisplayName .. " joined the lobby. Waiting for everyone to ready up.",
				level = "info",
			},
		}
	end

	local nextState = createFrozenLobbyState(nextPlayers, liveLobbyState.countdownSeconds, liveLobbyState.countdownToken)
	return {
		nextLobbyState = nextState,
		nextPhase = nil,
		commitFn = makeSwapCommit(nextState),
		postCommitNotice = nil,
	}
end

local function preparePlayerRemoved(
	player: Player,
	currentPhase: Types.GamePhase
): GameStateService.PreparedLobbyChange
	local nextPlayers = clonePlayersMap(liveLobbyState.players)
	nextPlayers[player.UserId] = nil

	if currentPhase == Types.Phases.COUNTDOWN then
		-- Approved Cancel & Unready policy: reset remaining players to Not Ready and return to Lobby.
		for _, entry in pairs(nextPlayers) do
			entry.isReady = false
		end

		local nextState = createFrozenLobbyState(nextPlayers, nil, liveLobbyState.countdownToken + 1)
		return {
			nextLobbyState = nextState,
			nextPhase = Types.Phases.LOBBY,
			commitFn = makeSwapCommit(nextState),
			postCommitNotice = {
				message = player.DisplayName .. " left the lobby. Countdown cancelled - please ready up again.",
				level = "warn",
			},
		}
	end

	local nextState = createFrozenLobbyState(nextPlayers, liveLobbyState.countdownSeconds, liveLobbyState.countdownToken)
	return {
		nextLobbyState = nextState,
		nextPhase = nil,
		commitFn = makeSwapCommit(nextState),
		postCommitNotice = nil,
	}
end

local function prepareEmergencyRecovery(admittedUserIds: { number }): GameStateService.PreparedLobbyChange
	local recoveredPlayers: { [number]: GameStateService.LobbyPlayerState } = {}

	for _, userId in admittedUserIds do
		local existing = liveLobbyState.players[userId]
		local preservedRole: Types.SuggestedRole? = nil
		if existing ~= nil and existing.role ~= nil and Types.ValidRoles[existing.role] == true then
			preservedRole = existing.role
		end

		recoveredPlayers[userId] = {
			isReady = false,
			role = preservedRole,
		}
	end

	local nextState = createFrozenLobbyState(recoveredPlayers, nil, liveLobbyState.countdownToken + 1)
	return {
		nextLobbyState = nextState,
		nextPhase = nil,
		commitFn = makeSwapCommit(nextState),
		postCommitNotice = nil,
	}
end

--[[
	LobbyService.start(remotes)
	Called once by init.server.luau in Step 5 (after GameStateService, before PlayerService).
]]
function LobbyService.start(remotes: { [string]: RemoteEvent })
	if started then
		error("LobbyService.start() has already been called", 0)
	end

	if type(remotes) ~= "table" then
		error("LobbyService.start() requires the remotes table returned by Remotes.createAll()", 0)
	end

	local setReadyEvent = remotes[Remotes.Names.SET_READY]
	local setRoleEvent = remotes[Remotes.Names.SET_ROLE]

	if typeof(setReadyEvent) ~= "Instance" or not setReadyEvent:IsA("RemoteEvent") then
		error("LobbyService requires the '" .. Remotes.Names.SET_READY .. "' RemoteEvent", 0)
	end

	if typeof(setRoleEvent) ~= "Instance" or not setRoleEvent:IsA("RemoteEvent") then
		error("LobbyService requires the '" .. Remotes.Names.SET_ROLE .. "' RemoteEvent", 0)
	end

	started = true

	-- Register pure transactional integration with GameStateService BEFORE PlayerService starts.
	GameStateService.setLobbyIntegration({
		getLiveState = function(): GameStateService.LobbyStateObject
			return liveLobbyState
		end,
		preparePlayerAdmitted = preparePlayerAdmitted,
		preparePlayerRemoved = preparePlayerRemoved,
		prepareEmergencyRecovery = prepareEmergencyRecovery,
	})

	setReadyEvent.OnServerEvent:Connect(function(player: Player, desiredReady: unknown)
		-- Intentionally ignore any extra arguments beyond desiredReady.
		handleSetReady(player, desiredReady)
	end)

	setRoleEvent.OnServerEvent:Connect(function(player: Player, desiredRole: unknown)
		-- Intentionally ignore any extra arguments beyond desiredRole.
		handleSetRole(player, desiredRole)
	end)

	log.info(
		"LobbyService started (MIN_PLAYERS_TO_START=%d, LOBBY_COUNTDOWN_SECONDS=%d).",
		Config.MIN_PLAYERS_TO_START,
		Config.LOBBY_COUNTDOWN_SECONDS
	)
end

return table.freeze(LobbyService)