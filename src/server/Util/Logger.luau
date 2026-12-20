--!strict
--[[
	Logger.luau  (server)

	Prints labeled messages to the Output window so you can see which part of
	the game wrote each line.

	WHERE IT LIVES (because of the Rojo mapping):
		ServerScriptService
		  Server            <- the Script made from init.server.luau
		    Util
		      Logger        <- this file
		    Services        <- (future) folder of service modules

	HOW TO REQUIRE IT:
		From the bootstrap script (init.server.luau):
			local Logger = require(script.Util.Logger)
		From a module inside src/server/Services/ (for example PlayerService):
			local Logger = require(script.Parent.Parent.Util.Logger)

	HOW TO USE IT:
		local log = Logger.new("PlayerService")

		log.info("Server ready")
		log.info("Player %s joined", player.Name)   -- %s is replaced by the value after the comma
		log.warn("Slow response")
		log.error("Something failed: %s", errorMessage)
		log.debug("Extra detail")                   -- only shown when Config.DEBUG_LOGGING is true

	Logging never crashes the game: if a message is formatted wrongly, it is
	still printed, with a note about the problem.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Direct lookup: if ReplicatedStorage.Shared.Config is missing (for example Rojo is not
-- connected), Roblox stops immediately with an error that names the missing object.
local Config = require(ReplicatedStorage.Shared.Config)

local PREFIX = "[AccountingOffice]"

export type Logger = {
	debug: (message: string, ...any) -> (),
	info: (message: string, ...any) -> (),
	warn: (message: string, ...any) -> (),
	error: (message: string, ...any) -> (),
}

local LoggerModule = {}

local function formatMessage(message: any, ...: any): string
	local text = tostring(message)

	if select("#", ...) == 0 then
		return text
	end

	local success, result = pcall(string.format, text, ...)
	if success then
		return tostring(result)
	end

	return text .. " (log formatting failed: " .. tostring(result) .. ")"
end

function LoggerModule.new(source: string): Logger
	local sourceName = if type(source) == "string" and source ~= "" then source else "Unknown"
	local tag = PREFIX .. "[" .. sourceName .. "]"

	local logger = {}

	function logger.debug(message: string, ...: any)
		if Config.DEBUG_LOGGING then
			print(tag .. "[DEBUG] " .. formatMessage(message, ...))
		end
	end

	function logger.info(message: string, ...: any)
		print(tag .. " " .. formatMessage(message, ...))
	end

	function logger.warn(message: string, ...: any)
		warn(tag .. "[WARN] " .. formatMessage(message, ...))
	end

	-- Shows as a warning (orange) but does NOT stop the script. Used for serious problems.
	function logger.error(message: string, ...: any)
		warn(tag .. "[ERROR] " .. formatMessage(message, ...))
	end

	return logger
end

return table.freeze(LoggerModule)