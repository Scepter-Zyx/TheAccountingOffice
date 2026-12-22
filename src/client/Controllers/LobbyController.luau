--!strict
--[[
	LobbyController.luau  (client UI controller)

	Rojo location:
		StarterPlayer > StarterPlayerScripts > Client > Controllers > LobbyController

	Builds and updates a lightweight, responsive lobby ScreenGui for desktop
	and mobile screens. This controller is strictly READ-ONLY over game state:
	  - Clicking Ready or Role buttons only sends SetReady / SetRole to the server.
	  - Visuals update ONLY when a validated StateSnapshot arrives via render().
	  - Hides automatically when phase leaves Lobby and Countdown.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Types = require(ReplicatedStorage.Shared.Types)

local PLAYER_GUI_TIMEOUT_SECONDS = 10
local MAX_ROSTER_SLOTS = 4

local COLOR_CARD_BG = Color3.fromRGB(24, 28, 38)
local COLOR_PANEL_BG = Color3.fromRGB(34, 40, 54)
local COLOR_ROW_BG = Color3.fromRGB(43, 50, 66)
local COLOR_TEXT_PRIMARY = Color3.fromRGB(242, 245, 250)
local COLOR_TEXT_MUTED = Color3.fromRGB(178, 187, 204)
local COLOR_READY_BG = Color3.fromRGB(40, 148, 88)
local COLOR_NOT_READY_BG = Color3.fromRGB(88, 96, 114)
local COLOR_COUNTDOWN_BG = Color3.fromRGB(186, 126, 26)
local COLOR_ROLE_DEFAULT = Color3.fromRGB(52, 61, 82)
local COLOR_ROLE_SELECTED = Color3.fromRGB(56, 116, 206)
local COLOR_NOTICE_INFO = Color3.fromRGB(42, 64, 96)
local COLOR_NOTICE_WARN = Color3.fromRGB(122, 86, 24)
local COLOR_NOTICE_ERROR = Color3.fromRGB(132, 42, 48)
local COLOR_CANCEL_READY = Color3.fromRGB(184, 68, 68)

type RosterRow = {
	frame: Frame,
	nameLabel: TextLabel,
	roleLabel: TextLabel,
	statusLabel: TextLabel,
}

local initialized = false
local localUserId = 0
local lastSnapshot: Types.StateSnapshot? = nil

local screenGui: ScreenGui? = nil
local countLabel: TextLabel? = nil
local statusBanner: TextLabel? = nil
local noticeLabel: TextLabel? = nil
local readyButton: TextButton? = nil
local clearRoleButton: TextButton? = nil
local roleButtons: { [Types.SuggestedRole]: TextButton } = {}
local rosterRows: { RosterRow } = {}

local LobbyController = {}

local function addCorner(parent: GuiObject, radiusPx: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radiusPx)
	corner.Parent = parent
end

local function addTextSizeLimit(label: GuiObject, minSize: number, maxSize: number)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = label
end

local function getLocalPlayerInfo(snapshot: Types.StateSnapshot?): Types.PublicPlayerInfo?
	if snapshot == nil then
		return nil
	end

	for _, info in snapshot.players do
		if info.userId == localUserId then
			return info
		end
	end

	return nil
end

local function buildUi(playerGui: PlayerGui, setReadyRemote: RemoteEvent, setRoleRemote: RemoteEvent)
	-- Clean up any old copy if it exists.
	local existing = playerGui:FindFirstChild("AccountingOfficeLobby")
	if existing ~= nil then
		existing:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "AccountingOfficeLobby"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = false -- Stays hidden until first validated StateSnapshot arrives.

	local card = Instance.new("ScrollingFrame")
	card.Name = "LobbyCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
    card.CanvasSize = UDim2.new(0, 0, 0, 0)
    card.AutomaticCanvasSize = Enum.AutomaticSize.Y
    card.ScrollingDirection = Enum.ScrollingDirection.Y
    card.ScrollBarThickness = 6
    card.ScrollBarImageColor3 = COLOR_TEXT_MUTED
	card.Size = UDim2.fromScale(0.92, 0.88)
	card.BackgroundColor3 = COLOR_CARD_BG
	card.BorderSizePixel = 0
	card.Parent = gui
	addCorner(card, 12)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(240, 180)
	sizeConstraint.MaxSize = Vector2.new(560, 640)
	sizeConstraint.Parent = card

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 14)
	padding.PaddingBottom = UDim.new(0, 14)
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = card

	local rootLayout = Instance.new("UIListLayout")
	rootLayout.FillDirection = Enum.FillDirection.Vertical
	rootLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rootLayout.Padding = UDim.new(0, 8)
	rootLayout.Parent = card

	-- 1. Header Bar ----------------------------------------------------------
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.LayoutOrder = 1
	header.Size = UDim2.new(1, 0, 0, 36)
	header.BackgroundTransparency = 1
	header.Parent = card

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.new(0.68, 0, 1, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = "THE ACCOUNTING OFFICE — LOBBY"
	title.TextColor3 = COLOR_TEXT_PRIMARY
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = header
	addTextSizeLimit(title, 12, 18)

	local countBadge = Instance.new("TextLabel")
	countBadge.Name = "PlayerCount"
	countBadge.AnchorPoint = Vector2.new(1, 0.5)
	countBadge.Position = UDim2.new(1, 0, 0.5, 0)
	countBadge.Size = UDim2.new(0.3, 0, 0.82, 0)
	countBadge.BackgroundColor3 = COLOR_PANEL_BG
	countBadge.Font = Enum.Font.GothamBold
	countBadge.Text = "Players: 0 / 4"
	countBadge.TextColor3 = COLOR_TEXT_PRIMARY
	countBadge.TextScaled = true
	countBadge.Parent = header
	addCorner(countBadge, 6)
	addTextSizeLimit(countBadge, 11, 14)

	-- 2. Countdown / Status Banner -------------------------------------------
	local banner = Instance.new("TextLabel")
	banner.Name = "StatusBanner"
	banner.LayoutOrder = 2
	banner.Size = UDim2.new(1, 0, 0, 34)
	banner.BackgroundColor3 = COLOR_PANEL_BG
	banner.Font = Enum.Font.GothamSemibold
	banner.Text = "Waiting for all players to ready up..."
	banner.TextColor3 = COLOR_TEXT_PRIMARY
	banner.TextScaled = true
	banner.Parent = card
	addCorner(banner, 8)
	addTextSizeLimit(banner, 12, 16)

	-- 3. Notice Status Line --------------------------------------------------
	local notice = Instance.new("TextLabel")
	notice.Name = "NoticeLine"
	notice.LayoutOrder = 3
	notice.Size = UDim2.new(1, 0, 0, 26)
	notice.BackgroundColor3 = COLOR_NOTICE_INFO
	notice.Font = Enum.Font.Gotham
	notice.Text = "Connecting to office..."
	notice.TextColor3 = COLOR_TEXT_PRIMARY
	notice.TextScaled = true
	notice.Visible = false
	notice.Parent = card
	addCorner(notice, 6)
	addTextSizeLimit(notice, 10, 13)

	-- 4. Player Roster Panel (4 reusable rows) -------------------------------
	local rosterFrame = Instance.new("Frame")
	rosterFrame.Name = "RosterPanel"
	rosterFrame.LayoutOrder = 4
	rosterFrame.Size = UDim2.new(1, 0, 0, 172)
	rosterFrame.BackgroundColor3 = COLOR_PANEL_BG
	rosterFrame.BorderSizePixel = 0
	rosterFrame.Parent = card
	addCorner(rosterFrame, 8)

	local rosterPad = Instance.new("UIPadding")
	rosterPad.PaddingTop = UDim.new(0, 6)
	rosterPad.PaddingBottom = UDim.new(0, 6)
	rosterPad.PaddingLeft = UDim.new(0, 8)
	rosterPad.PaddingRight = UDim.new(0, 8)
	rosterPad.Parent = rosterFrame

	local rosterLayout = Instance.new("UIListLayout")
	rosterLayout.FillDirection = Enum.FillDirection.Vertical
	rosterLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rosterLayout.Padding = UDim.new(0, 6)
	rosterLayout.Parent = rosterFrame

	table.clear(rosterRows)
	for slot = 1, MAX_ROSTER_SLOTS do
		local row = Instance.new("Frame")
		row.Name = "PlayerRow_" .. tostring(slot)
		row.LayoutOrder = slot
		row.Size = UDim2.new(1, 0, 0, 35)
		row.BackgroundColor3 = COLOR_ROW_BG
		row.BorderSizePixel = 0
		row.Visible = false
		row.Parent = rosterFrame
		addCorner(row, 6)

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "NameLabel"
		nameLbl.Position = UDim2.new(0, 8, 0, 0)
		nameLbl.Size = UDim2.new(0.42, -8, 1, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Enum.Font.GothamSemibold
		nameLbl.Text = ""
		nameLbl.TextColor3 = COLOR_TEXT_PRIMARY
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.Parent = row
		addTextSizeLimit(nameLbl, 11, 14)

		local roleLbl = Instance.new("TextLabel")
		roleLbl.Name = "RoleLabel"
		roleLbl.Position = UDim2.new(0.43, 0, 0, 0)
		roleLbl.Size = UDim2.new(0.32, 0, 1, 0)
		roleLbl.BackgroundTransparency = 1
		roleLbl.Font = Enum.Font.Gotham
		roleLbl.Text = "No Role"
		roleLbl.TextColor3 = COLOR_TEXT_MUTED
		roleLbl.TextScaled = true
		roleLbl.TextXAlignment = Enum.TextXAlignment.Center
		roleLbl.Parent = row
		addTextSizeLimit(roleLbl, 10, 13)

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "StatusLabel"
		statusLbl.AnchorPoint = Vector2.new(1, 0.5)
		statusLbl.Position = UDim2.new(1, -6, 0.5, 0)
		statusLbl.Size = UDim2.new(0.22, 0, 0.72, 0)
		statusLbl.BackgroundColor3 = COLOR_NOT_READY_BG
		statusLbl.Font = Enum.Font.GothamBold
		statusLbl.Text = "NOT READY"
		statusLbl.TextColor3 = COLOR_TEXT_PRIMARY
		statusLbl.TextScaled = true
		statusLbl.Parent = row
		addCorner(statusLbl, 5)
		addTextSizeLimit(statusLbl, 9, 12)

		table.insert(rosterRows, {
			frame = row,
			nameLabel = nameLbl,
			roleLabel = roleLbl,
			statusLabel = statusLbl,
		})
	end

	-- 5. Suggested Role Picker -----------------------------------------------
	local roleHint = Instance.new("TextLabel")
	roleHint.Name = "RoleHint"
	roleHint.LayoutOrder = 5
	roleHint.Size = UDim2.new(1, 0, 0, 20)
	roleHint.BackgroundTransparency = 1
	roleHint.Font = Enum.Font.Gotham
	roleHint.Text = "Suggested roles (optional — everyone can help with any task):"
	roleHint.TextColor3 = COLOR_TEXT_MUTED
	roleHint.TextScaled = true
	roleHint.TextXAlignment = Enum.TextXAlignment.Left
	roleHint.Parent = card
	addTextSizeLimit(roleHint, 10, 13)

	local roleGridFrame = Instance.new("Frame")
	roleGridFrame.Name = "RoleGrid"
	roleGridFrame.LayoutOrder = 6
	roleGridFrame.Size = UDim2.new(1, 0, 0, 92)
	roleGridFrame.BackgroundTransparency = 1
	roleGridFrame.Parent = card

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.new(0.49, 0, 0, 42)
	gridLayout.CellPadding = UDim2.new(0.02, 0, 0, 8)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.Parent = roleGridFrame

	table.clear(roleButtons)
	for index, roleName in Types.Roles do
		local btn = Instance.new("TextButton")
		btn.Name = "Role_" .. tostring(index)
		btn.LayoutOrder = index
		btn.BackgroundColor3 = COLOR_ROLE_DEFAULT
		btn.AutoButtonColor = true
		btn.Font = Enum.Font.GothamSemibold
		btn.Text = roleName
		btn.TextColor3 = COLOR_TEXT_PRIMARY
		btn.TextScaled = true
		btn.Parent = roleGridFrame
		addCorner(btn, 7)
		addTextSizeLimit(btn, 11, 14)

		btn.Activated:Connect(function()
			setRoleRemote:FireServer(roleName)
		end)

		roleButtons[roleName] = btn
	end

	local clearBtn = Instance.new("TextButton")
	clearBtn.Name = "ClearRoleButton"
	clearBtn.LayoutOrder = 7
	clearBtn.Size = UDim2.new(1, 0, 0, 32)
	clearBtn.BackgroundColor3 = COLOR_PANEL_BG
	clearBtn.AutoButtonColor = true
	clearBtn.Font = Enum.Font.Gotham
	clearBtn.Text = "Clear Role Selection"
	clearBtn.TextColor3 = COLOR_TEXT_MUTED
	clearBtn.TextScaled = true
	clearBtn.Parent = card
	addCorner(clearBtn, 6)
	addTextSizeLimit(clearBtn, 11, 13)

	clearBtn.Activated:Connect(function()
		setRoleRemote:FireServer(nil)
	end)

	-- 6. Primary Ready / Cancel Ready Button ---------------------------------
	local readyBtn = Instance.new("TextButton")
	readyBtn.Name = "ReadyButton"
	readyBtn.LayoutOrder = 8
	readyBtn.Size = UDim2.new(1, 0, 0, 48)
	readyBtn.BackgroundColor3 = COLOR_READY_BG
	readyBtn.AutoButtonColor = true
	readyBtn.Font = Enum.Font.GothamBold
	readyBtn.Text = "Ready Up"
	readyBtn.TextColor3 = COLOR_TEXT_PRIMARY
	readyBtn.TextScaled = true
	readyBtn.Parent = card
	addCorner(readyBtn, 8)
	addTextSizeLimit(readyBtn, 14, 18)

	readyBtn.Activated:Connect(function()
		local localInfo = getLocalPlayerInfo(lastSnapshot)
		local currentReady = if localInfo ~= nil then localInfo.isReady else false
		setReadyRemote:FireServer(not currentReady)
	end)

	gui.Parent = playerGui

	screenGui = gui
	countLabel = countBadge
	statusBanner = banner
	noticeLabel = notice
	readyButton = readyBtn
	clearRoleButton = clearBtn
end

--[[
	LobbyController.init(setReadyRemote, setRoleRemote) -> boolean
	Must be called BEFORE connecting StateSnapshot and BEFORE sending ClientReady.
]]
function LobbyController.init(setReadyRemote: RemoteEvent, setRoleRemote: RemoteEvent): boolean
	if initialized then
		return true
	end

	local localPlayer = Players.LocalPlayer
	if localPlayer == nil then
		warn("[AccountingOffice][LobbyController][WARN] LocalPlayer is not available.")
		return false
	end

	local playerGui = localPlayer:WaitForChild("PlayerGui", PLAYER_GUI_TIMEOUT_SECONDS)
	if playerGui == nil or not playerGui:IsA("PlayerGui") then
		warn("[AccountingOffice][LobbyController][WARN] Timed out waiting for PlayerGui.")
		return false
	end

	localUserId = localPlayer.UserId
	buildUi(playerGui, setReadyRemote, setRoleRemote)
	initialized = true
	return true
end

function LobbyController.showNotice(message: string, level: string?)
	if not initialized or noticeLabel == nil then
		return
	end

	noticeLabel.Text = message
	noticeLabel.Visible = true

	if level == "warn" then
		noticeLabel.BackgroundColor3 = COLOR_NOTICE_WARN
	elseif level == "error" then
		noticeLabel.BackgroundColor3 = COLOR_NOTICE_ERROR
	else
		noticeLabel.BackgroundColor3 = COLOR_NOTICE_INFO
	end
end

function LobbyController.render(snapshot: Types.StateSnapshot)
	if not initialized or screenGui == nil then
		return
	end

	lastSnapshot = snapshot

	local isLobbyVisible = (snapshot.phase == Types.Phases.LOBBY or snapshot.phase == Types.Phases.COUNTDOWN)
	screenGui.Enabled = isLobbyVisible

	if not isLobbyVisible then
		return
	end

	if countLabel ~= nil then
		countLabel.Text = string.format("Players: %d / %d", snapshot.playerCount, snapshot.maxPlayers)
	end

	if statusBanner ~= nil then
		if snapshot.phase == Types.Phases.COUNTDOWN and snapshot.countdownSeconds ~= nil then
			statusBanner.Text = string.format("Starting workday in %d...", snapshot.countdownSeconds)
			statusBanner.BackgroundColor3 = COLOR_COUNTDOWN_BG
		else
			statusBanner.Text = "Waiting for all players to ready up..."
			statusBanner.BackgroundColor3 = COLOR_PANEL_BG
		end
	end

	-- Update player roster rows.
	for index = 1, MAX_ROSTER_SLOTS do
		local row = rosterRows[index]
		local playerInfo = snapshot.players[index]

		if playerInfo ~= nil then
			row.frame.Visible = true
			local suffix = if playerInfo.userId == localUserId then " (You)" else ""
			row.nameLabel.Text = playerInfo.displayName .. suffix
			row.roleLabel.Text = if playerInfo.role ~= nil then playerInfo.role else "No Role"

			if playerInfo.isReady then
				row.statusLabel.Text = "READY"
				row.statusLabel.BackgroundColor3 = COLOR_READY_BG
			else
				row.statusLabel.Text = "NOT READY"
				row.statusLabel.BackgroundColor3 = COLOR_NOT_READY_BG
			end
		else
			row.frame.Visible = false
		end
	end

	-- Highlight local player's active role and update Ready button.
	local localInfo = getLocalPlayerInfo(snapshot)
	local localRole = if localInfo ~= nil then localInfo.role else nil
	local localReady = if localInfo ~= nil then localInfo.isReady else false

	for roleName, button in pairs(roleButtons) do
		button.BackgroundColor3 = if localRole == roleName then COLOR_ROLE_SELECTED else COLOR_ROLE_DEFAULT
	end

	if clearRoleButton ~= nil then
		clearRoleButton.TextColor3 = if localRole ~= nil then COLOR_TEXT_PRIMARY else COLOR_TEXT_MUTED
	end

	if readyButton ~= nil then
		if localReady then
			readyButton.Text = "Cancel Ready"
			readyButton.BackgroundColor3 = COLOR_CANCEL_READY
		else
			readyButton.Text = "Ready Up"
			readyButton.BackgroundColor3 = COLOR_READY_BG
		end
	end
end

return table.freeze(LobbyController)