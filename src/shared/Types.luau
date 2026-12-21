--!strict
--[[
	Types.luau  (shared: used by both the server and the clients)

	Defines the exact shape of PUBLIC game-state data sent from the server to
	clients. Keeping these definitions in one shared file ensures the server
	and every client agree on what a valid StateSnapshot looks like.

	SECURITY RULE:
	  Never add Actual Balance, Actual Revenue, Actual Expenses, hidden
	  discrepancy lists, or any other server-only secrets to this file.
]]

export type GamePhase =
	"Lobby"
	| "Countdown"
	| "Workday"
	| "DayEnd"
	| "FinalAudit"
	| "WeekComplete"

export type PublicPlayerInfo = {
	userId: number,
	name: string,
	displayName: string,
	clientReady: boolean,
}

export type StateSnapshot = {
	revision: number,
	phase: GamePhase,
	maxPlayers: number,
	playerCount: number,
	players: { PublicPlayerInfo },
	allowLateJoin: boolean,
}

local Phases = table.freeze({
	LOBBY = "Lobby" :: GamePhase,
	COUNTDOWN = "Countdown" :: GamePhase,
	WORKDAY = "Workday" :: GamePhase,
	DAY_END = "DayEnd" :: GamePhase,
	FINAL_AUDIT = "FinalAudit" :: GamePhase,
	WEEK_COMPLETE = "WeekComplete" :: GamePhase,
})

local ValidPhases: { [string]: boolean } = table.freeze({
	Lobby = true,
	Countdown = true,
	Workday = true,
	DayEnd = true,
	FinalAudit = true,
	WeekComplete = true,
})

local Types = {
	Phases = Phases,
	ValidPhases = ValidPhases,
}

return table.freeze(Types)