--!strict
--[[
	PlayerService.luau  (server service)

	Manages who is allowed in the office, tracks admitted players, handles the
	ClientReady handshake, sends server-generated Notice messages, and cleans up
	data when players leave.

	KEY SECURITY RULES:
	  1. Player admission is synchronous (zero yields between checking capacity
	     and recording the player), so simultaneous joins can never exceed
	     Config.MAX_PLAYERS.
	  2. Rejected players are NEVER added to admittedPlayers, so their
	     PlayerRemoving event can never decrement admittedCount.
	  3. When ALLOW_LATE_JOIN is false, the join gate fails CLOSED if missing,
	     erroring, or returning a non-boolean value.
	  4. ClientReady only signals that a client's scripts finished loading. It
	     NEVER proves a client is legitimate or trustworthy.
	  5. Notice messages are strictly server-generated and validated before sending.

	SIMPLE HOOKS FOR FUTURE MILESTONES (1C+):
	  - PlayerService.setJoinGate(fn): lets GameStateService report whether a
	    workday is currently active (used with Config.ALLOW_LATE_JOIN).
	  - PlayerService.onPlayerAdmitted(fn): runs after a player is admitted.
	  - PlayerService.onClientReady(fn): runs after a player sends ClientReady.
	  - PlayerService.onPlayerRemoved(fn): runs after an admitted player leaves.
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

local FULL_OFFICE_KICK_MESSAGE = "This office is full (4/4 players)."
local LATE_JOIN_KICK_MESSAGE = "A workday is already in progress. Please try again later."
local JOIN_GATE_ERROR_KICK_MESSAGE = "Unable to verify office status right now. Please try again shortly."
local MAX_NOTICE_LENGTH = 300

local VALID_NOTICE_LEVELS: { [string]: boolean } = table.freeze({
	info = true,
	warn = true,
	error = true,
})

local started = false
local clientReadyRemote: RemoteEvent? = nil
local noticeRemote: RemoteEvent? = nil

-- Server-only authoritative roster of admitted players, keyed by UserId.
local admittedPlayers: { [number]: PlayerRecord } = {}
local admittedCount = 0

-- Simple optional hooks for future milestones (1C+).
local isMatchInProgressGate: (() -> boolean)? = nil
local admittedHooks: { (Player) -> () } = {}
local clientReadyHooks: { (Player) -> () } = {}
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

	noticeRemote:FireClient(player, payload)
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

	-- 3. Admit the player atomically.
	admittedPlayers[userId] = {
		userId = userId,
		name = player.Name,
		displayName = player.DisplayName,
		joinedAt = os.clock(),
		clientReady = false,
	}
	admittedCount += 1

	log.info("Player %s (UserId %d) admitted. Roster: %d/%d.", player.Name, userId, admittedCount, Config.MAX_PLAYERS)
	runHooks(admittedHooks, "onPlayerAdmitted", player)
end

local function handlePlayerRemoving(player: Player)
	local userId = player.UserId

	-- Always clean up rate-limit tracking, even for rejected players.
	RateLimiter.clearPlayer(userId)

	-- Only decrement admittedCount if this player was actually in admittedPlayers.
	-- Kicked/rejected players were never added, so they cannot reduce the count.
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

	record.clientReady = true
	log.info("ClientReady received from %s (UserId %d).", player.Name, userId)

	PlayerService.sendNotice(
		player,
		string.format("Welcome to %s! Connected (%d/%d players).", Config.GAME_NAME, admittedCount, Config.MAX_PLAYERS),
		"info"
	)

	runHooks(clientReadyHooks, "onClientReady", player)
end

--[[
	PlayerService.start(remotes)
	Called once by init.server.luau after Remotes.createAll() and GameStateService.start().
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
	clientReadyRemote = readyEvent
	noticeRemote = noticeEvent

	-- Connect remote and lifecycle listeners.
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

-- Simple read-only queries for future milestones (1C+).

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

-- Simple documented hooks for future milestones (1C+).

function PlayerService.setJoinGate(gate: (() -> boolean)?)
	isMatchInProgressGate = gate
end

function PlayerService.onPlayerAdmitted(callback: (Player) -> ())
	table.insert(admittedHooks, callback)
end

function PlayerService.onClientReady(callback: (Player) -> ())
	table.insert(clientReadyHooks, callback)
end

function PlayerService.onPlayerRemoved(callback: (Player) -> ())
	table.insert(removedHooks, callback)
end

return table.freeze(PlayerService)