--!strict
--[[
	init.client.luau  (client bootstrap)

	Runs once on each player's computer when they join the game.
	Milestone 1B responsibilities:
	  1. Wait (with a time limit) for the shared Remotes module.
	  2. Connect to the server's Notice channel BEFORE announcing readiness.
	  3. Fire ClientReady to let the server know this client's scripts have loaded.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SHARED_TIMEOUT_SECONDS = 10
local REMOTE_TIMEOUT_SECONDS = 10

local function logInfo(message: string)
	print("[AccountingOffice][Client] " .. message)
end

local function logWarn(message: string)
	warn("[AccountingOffice][Client][WARN] " .. message)
end

logInfo("Client starting (milestone 1B)...")

-- Bounded wait so the client never hangs forever if Rojo is not synced.
local sharedFolder = ReplicatedStorage:WaitForChild("Shared", SHARED_TIMEOUT_SECONDS)
if sharedFolder == nil then
	logWarn("Timed out waiting for ReplicatedStorage.Shared. Is Rojo connected?")
	return
end

local remotesModule = sharedFolder:WaitForChild("Remotes", SHARED_TIMEOUT_SECONDS)
if remotesModule == nil or not remotesModule:IsA("ModuleScript") then
	logWarn("Remotes module was not found in ReplicatedStorage.Shared.")
	return
end

local Remotes = require(ReplicatedStorage.Shared.Remotes)

local noticeRemote = Remotes.get(Remotes.Names.NOTICE, REMOTE_TIMEOUT_SECONDS)
local clientReadyRemote = Remotes.get(Remotes.Names.CLIENT_READY, REMOTE_TIMEOUT_SECONDS)

if noticeRemote == nil or clientReadyRemote == nil then
	logWarn("Required RemoteEvents did not appear in time. Handshake aborted.")
	return
end

-- Connect Notice listener FIRST so we cannot miss the server's welcome notice.
noticeRemote.OnClientEvent:Connect(function(payload: unknown)
	if type(payload) ~= "table" then
		logWarn("Received malformed Notice payload from server.")
		return
	end

	local data = payload :: { [string]: unknown }
	local message = data.message
	local level = data.level

	if type(message) ~= "string" then
		logWarn("Received Notice with missing message text.")
		return
	end

	if level == "warn" then
		warn("[AccountingOffice][Notice][WARN] " .. message)
	elseif level == "error" then
		warn("[AccountingOffice][Notice][ERROR] " .. message)
	else
		print("[AccountingOffice][Notice] " .. message)
	end
end)

logInfo("Sending ClientReady to server...")
clientReadyRemote:FireServer()