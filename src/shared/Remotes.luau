--!strict
--[[
	Remotes.luau  (shared: used by both the server and the clients)

	A "RemoteEvent" is a message channel between the server and the players'
	computers (clients). This module is the single list of every channel the
	game uses, plus helpers to create and find them.

	DIRECTION OF EACH CHANNEL
	  StateSnapshot  server -> client   Full copy of the shared game state.
	  Notice         server -> client   Short messages for a player (e.g. "The office is full").
	  ClientReady    client -> server   "My scripts are loaded, please send me the state."
	  SetReady       client -> server   "I am ready / not ready" (lobby).

	SECURITY REMINDER: the server must treat everything a client sends as
	UNTRUSTED. Every client -> server channel must check who sent it and what
	it contains before doing anything. (We add those checks in milestones 1B-1D.)

	In milestone 1A the channels are only created. Nothing listens to them yet,
	so if a client fires one, nothing happens - that is safe.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Remotes = {}

local FOLDER_NAME = "Remotes" -- created inside ReplicatedStorage
local DEFAULT_TIMEOUT_SECONDS = 10

-- Use these names in other scripts (Remotes.Names.SET_READY) instead of typing the text,
-- so a typo becomes an obvious error instead of a silent bug.
local names = table.freeze({
	STATE_SNAPSHOT = "StateSnapshot",
	NOTICE = "Notice",
	CLIENT_READY = "ClientReady",
	SET_READY = "SetReady",
})
Remotes.Names = names

-- The same names as a plain list, for looping. When you add a new remote, add it to BOTH places.
local ALL_NAMES: { string } = table.freeze({
	names.STATE_SNAPSHOT,
	names.NOTICE,
	names.CLIENT_READY,
	names.SET_READY,
})

local function isKnownName(name: string): boolean
	for _, knownName in ALL_NAMES do
		if knownName == name then
			return true
		end
	end
	return false
end

-- A usable timeout is a normal number greater than 0 (not NaN, not infinite, not negative).
local function isValidTimeout(value: unknown): boolean
	return type(value) == "number" and value == value and value > 0 and value ~= math.huge
end

-- Finds the Remotes folder, or builds a new one that is NOT parented yet.
-- Returns the folder and true if it was newly built.
local function getOrBuildFolder(): (Folder, boolean)
	local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)

	if existing == nil then
		local newFolder = Instance.new("Folder")
		newFolder.Name = FOLDER_NAME
		return newFolder, true
	end

	if existing:IsA("Folder") then
		return existing, false
	end

	error("Something in ReplicatedStorage named '" .. FOLDER_NAME .. "' is not a Folder", 0)
end

--[[
	Remotes.createAll()   SERVER ONLY
	Creates ReplicatedStorage.Remotes and one RemoteEvent for every name above.
	Safe to call more than once: existing remotes are reused, never duplicated.
	Returns a table of the remotes, for example remotes[Remotes.Names.NOTICE].
]]
function Remotes.createAll(): { [string]: RemoteEvent }
	assert(RunService:IsServer(), "Remotes.createAll() can only be called on the server")

	local folder, folderIsNew = getOrBuildFolder()
	local remotes: { [string]: RemoteEvent } = {}

	for _, name in ALL_NAMES do
		local existing = folder:FindFirstChild(name)

		if existing == nil then
			local remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = folder
			remotes[name] = remote
		elseif existing:IsA("RemoteEvent") then
			remotes[name] = existing
		else
			error("'" .. name .. "' in the Remotes folder is not a RemoteEvent", 0)
		end
	end

	-- Parent the folder LAST, so clients never see a half-built folder.
	if folderIsNew then
		folder.Parent = ReplicatedStorage
	end

	return remotes
end

--[[
	Remotes.get(name, timeoutSeconds)   SERVER OR CLIENT
	Waits for a remote to exist and returns it. Returns nil (and prints a warning)
	if the name is unknown, the timeout is invalid, or the remote does not appear in time.
	timeoutSeconds is the TOTAL time allowed for the whole lookup (default 10 seconds).
	Always check for nil before using the result.
]]
function Remotes.get(name: string, timeoutSeconds: number?): RemoteEvent?
	if not isKnownName(name) then
		warn("[AccountingOffice][Remotes] Unknown remote name: " .. tostring(name))
		return nil
	end

	local timeout = DEFAULT_TIMEOUT_SECONDS
	if timeoutSeconds ~= nil then
		if not isValidTimeout(timeoutSeconds) then
			warn(
				"[AccountingOffice][Remotes] Invalid timeout for '"
					.. name
					.. "': "
					.. tostring(timeoutSeconds)
					.. " (it must be a normal number greater than 0)"
			)
			return nil
		end
		timeout = timeoutSeconds
	end

	local startTime = time()

	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME, timeout)
	if folder == nil then
		warn("[AccountingOffice][Remotes] The Remotes folder did not appear within " .. tostring(timeout) .. " seconds")
		return nil
	end

	-- One shared time budget: whatever the folder lookup used up is not available again.
	local remaining = timeout - (time() - startTime)
	local remote = if remaining > 0 then folder:WaitForChild(name, remaining) else folder:FindFirstChild(name)

	if remote ~= nil and remote:IsA("RemoteEvent") then
		return remote
	end

	warn("[AccountingOffice][Remotes] RemoteEvent '" .. name .. "' was not found in time")
	return nil
end

return table.freeze(Remotes)