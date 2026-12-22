--!strict
--[[
	init.server.luau  (server bootstrap)

	This is the first script that runs on the server. It should stay SMALL:
	it does not contain game rules. It only starts the game's systems in a fixed
	order and reports clearly if any of them fails.

	Milestone 1D startup steps:
	  1. Validate the settings in Config.
	  2. Check the Roblox player limit against Config.MAX_PLAYERS.
	  3. Create the RemoteEvents (server <-> client message channels).
	  4. Start GameStateService (wires join gate and transactional player handlers).
	  5. Start LobbyService (wires LobbyIntegration and SetReady/SetRole BEFORE players join).
	  6. Start PlayerService (player admission, 4-player cap, ClientReady, Notice).

	If a startup step fails, this script prints a readable [ERROR] message and then
	stops with a real (red) error, so a broken server can never look like a healthy one.
]]

-- Original connection test messages (kept from the initial Rojo setup)
print("THE ACCOUNTING OFFICE")
print("Server connection successful!")
print("Welcome to the accounting team.")

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- Direct lookups. These objects come from the Rojo project file, so they already exist when
-- the server starts. If one is missing (for example Rojo is not connected), Roblox stops here
-- with an error that names exactly what is missing, instead of waiting forever.
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Logger = require(script.Util.Logger)
local GameStateService = require(script.Services.GameStateService)
local LobbyService = require(script.Services.LobbyService)
local PlayerService = require(script.Services.PlayerService)

local log = Logger.new("Server")

type StartupStep = {
	name: string,
	run: () -> (),
}

local remotes: { [string]: RemoteEvent }? = nil

-- Each startup step has a name (for the Output window) and a function to run.
local startupSteps: { StartupStep } = {
	{
		name = "Validate configuration",
		run = function()
			Config.validate()
		end,
	},
	{
		name = "Check Roblox player limit",
		run = function()
			-- This only warns. The real limit is set in Roblox game settings, not in code.
			local placeLimit = Players.MaxPlayers

			if placeLimit == Config.MAX_PLAYERS then
				log.info("Place player limit matches the game design: %d players", placeLimit)
			elseif placeLimit > Config.MAX_PLAYERS then
				log.warn(
					"The place allows %d players but the game is designed for %d. "
						.. "Set Maximum Players to %d in Game Settings > Players. "
						.. "(PlayerService is also enforcing the %d-player limit on the server.)",
					placeLimit,
					Config.MAX_PLAYERS,
					Config.MAX_PLAYERS,
					Config.MAX_PLAYERS
				)
			else
				log.warn(
					"The place allows only %d players but the game is designed for %d, "
						.. "so %d seat(s) can never be used. "
						.. "Set Maximum Players to %d in Game Settings > Players.",
					placeLimit,
					Config.MAX_PLAYERS,
					Config.MAX_PLAYERS - placeLimit,
					Config.MAX_PLAYERS
				)
			end
		end,
	},
	{
		name = "Create remotes",
		run = function()
			remotes = Remotes.createAll()
		end,
	},
	{
		name = "Start GameStateService",
		run = function()
			if remotes == nil then
				error("Remotes were not created before starting GameStateService", 0)
			end
			GameStateService.start(remotes)
		end,
	},
	{
		name = "Start LobbyService",
		run = function()
			if remotes == nil then
				error("Remotes were not created before starting LobbyService", 0)
			end
			LobbyService.start(remotes)
		end,
	},
	{
		name = "Start PlayerService",
		run = function()
			if remotes == nil then
				error("Remotes were not created before starting PlayerService", 0)
			end
			PlayerService.start(remotes)
		end,
	},
}

log.info("Starting %s server...", Config.GAME_NAME)
log.info("Environment: %s", if RunService:IsStudio() then "Roblox Studio" else "Live server")

local failureSummary: string? = nil

for index, step in startupSteps do
	-- xpcall catches errors so a failing step is reported clearly instead of silently breaking things.
	-- (The small wrapper function gives xpcall a value to return, which strict mode needs.)
	local success, errorMessage = xpcall(function(): string?
		step.run()
		return nil
	end, debug.traceback)

	if success then
		log.info("Step %d/%d OK: %s", index, #startupSteps, step.name)
	else
		log.error("Step %d/%d FAILED: %s\n%s", index, #startupSteps, step.name, tostring(errorMessage))
		failureSummary = string.format(
			"[AccountingOffice] Server startup failed at step %d/%d (%s). See the [ERROR] lines above.",
			index,
			#startupSteps,
			step.name
		)
		break -- Do not continue with a half-started server.
	end
end

if failureSummary ~= nil then
	log.error("Server startup STOPPED. The server is NOT ready.")
	error(failureSummary, 0) -- A genuine uncaught error: shows in red and ends this script.
end

log.info("Server bootstrap finished (milestone 1D). GameStateService, LobbyService, and PlayerService are active.")