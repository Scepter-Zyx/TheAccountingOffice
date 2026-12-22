--!strict
--[[
	PlayerService.luau  (server service)

	Manages who is allowed in the office, tracks admitted players, coordinates
	transactional admission and ClientReady commits, sends server-generated
	Notice messages, and cleans up data when players leave.

	KEY SECURITY & TRANSACTIONAL RULES:
	  1. Player admission is synchronous (zero yields), so simultaneous joins
	     can never exceed Config.MAX_PLAYERS.
	  2. When ALLOW_LATE_JOIN is false, the join gate fails CLOSED if missing,
	     erroring, or returning a non-boolean value.
	  3. Admission is transactional: PlayerService temporarily admits the player
	     and synchronously invokes admissionHandler(player). If the handler is
	     missing, throws, or returns false, revokeAdmission() runs exactly once,
	     removing the player cleanly without firing onPlayerRemoved or allowing
	     double-decrement on PlayerRemoving.
	  4. ClientReady is transactional: record.clientReady stays false until
	     clientReadyHandler validates the candidate snapshot and invokes the
	     commitReady() closure. Once commitReady() has executed, record.clientReady
	     remains true even if a post-commit error occurs. Welcome Notice is sent
	     only on normal committed completion.
	  5. Notice messages are strictly server-generated and validated before sending.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Logger = require(script.Parent.Parent.Util.Logger)
local RateLimiter = require(script.Parent.Parent.Util.RateLimiter)

local log = Logger.new("PlayerService")

export type NoticeLevel = "info" | "warn" | "error"

export type PlayerRecord = {
	userId: number,
	name: string,
	displayName: string,
	joinedAt: number,
	clientReady: boolean,
}

export type NoticePayload = {
	message: string,
	level: NoticeLevel,
}

export type AdmissionHandler = (player: Player) -> (boolean, string?)
export type ClientReadyHandler = (player: Player, commitReady: () -> ()) -> (boolean, string?)

local FULL_OFFICE_KICK_MESSAGE = "This office is full (4/4 players)."
local LATE_JOIN_KICK_MESSAGE = "A workday is already in progress. Please try again later."
local JOIN_GATE_ERROR_KICK_MESSAGE = "Unable to verify office status right now. Please try again shortly."
local ADMISSION_INIT_ERROR_KICK_MESSAGE = "Unable to initialize lobby state. Please rejoin."
local MAX_NOTICE_LENGTH = 300

local VALID_NOTICE_LEVELS: { [string]: boolean } = table.freeze({
	info = true,
	warn = true,
	error = true,
})

local started = false
local noticeRemote: RemoteEvent? = nil

-- Server-only authoritative roster of admitted players, keyed by UserId.
local admittedPlayers: { [number]: PlayerRecord } = {}
local admittedCount = 0

-- Registered callbacks from GameStateService (one-way dependency).
local isMatchInProgressGate: (() -> boolean)? = nil
local admissionHandler: AdmissionHandler? = nil
local clientReadyHandler: ClientReadyHandler? = nil
local removedHooks: { (Player) -> () } = {}

local PlayerService = {}

local function runHooks(hookList: { (Player) -> () }, hookName: string, player: Player)
	for _, callback in hookList do
		local ok, err = pcall(callback, player)
		if not ok then
			log.error("Error in %s hook for %s: %s", hookName, player.Name, tostring(err))
		end
	end
end

local function isValidNoticeLevel(value: unknown): boolean
	return type(value) == "string" and VALID_NOTICE_LEVELS[value] == true
end

-- Internal rollback used when a temporary admission fails downstream validation.
-- Removes the player without firing removedHooks, and PlayerRemoving will see
-- admittedPlayers[userId] == nil so admittedCount can never be double-decremented.
local function revokeAdmission(player: Player, kickMessage: string)
	local userId = player.UserId
	RateLimiter.clearPlayer(userId)

	if admittedPlayers[userId] ~= nil then
		admittedPlayers[userId] = nil
		admittedCount = math.max(0, admittedCount - 1)
	end

	log.warn(
		"Revoked admission for %s (UserId %d). Roster restored to %d/%d.",
		player.Name,
		userId,
		admittedCount,
		Config.MAX_PLAYERS
	)

	if player.Parent == Players then
		player:Kick(kickMessage)
	end
end

--[[
	PlayerService.sendNotice(player, message, level?) -> boolean
	Validates a server-generated notice and sends it to one connected player.
	Returns true if sent, false if validation failed or the player disconnected.
]]
function PlayerService.sendNotice(player: Player, message: string, level: NoticeLevel?): boolean
	if noticeRemote == nil then
		log.error("Cannot send Notice: PlayerService has not been started yet.")
		return false
	end

	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
		log.debug("Skipped Notice: player is no longer connected.")
		return false
	end

	if type(message) ~= "string" or string.match(message, "%S") == nil then
		log.error("Refused to send Notice to %s: message must be non-empty text.", player.Name)
		return false
	end

	if #message > MAX_NOTICE_LENGTH then
		log.error(
			"Refused to send Notice to %s: message length (%d) exceeds max (%d).",
			player.Name,
			#message,
			MAX_NOTICE_LENGTH
		)
		return false
	end

	local resolvedLevel: string = if level == nil then "info" else level
	if not isValidNoticeLevel(resolvedLevel) then
		log.error("Refused to send Notice to %s: invalid notice level '%s'.", player.Name, tostring(level))
		return false
	end

	local payload: NoticePayload = {
		message = message,
		level = resolvedLevel :: NoticeLevel,
	}

	local ok, err = pcall(function()
		(noticeRemote :: RemoteEvent):FireClient(player, payload)
	end)
	if not ok then
		log.warn("Failed to deliver Notice to %s: %s", player.Name, tostring(err))
		return false
	end

	return true
end

-- Runs synchronously (no yields) so simultaneous joins cannot exceed Config.MAX_PLAYERS.
local function admitPlayer(player: Player)
	local userId = player.UserId

	-- Deduplicate in case Players:GetPlayers() and PlayerAdded both see the same player.
	if admittedPlayers[userId] ~= nil then
		log.debug("Player %s (UserId %d) is already admitted; skipping duplicate.", player.Name, userId)
		return
	end

	-- 1. Enforce server-authoritative player capacity.
	if admittedCount >= Config.MAX_PLAYERS then
		log.warn(
			"Rejected %s (UserId %d): office is full (%d/%d players).",
			player.Name,
			userId,
			admittedCount,
			Config.MAX_PLAYERS
		)
		player:Kick(FULL_OFFICE_KICK_MESSAGE)
		return
	end

	-- 2. Enforce ALLOW_LATE_JOIN (strictly fail-closed when late joining is disabled).
	if not Config.ALLOW_LATE_JOIN then
		if isMatchInProgressGate == nil then
			log.error(
				"Rejected %s (UserId %d): ALLOW_LATE_JOIN is false, but no join gate is registered (fail-closed).",
				player.Name,
				userId
			)
			player:Kick(JOIN_GATE_ERROR_KICK_MESSAGE)
			return
		end

		local ok, inProgress = pcall(isMatchInProgressGate)
		if not ok then
			log.error(
				"Rejected %s (UserId %d): join gate check errored (fail-closed): %s",
				player.Name,
				userId,
				tostring(inProgress)
			)
			player:Kick(JOIN_GATE_ERROR_KICK_MESSAGE)
			return
		end

		if type(inProgress) ~= "boolean" then
			log.error(
				"Rejected %s (UserId %d): join gate returned non-boolean '%s' (fail-closed).",
				player.Name,
				userId,
				typeof(inProgress)
			)
			player:Kick(JOIN_GATE_ERROR_KICK_MESSAGE)
			return
		end

		if inProgress then
			log.info("Rejected %s (UserId %d): workday in progress and ALLOW_LATE_JOIN is false.", player.Name, userId)
			player:Kick(LATE_JOIN_KICK_MESSAGE)
			return
		end
	end

	-- 3. Fail closed if no transactional admission handler is registered.
	if admissionHandler == nil then
		log.error(
			"Rejected %s (UserId %d): no admissionHandler is registered (fail-closed).",
			player.Name,
			userId
		)
		player:Kick(ADMISSION_INIT_ERROR_KICK_MESSAGE)
		return
	end

	-- 4. Temporarily admit the player and run the synchronous transactional admission handler.
	admittedPlayers[userId] = {
		userId = userId,
		name = player.Name,
		displayName = player.DisplayName,
		joinedAt = os.clock(),
		clientReady = false,
	}
	admittedCount += 1

	local ok, accepted, reason = pcall(admissionHandler, player)
	if not ok or type(accepted) ~= "boolean" or accepted ~= true then
		local detail = if not ok then tostring(accepted) else tostring(reason)
		log.error(
			"Admission handler rejected %s (UserId %d): %s. Rolling back admission.",
			player.Name,
			userId,
			detail
		)
		revokeAdmission(player, ADMISSION_INIT_ERROR_KICK_MESSAGE)
		return
	end

	log.info("Player %s (UserId %d) admitted. Roster: %d/%d.", player.Name, userId, admittedCount, Config.MAX_PLAYERS)
end

local function handlePlayerRemoving(player: Player)
	local userId = player.UserId

	-- Always clean up rate-limit tracking, even for rejected/revoked players.
	RateLimiter.clearPlayer(userId)

	-- Only decrement admittedCount if this player was actually in admittedPlayers.
	-- Kicked or revoked players were already absent, so they cannot double-decrement.
	local record = admittedPlayers[userId]
	if record == nil then
		log.debug(
			"Non-admitted player %s (UserId %d) left. Roster unchanged: %d/%d.",
			player.Name,
			userId,
			admittedCount,
			Config.MAX_PLAYERS
		)
		return
	end

	admittedPlayers[userId] = nil
	admittedCount = math.max(0, admittedCount - 1)

	log.info("Player %s (UserId %d) left. Roster: %d/%d.", player.Name, userId, admittedCount, Config.MAX_PLAYERS)
	runHooks(removedHooks, "onPlayerRemoved", player)
end

-- ClientReady ONLY indicates client scripts have loaded; it never grants trust.
-- Commits record.clientReady = true ONLY after GameStateService validates the snapshot.
-- Once commitReady() has run, record.clientReady is preserved even on a post-commit error.
local function handleClientReady(player: Player)
	local userId = player.UserId

	if not RateLimiter.check(userId, Remotes.Names.CLIENT_READY) then
		log.warn("Rate-limited ClientReady from %s (UserId %d).", player.Name, userId)
		return
	end

	local record = admittedPlayers[userId]
	if record == nil then
		log.warn("Ignored ClientReady from non-admitted player %s (UserId %d).", player.Name, userId)
		return
	end

	if record.clientReady then
		log.debug("Ignored duplicate ClientReady from %s (UserId %d).", player.Name, userId)
		return
	end

	if clientReadyHandler == nil then
		log.error(
			"Ignored ClientReady from %s (UserId %d): no clientReadyHandler registered (fail-closed).",
			player.Name,
			userId
		)
		return
	end

	local committed = false
	local function commitReady()
		record.clientReady = true
		committed = true
	end

	local ok, accepted, reason = pcall(clientReadyHandler, player, commitReady)
	if not committed then
		-- Pre-commit failure: commitReady() never ran, so record.clientReady remains false.
		local detail = if not ok then tostring(accepted) else tostring(reason)
		log.error(
			"ClientReady pre-commit failure for %s (UserId %d): %s. State unchanged.",
			player.Name,
			userId,
			detail
		)
		return
	end

	if not ok or type(accepted) ~= "boolean" or accepted ~= true then
		-- Commit already executed; preserve record.clientReady = true to stay consistent
		-- with the committed server state and never roll back an already-committed handshake.
		local detail = if not ok then tostring(accepted) else tostring(reason)
		log.error(
			"ClientReady committed for %s (UserId %d), but a post-commit error occurred: %s. Preserving clientReady=true.",
			player.Name,
			userId,
			detail
		)
		return
	end

	log.info("ClientReady committed for %s (UserId %d).", player.Name, userId)

	PlayerService.sendNotice(
		player,
		string.format("Welcome to %s! Connected (%d/%d players).", Config.GAME_NAME, admittedCount, Config.MAX_PLAYERS),
		"info"
	)
end

--[[
	PlayerService.start(remotes)
	Called once by init.server.luau LAST (Step 6), after GameStateService and LobbyService.
]]
function PlayerService.start(remotes: { [string]: RemoteEvent })
	if started then
		error("PlayerService.start() has already been called", 0)
	end

	if type(remotes) ~= "table" then
		error("PlayerService.start() requires the remotes table returned by Remotes.createAll()", 0)
	end

	local readyEvent = remotes[Remotes.Names.CLIENT_READY]
	local noticeEvent = remotes[Remotes.Names.NOTICE]

	if typeof(readyEvent) ~= "Instance" or not readyEvent:IsA("RemoteEvent") then
		error("PlayerService requires the '" .. Remotes.Names.CLIENT_READY .. "' RemoteEvent", 0)
	end

	if typeof(noticeEvent) ~= "Instance" or not noticeEvent:IsA("RemoteEvent") then
		error("PlayerService requires the '" .. Remotes.Names.NOTICE .. "' RemoteEvent", 0)
	end

	started = true
	noticeRemote = noticeEvent

	readyEvent.OnServerEvent:Connect(function(player: Player)
		-- Intentionally ignore any extra arguments sent by the client.
		handleClientReady(player)
	end)

	Players.PlayerAdded:Connect(admitPlayer)
	Players.PlayerRemoving:Connect(handlePlayerRemoving)

	-- Register any players who already finished joining before this script ran.
	for _, existingPlayer in Players:GetPlayers() do
		admitPlayer(existingPlayer)
	end

	log.info(
		"PlayerService started (MAX_PLAYERS=%d, ALLOW_LATE_JOIN=%s).",
		Config.MAX_PLAYERS,
		tostring(Config.ALLOW_LATE_JOIN)
	)
end

-- Read-only queries for other server services.

function PlayerService.isAdmitted(player: Player): boolean
	return admittedPlayers[player.UserId] ~= nil
end

function PlayerService.isClientReady(player: Player): boolean
	local record = admittedPlayers[player.UserId]
	return record ~= nil and record.clientReady
end

function PlayerService.getAdmittedCount(): number
	return admittedCount
end

function PlayerService.getAdmittedPlayers(): { PlayerRecord }
	local snapshot: { PlayerRecord } = {}
	for _, record in admittedPlayers do
		table.insert(snapshot, table.clone(record))
	end
	return snapshot
end

-- Simple documented integration hooks (registered by GameStateService before PlayerService.start()).

function PlayerService.setJoinGate(gate: (() -> boolean)?)
	isMatchInProgressGate = gate
end

function PlayerService.setAdmissionHandler(handler: AdmissionHandler?)
	admissionHandler = handler
end

function PlayerService.setClientReadyHandler(handler: ClientReadyHandler?)
	clientReadyHandler = handler
end

function PlayerService.onPlayerRemoved(callback: (Player) -> ())
	table.insert(removedHooks, callback)
end

return table.freeze(PlayerService)