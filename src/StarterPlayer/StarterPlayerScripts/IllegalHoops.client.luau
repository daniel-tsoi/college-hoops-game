-- Illegal Hoops client: the lobby entry button, and while on the court the
-- controls, HUD (scoreboard, event feed, player card, ability bar, item slot),
-- the join wheel, the results screen, sprint, night lighting and effects.
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)
local Items = require(Shared.Items)
local Abilities = require(Shared.Abilities)
local Courts = require(Shared.Courts)
local ScoreFx = require(Shared.ScoreFx)
local ScoreFxPlayer = require(Shared.ScoreFxPlayer)
local Poses = require(Shared.Poses)
local StarterGui = game:GetService("StarterGui")

local player = Players.LocalPlayer
local stateRoot = ReplicatedStorage:WaitForChild("IllegalHoopsState")
local ballFolder = workspace:WaitForChild("IllegalHoopsBalls")
local camera = workspace.CurrentCamera
local FLAT = Vector3.new(1, 0, 1)

--------------------------------------------------------------------------------
-- State helpers
--------------------------------------------------------------------------------

local function character(): Model?
	return player.Character
end

local function parts(): (Humanoid?, BasePart?)
	local char = character()
	if not char then
		return nil, nil
	end
	return char:FindFirstChildOfClass("Humanoid"), char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- The court I'm on (Main when I'm in the lobby).
local function myCourtId(): string
	return player:GetAttribute("HoopsCourt") or "Main"
end

local function myCourt(): Courts.Court
	return Courts.get(myCourtId()) or Courts.LIST[1]
end

-- Live state of my court (ReplicatedStorage.IllegalHoopsState.<court>).
local function courtState(): Instance
	return stateRoot:FindFirstChild(myCourtId()) or stateRoot
end

local function ball(): BasePart?
	return ballFolder:FindFirstChild("Ball_" .. myCourtId()) :: BasePart?
end

local function hasBall(): boolean
	local b = ball()
	return b ~= nil and b:GetAttribute("HolderId") == player.UserId
end

local function now(): number
	return workspace:GetServerTimeNow()
end

local function active(name: string): boolean
	local char = character()
	return char ~= nil and (char:GetAttribute(name) or 0) > now()
end

local function stunned(): boolean
	local char = character()
	if not char then
		return true
	end
	return (char:GetAttribute("StunnedUntil") or 0) > now() or char:GetAttribute("Dunking") == true
end

local function myTeam(): string?
	return player:GetAttribute("HoopsTeam")
end

local function onCourt(): boolean
	return myTeam() ~= nil
end

local function distToMyHoop(): number?
	local team = myTeam()
	local _, root = parts()
	if not team or not root then
		return nil
	end
	local rim = Courts.rimFor(myCourt(), team)
	return ((rim - root.Position) * FLAT).Magnitude
end

local function dunkRange(): number
	return if active("LegendUntil") then Config.DUNK_RANGE * 2.6 else Config.DUNK_RANGE
end

local function flatLook(): Vector3
	local _, root = parts()
	local look = (if root then root.CFrame.LookVector else camera.CFrame.LookVector) * FLAT
	return if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
end

local function moveDir(): Vector3
	local hum = parts()
	if hum and hum.MoveDirection.Magnitude > 0.1 then
		return (hum.MoveDirection * FLAT).Unit
	end
	local look = camera.CFrame.LookVector * FLAT
	return if look.Magnitude > 0.01 then look.Unit else flatLook()
end

local function persona(): any?
	local raw = player:GetAttribute("HoopsPersona")
	if typeof(raw) ~= "string" then
		return nil
	end
	local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
	if ok and typeof(data) == "table" then
		-- Hall of Famers and non-college pros both play as legends.
		data.legend = data.hof == true or data.nonCollege == true
		return data
	end
	return nil
end

-- My signature ability right now (Legend Mode is once per game).
local function myAbility(p: any?): Abilities.Ability
	local legendNow = p and p.legend and not player:GetAttribute("HoopsLegendUsed")
	return Abilities.forPersona(p and p.position, legendNow)
end

--------------------------------------------------------------------------------
-- Look: dark asphalt panels, one orange accent, team colours, keycaps.
--------------------------------------------------------------------------------

local function fontOr(name: string, fallback: Enum.Font): Enum.Font
	local ok, f = pcall(function()
		return (Enum.Font :: any)[name]
	end)
	return if ok and f then f else fallback
end

-- Chunky game type: Luckiest Guy for headlines, Fredoka One for everything else.
local DISPLAY = fontOr("LuckiestGuy", Enum.Font.GothamBlack)
local HEAVY = fontOr("FredokaOne", Enum.Font.GothamBlack)
local BOLD = fontOr("FredokaOne", Enum.Font.GothamBold)
local BODY = Enum.Font.GothamMedium

local INK = Color3.fromRGB(12, 10, 20)
local PANEL = Color3.fromRGB(34, 30, 52)
local LINE = Color3.fromRGB(12, 10, 20)
local MUTED = Color3.fromRGB(165, 165, 180)
local ORANGE = Color3.fromRGB(255, 140, 40)
local GOLD = Color3.fromRGB(255, 210, 70)
local WHITE = Color3.new(1, 1, 1)

local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "HoopsHud"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = false
gui.Enabled = false
gui.DisplayOrder = 20
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local function new(className: string, props: { [string]: any }): any
	local obj = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(obj :: any)[k] = v
		end
	end
	if props.Parent then
		obj.Parent = props.Parent
	end
	return obj
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = props.BackgroundTransparency or 1
	props.Font = props.Font or HEAVY
	props.TextColor3 = props.TextColor3 or WHITE
	return new("TextLabel", props)
end

local function corner(parent: Instance, r: number)
	new("UICorner", { CornerRadius = UDim.new(0, r), Parent = parent })
end

local function outline(parent: Instance, thickness: number?, color: Color3?, transparency: number?)
	return new("UIStroke", {
		Thickness = thickness or 1,
		Color = color or LINE,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

local function textStroke(parent: Instance, thickness: number?)
	return new("UIStroke", {
		Thickness = (thickness or 2) + 0.5,
		Color = INK,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = parent,
	})
end

-- Game-style panel: rounded, a light-to-dark gradient, thick black outline and a
-- darker "lip" along the bottom edge so it reads as a raised tile.
local function panel(props: { [string]: any }): Frame
	local base = props.BackgroundColor3 or PANEL
	props.BackgroundColor3 = base
	props.BackgroundTransparency = props.BackgroundTransparency or 0.02
	props.BorderSizePixel = 0
	local f = new("Frame", props)
	corner(f, 10)
	outline(f, 2.5, INK, 0)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 165)),
		Rotation = 90,
		Parent = f,
	})
	local lip = new("Frame", {
		Name = "Lip",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 4),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		ZIndex = (props.ZIndex or 1),
		Parent = f,
	})
	new("UICorner", { CornerRadius = UDim.new(0, 10), Parent = lip })
	return f
end

local playClick: () -> () = function() end

-- Chunky game button: coloured, gradient, black outline, lip, click sound.
local function gameButton(props: { [string]: any }, color: Color3): TextButton
	props.BackgroundColor3 = color
	props.BorderSizePixel = 0
	props.AutoButtonColor = false
	props.Font = props.Font or DISPLAY
	props.TextColor3 = props.TextColor3 or Color3.new(1, 1, 1)
	local parent = props.Parent
	props.Parent = nil
	local b = new("TextButton", props)
	b:SetAttribute("NoButtonDepth", true)
	b.Parent = parent
	corner(b, 10)
	outline(b, 2.5, INK, 0)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(165, 165, 175)),
		Rotation = 90,
		Parent = b,
	})
	new("UIStroke", {
		Thickness = 2,
		Color = INK,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = b,
	})
	local scale = new("UIScale", { Parent = b })
	b.MouseEnter:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.12, Enum.EasingStyle.Back), { Scale = 1.06 }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.12), { Scale = 1 }):Play()
	end)
	b.MouseButton1Down:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.06), { Scale = 0.94 }):Play()
	end)
	b.MouseButton1Up:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.1, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	end)
	b.Activated:Connect(function()
		playClick()
	end)
	return b
end

-- A light keyboard key with a darker bottom edge.
local function keycap(parent: Instance, key: string, pos: UDim2?, size: number?): Frame
	local s = size or 22
	local w = math.max(s, #key * 8 + 10)
	local base = new("Frame", {
		Size = UDim2.fromOffset(w, s + 3),
		Position = pos or UDim2.new(),
		BackgroundColor3 = Color3.fromRGB(120, 120, 132),
		BorderSizePixel = 0,
		Parent = parent,
	})
	corner(base, 4)
	local top = label({
		Size = UDim2.new(1, 0, 0, s),
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromRGB(236, 236, 242),
		Text = key,
		TextSize = 12,
		Font = HEAVY,
		TextColor3 = INK,
		Parent = base,
	})
	corner(top, 4)
	return base
end

-- Sound effects: public ProSoundEffects / Roblox audio, routed through the
-- HoopsSFX sound group so the Settings SFX bars control them like the rest of
-- the game. Clips with maxTime fade out early (the source files run long).
local SettingsState = nil
do
	local module = script.Parent:FindFirstChild("SettingsState")
	if module then
		local ok, result = pcall(require, module)
		if ok then
			SettingsState = result
		end
	end
end
local sfxGroup: SoundGroup? = if SettingsState then SettingsState.soundGroup() else nil

type SfxDef = { id: string, volume: number, maxTime: number? }
local SFX: { [string]: SfxDef } = {
	click = { id = "rbxassetid://15675032796", volume = 0.45 },
	bright = { id = "rbxassetid://15675059323", volume = 0.5 },
	whoosh = { id = "rbxassetid://15674975792", volume = 0.5 },
	swish = { id = "rbxassetid://9113342695", volume = 0.75, maxTime = 1.6 },
	hit = { id = "rbxassetid://9117969687", volume = 0.6 },
	impact = { id = "rbxassetid://9113524242", volume = 0.7, maxTime = 1.2 },
	slam = { id = "rbxassetid://9114036511", volume = 0.9 },
	zap = { id = "rbxassetid://9118804936", volume = 0.5, maxTime = 1.4 },
	thunder = { id = "rbxassetid://9120016021", volume = 0.7, maxTime = 2.5 },
	ice = { id = "rbxassetid://9114858583", volume = 0.6, maxTime = 1.5 },
	rocket = { id = "rbxassetid://12222065", volume = 0.5, maxTime = 1.8 },
	pop = { id = "rbxassetid://9112872058", volume = 0.6 },
	fire = { id = "rbxassetid://9114442370", volume = 0.6 },
	coin = { id = "rbxassetid://127645268874265", volume = 0.6 },
	buzzer = { id = "rbxassetid://9119561249", volume = 0.55, maxTime = 2.2 },
}
local sfxBase: { [string]: Sound } = {}
for name, def in SFX do
	sfxBase[name] = new("Sound", {
		Name = "HoopsSfx_" .. name,
		SoundId = def.id,
		Volume = def.volume,
		SoundGroup = sfxGroup,
		Parent = SoundService,
	})
end

-- Plays a sound effect. With a world position it is 3D: loud close by, quiet
-- across the court.
local function sfx(name: string, pitch: number?, at: Vector3?, volume: number?)
	local base = sfxBase[name]
	if not base then
		return
	end
	local def = SFX[name]
	local life = (def.maxTime or 4) + 0.5
	local s = base:Clone()
	s.PlaybackSpeed = pitch or 1
	s.Volume = base.Volume * (volume or 1)
	if at then
		local holder = Instance.new("Attachment")
		holder.Position = at -- Terrain sits at the origin, so this is world space
		holder.Parent = workspace.Terrain
		s.RollOffMinDistance = 14
		s.RollOffMaxDistance = 150
		s.Parent = holder
		Debris:AddItem(holder, life)
	else
		s.Parent = SoundService
		Debris:AddItem(s, life)
	end
	s:Play()
	if def.maxTime then
		task.delay(def.maxTime - 0.3, function()
			if s.Parent then
				TweenService:Create(s, TweenInfo.new(0.3), { Volume = 0 }):Play()
			end
		end)
	end
end

-- Studio only: warn about any sound that fails to load so it can be swapped.
if RunService:IsStudio() then
	task.spawn(function()
		local list = {}
		for _, sound in sfxBase do
			table.insert(list, sound)
		end
		local failed = 0
		game:GetService("ContentProvider"):PreloadAsync(list, function(id, status)
			if status ~= Enum.AssetFetchStatus.Success then
				failed += 1
				warn("[IllegalHoops] sound failed to load:", id, status)
			end
		end)
		print(string.format("[IllegalHoops] sounds checked: %d ok, %d failed", #list - failed, failed))
	end)
end

local function tickSound()
	sfx("click", 1.2, nil, 0.7)
end
playClick = function()
	sfx("click", 1, nil, 0.8)
end

-- Rarity stingers layered on the swish (higher rarity, bigger sound).
local RARITY_SFX: { [string]: { { any } } } = {
	Common = { { "bright", 1.1 } },
	Rare = { { "bright", 1.3 }, { "pop", 1.2 } },
	Epic = { { "zap", 1.2 }, { "bright", 1.5 } },
	Legendary = { { "fire", 1 }, { "thunder", 1.3 }, { "bright", 1.6 } },
	Mythical = { { "thunder", 0.8 }, { "slam", 1.4 }, { "bright", 1.8 }, { "coin", 1 } },
}
local function pingSound(pitch: number?)
	sfx("bright", pitch)
end
local function swoosh()
	sfx("whoosh")
end

--------------------------------------------------------------------------------
-- Scoreboard (top centre)
--------------------------------------------------------------------------------

local board = new("Frame", {
	Size = UDim2.fromOffset(420, 58),
	Position = UDim2.new(0.5, -210, 0, 6),
	BackgroundTransparency = 1,
	Parent = gui,
})

local function teamBlock(team: string, x: number): TextLabel
	local block = new("Frame", {
		Size = UDim2.new(0.3, 0, 1, 0),
		Position = UDim2.fromScale(x, 0),
		BackgroundColor3 = Config.TEAMS[team].color,
		BorderSizePixel = 0,
		Parent = board,
	})
	corner(block, 10)
	outline(block, 3, INK, 0)
	new("UIGradient", {
		Color = ColorSequence.new(WHITE, Color3.fromRGB(140, 140, 150)),
		Rotation = 90,
		Parent = block,
	})
	label({
		Size = UDim2.new(1, 0, 0, 14),
		Position = UDim2.fromOffset(0, 3),
		Text = string.upper(team),
		TextSize = 11,
		Font = HEAVY,
		TextTransparency = 0.25,
		Parent = block,
	})
	local score = label({
		Size = UDim2.new(1, 0, 1, -12),
		Position = UDim2.fromOffset(0, 12),
		Text = "0",
		TextSize = 40,
		Font = DISPLAY,
		Parent = block,
	})
	textStroke(score, 2)
	return score
end
local redScore = teamBlock("Red", 0)
local blueScore = teamBlock("Blue", 0.7)

local mid = panel({
	Size = UDim2.new(0.38, 0, 1, 0),
	Position = UDim2.fromScale(0.31, 0),
	BackgroundColor3 = INK,
	Parent = board,
})
local clock = label({
	Size = UDim2.new(1, 0, 0.62, 0),
	Text = "--",
	TextSize = 30,
	Font = DISPLAY,
	Parent = mid,
})
local phaseLabel = label({
	Size = UDim2.new(1, 0, 0.32, 0),
	Position = UDim2.fromScale(0, 0.62),
	Text = "",
	TextSize = 11,
	Font = BOLD,
	TextColor3 = ORANGE,
	Parent = mid,
})

local possession = label({
	Size = UDim2.fromOffset(260, 24),
	Position = UDim2.new(0.5, -130, 0, 68),
	BackgroundTransparency = 0.05,
	BackgroundColor3 = INK,
	Text = "",
	TextSize = 15,
	Font = BOLD,
	Parent = gui,
})
corner(possession, 12)
outline(possession, 2, Color3.fromRGB(255, 255, 255), 0.7)
-- Court name + "clear it" / inbound callouts under the possession pill.
local courtTag = label({
	Size = UDim2.fromOffset(260, 18),
	Position = UDim2.new(0.5, -130, 0, 95),
	Text = "",
	TextSize = 14,
	Font = DISPLAY,
	TextColor3 = GOLD,
	Parent = gui,
})
textStroke(courtTag, 1.5)

--------------------------------------------------------------------------------
-- Event feed (top left)
--------------------------------------------------------------------------------

local feed = new("Frame", {
	Size = UDim2.fromOffset(300, 150),
	Position = UDim2.fromOffset(12, 10),
	BackgroundTransparency = 1,
	Parent = gui,
})
new("UIListLayout", {
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
	VerticalAlignment = Enum.VerticalAlignment.Top,
	Parent = feed,
})
local feedOrder = 0

local function pushFeed(text: string, color: Color3?)
	feedOrder += 1
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = INK,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		LayoutOrder = -feedOrder,
		Parent = feed,
	})
	corner(row, 4)
	new("Frame", {
		Size = UDim2.new(0, 3, 1, -6),
		Position = UDim2.fromOffset(4, 3),
		BackgroundColor3 = color or ORANGE,
		BorderSizePixel = 0,
		Parent = row,
	})
	local text_ = label({
		Size = UDim2.new(1, -16, 1, 0),
		Position = UDim2.fromOffset(12, 0),
		Text = text,
		TextSize = 13,
		Font = BOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	local rows = {}
	for _, child in feed:GetChildren() do
		if child:IsA("Frame") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder > b.LayoutOrder
	end)
	for i = 6, #rows do
		rows[i]:Destroy()
	end
	task.delay(6, function()
		if row.Parent then
			local info = TweenInfo.new(0.6)
			TweenService:Create(row, info, { BackgroundTransparency = 1 }):Play()
			TweenService:Create(text_, info, { TextTransparency = 1 }):Play()
			task.wait(0.6)
			row:Destroy()
		end
	end)
end

--------------------------------------------------------------------------------
-- Top right: team tag + leave
--------------------------------------------------------------------------------

local teamTag = label({
	Size = UDim2.fromOffset(200, 20),
	Position = UDim2.new(1, -212, 0, 10),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextSize = 14,
	Font = HEAVY,
	Parent = gui,
})
textStroke(teamTag, 1.5)

local leaveButton = gameButton({
	Name = "Leave",
	Text = "LEAVE COURT",
	Size = UDim2.fromOffset(140, 34),
	Position = UDim2.new(1, -152, 0, 36),
	TextSize = 16,
	Parent = gui,
}, Color3.fromRGB(220, 60, 70))

--------------------------------------------------------------------------------
-- Announcements, pops, shot meter
--------------------------------------------------------------------------------

local announceLabel = label({
	Size = UDim2.new(0.9, 0, 0, 74),
	Position = UDim2.new(0.05, 0, 0.2, 0),
	Text = "",
	TextScaled = true,
	Font = DISPLAY,
	TextTransparency = 1,
	Parent = gui,
})
local announceStroke = textStroke(announceLabel, 4)
announceStroke.Transparency = 1
local announceSize = new("UITextSizeConstraint", { MaxTextSize = 64, Parent = announceLabel })

local popLabel = label({
	Size = UDim2.fromOffset(320, 30),
	Position = UDim2.new(0.5, -160, 0.5, 70),
	Text = "",
	TextSize = 24,
	Font = DISPLAY,
	TextTransparency = 1,
	Parent = gui,
})
local popStroke = textStroke(popLabel, 2)

local meter = new("Frame", {
	Size = UDim2.fromOffset(18, 170),
	Position = UDim2.new(0.5, 70, 0.5, -105),
	BackgroundColor3 = INK,
	BackgroundTransparency = 0.1,
	BorderSizePixel = 0,
	Visible = false,
	Parent = gui,
})
corner(meter, 4)
outline(meter, 2, WHITE, 0.6)
-- The top of the meter is a full charge (1.0); the perfect band sits right under it.
local meterMax = 1
local function band(center: number, half: number, color: Color3, z: number)
	local top = math.min(center + half, meterMax)
	local bottom = math.max(center - half, 0)
	new("Frame", {
		BorderSizePixel = 0,
		BackgroundColor3 = color,
		Size = UDim2.new(1, 0, (top - bottom) / meterMax, 0),
		Position = UDim2.new(0, 0, 1 - top / meterMax, 0),
		ZIndex = z,
		Parent = meter,
	})
end
band(Config.SWEET_SPOT, Config.PERFECT_WINDOW + Config.SHOT_WINDOW * 0.4, Color3.fromRGB(230, 200, 60), 2)
band(Config.SWEET_SPOT, Config.PERFECT_WINDOW, Color3.fromRGB(60, 230, 110), 3)
local fill = new("Frame", {
	BorderSizePixel = 0,
	BackgroundColor3 = WHITE,
	BackgroundTransparency = 0.25,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.fromScale(1, 0),
	ZIndex = 4,
	Parent = meter,
})
local tick = new("Frame", {
	BorderSizePixel = 0,
	BackgroundColor3 = Color3.fromRGB(255, 60, 60),
	AnchorPoint = Vector2.new(0, 0.5),
	Size = UDim2.new(1.8, 0, 0, 3),
	Position = UDim2.new(-0.4, 0, 1, 0),
	ZIndex = 5,
	Parent = meter,
})

local hint = label({
	Size = UDim2.fromOffset(320, 24),
	Position = UDim2.new(0.5, -160, 1, -232),
	Text = "",
	TextSize = 20,
	Font = DISPLAY,
	TextColor3 = GOLD,
	Parent = gui,
})
textStroke(hint, 2)

--------------------------------------------------------------------------------
-- Player card (bottom left): who you rolled, stat bars, stamina
--------------------------------------------------------------------------------

local STATS = {
	{ key = "shooting", short = "SHO" },
	{ key = "dribbling", short = "DRB" },
	{ key = "defense", short = "DEF" },
	{ key = "speed", short = "SPD" },
	{ key = "stamina", short = "STA" },
}

local card = panel({
	Size = UDim2.fromOffset(230, 150),
	Position = UDim2.new(0, 12, 1, -162),
	Parent = gui,
})
local cardStroke = card:FindFirstChildOfClass("UIStroke") :: UIStroke
local cardName = label({
	Size = UDim2.new(1, -20, 0, 22),
	Position = UDim2.fromOffset(10, 6),
	Text = "STREET BALLER",
	TextSize = 18,
	Font = DISPLAY,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Parent = card,
})
local cardSub = label({
	Size = UDim2.new(1, -20, 0, 14),
	Position = UDim2.fromOffset(10, 28),
	Text = "SF · 70 OVR",
	TextSize = 11,
	Font = BOLD,
	TextColor3 = MUTED,
	TextXAlignment = Enum.TextXAlignment.Left,
	Parent = card,
})
local hofBadge = label({
	Size = UDim2.fromOffset(44, 16),
	Position = UDim2.new(1, -54, 0, 9),
	BackgroundTransparency = 0,
	BackgroundColor3 = GOLD,
	Text = "HOF",
	TextSize = 11,
	TextColor3 = INK,
	Visible = false,
	Parent = card,
})
corner(hofBadge, 3)

local statFills: { [string]: Frame } = {}
local statValues: { [string]: TextLabel } = {}
for i, stat in STATS do
	local y = 46 + (i - 1) * 15
	label({
		Size = UDim2.fromOffset(30, 12),
		Position = UDim2.fromOffset(10, y),
		Text = stat.short,
		TextSize = 10,
		Font = BOLD,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local back = new("Frame", {
		Size = UDim2.new(1, -82, 0, 6),
		Position = UDim2.fromOffset(42, y + 3),
		BackgroundColor3 = Color3.fromRGB(44, 44, 54),
		BorderSizePixel = 0,
		Parent = card,
	})
	corner(back, 3)
	local f = new("Frame", {
		Size = UDim2.fromScale(0.66, 1),
		BackgroundColor3 = ORANGE,
		BorderSizePixel = 0,
		Parent = back,
	})
	corner(f, 3)
	statFills[stat.key] = f
	statValues[stat.key] = label({
		Size = UDim2.fromOffset(28, 12),
		Position = UDim2.new(1, -36, 0, y),
		Text = "66",
		TextSize = 11,
		Font = HEAVY,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = card,
	})
end

label({
	Size = UDim2.fromOffset(60, 12),
	Position = UDim2.fromOffset(10, 125),
	Text = "STAMINA",
	TextSize = 10,
	Font = BOLD,
	TextColor3 = MUTED,
	TextXAlignment = Enum.TextXAlignment.Left,
	Parent = card,
})
local staminaBack = new("Frame", {
	Size = UDim2.new(1, -82, 0, 6),
	Position = UDim2.fromOffset(72, 128),
	BackgroundColor3 = Color3.fromRGB(44, 44, 54),
	BorderSizePixel = 0,
	Parent = card,
})
corner(staminaBack, 3)
local staminaFill = new("Frame", {
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(90, 220, 140),
	BorderSizePixel = 0,
	Parent = staminaBack,
})
corner(staminaFill, 3)

local function statColor(v: number): Color3
	if v >= 90 then
		return GOLD
	elseif v >= 80 then
		return Color3.fromRGB(90, 220, 140)
	elseif v >= 70 then
		return ORANGE
	end
	return Color3.fromRGB(220, 90, 80)
end

local function refreshCard()
	local p = persona()
	local stats = p and p.stats or {}
	cardName.Text = if p then string.upper(p.name) else "STREET BALLER"
	cardSub.Text = if p
		then string.format(
			"%s · %d OVR%s",
			p.position or "?",
			p.overall or 0,
			if p.school then " · " .. string.upper(p.school) else ""
		)
		else "SPINNING THE WHEEL…"
	hofBadge.Visible = p ~= nil and p.legend == true
	hofBadge.Text = if p and p.nonCollege then "PRO" else "HOF"
	cardStroke.Color = if p and p.legend then GOLD else INK
	cardStroke.Thickness = if p and p.legend then 3 else 2.5
	for _, stat in STATS do
		local v = stats[stat.key] or 66
		statValues[stat.key].Text = tostring(v)
		local f = statFills[stat.key]
		f.BackgroundColor3 = statColor(v)
		TweenService:Create(f, TweenInfo.new(0.5, Enum.EasingStyle.Quad), { Size = UDim2.fromScale(v / 99, 1) }):Play()
	end
end
player:GetAttributeChangedSignal("HoopsPersona"):Connect(refreshCard)

--------------------------------------------------------------------------------
-- Bottom centre: moves strip, ability bar, item slot
--------------------------------------------------------------------------------

local dock = new("Frame", {
	Size = UDim2.fromOffset(470, 108),
	Position = UDim2.new(0.5, -235, 1, -116),
	BackgroundTransparency = 1,
	Parent = gui,
})

-- Moves strip: keycaps that change with possession.
local moves = new("Frame", {
	Size = UDim2.new(1, 120, 0, 30),
	Position = UDim2.fromOffset(-60, -28),
	BackgroundTransparency = 1,
	Parent = dock,
})
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	VerticalAlignment = Enum.VerticalAlignment.Center,
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	Parent = moves,
})

type MoveChip = { frame: Frame, text: TextLabel, base: string, cd: string?, withBall: boolean? }
local chips: { MoveChip } = {}
local function chip(key: string, text: string, withBall: boolean?, cd: string?): MoveChip
	local frame = new("Frame", {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		BackgroundTransparency = 1,
		Parent = moves,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 4),
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Parent = frame,
	})
	keycap(frame, key)
	local t = label({
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		Text = text,
		TextSize = 12,
		Font = BOLD,
		Parent = frame,
	})
	textStroke(t, 1.5)
	local c = { frame = frame, text = t, base = text, cd = cd, withBall = withBall }
	table.insert(chips, c)
	return c
end
chip("E", "SHOOT", true)
chip("Q", "PASS", true)
chip("1-3", "PASS TO", true)
chip("Z", "HESI", true, "Move")
chip("X", "STEP-BACK", true, "Move")
chip("C", "SPIN", true, "Move")
chip("LMB", "STEAL", false, "Steal")
chip("SPACE", "BLOCK", false, "Block")
chip("F", "GUARD", false)
chip("V", "SHOVE", nil, "Shove")
chip("R", "TACKLE", false, "Tackle")
chip("TAB", "STATS", nil)

-- Ability bar
local ability = panel({
	Size = UDim2.new(1, -80, 0, 40),
	Position = UDim2.fromOffset(0, 40),
	BackgroundColor3 = INK,
	Parent = dock,
})
local abilityStroke = ability:FindFirstChildOfClass("UIStroke") :: UIStroke
local abilityFill = new("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = ORANGE,
	BackgroundTransparency = 0.25,
	BorderSizePixel = 0,
	Parent = ability,
})
corner(abilityFill, 6)
local abilityGradient = new("UIGradient", {
	Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(170, 170, 170)),
	Parent = abilityFill,
})
keycap(ability, "G", UDim2.fromOffset(8, 7), 24)
local abilityName = label({
	Size = UDim2.new(1, -110, 1, 0),
	Position = UDim2.fromOffset(44, 0),
	Text = "SIGNATURE",
	TextSize = 18,
	Font = DISPLAY,
	TextXAlignment = Enum.TextXAlignment.Left,
	Parent = ability,
})
textStroke(abilityName, 1.5)
local abilityPct = label({
	Size = UDim2.fromOffset(60, 40),
	Position = UDim2.new(1, -68, 0, 0),
	Text = "0%",
	TextSize = 18,
	Font = DISPLAY,
	TextXAlignment = Enum.TextXAlignment.Right,
	Parent = ability,
})
textStroke(abilityPct, 1.5)

-- Item slot
local itemSlot = panel({
	Size = UDim2.fromOffset(70, 70),
	Position = UDim2.new(1, -70, 0, 10),
	BackgroundColor3 = INK,
	Parent = dock,
})
local itemStroke = itemSlot:FindFirstChildOfClass("UIStroke") :: UIStroke
local itemIcon = label({
	Size = UDim2.new(1, -8, 1, -22),
	Position = UDim2.fromOffset(4, 4),
	Text = "?",
	TextScaled = true,
	Font = DISPLAY,
	TextColor3 = Color3.fromRGB(70, 70, 82),
	Parent = itemSlot,
})
local itemName = label({
	Size = UDim2.new(1, -4, 0, 14),
	Position = UDim2.new(0, 2, 1, -18),
	Text = "NO ITEM",
	TextSize = 9,
	Font = BOLD,
	TextColor3 = MUTED,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Parent = itemSlot,
})
keycap(itemSlot, "T", UDim2.new(1, -16, 0, -10), 20)

local ITEM_GLYPH =
	{ Rocket = "»", Freeze = "❄", Banana = "◗", Magnet = "U", Bubble = "◯", Thunder = "ϟ", Giant = "▲" }

local function refreshItem()
	local id = player:GetAttribute("HoopsItem")
	local item = id and Items.BY_ID[id]
	if item then
		itemIcon.Text = ITEM_GLYPH[item.id] or "!"
		itemIcon.TextColor3 = item.color
		itemName.Text = string.upper(item.name)
		itemName.TextColor3 = WHITE
		itemStroke.Color = item.color
		itemStroke.Thickness = 2
	else
		itemIcon.Text = "?"
		itemIcon.TextColor3 = Color3.fromRGB(70, 70, 82)
		itemName.Text = "GRAB A ? BOX"
		itemName.TextColor3 = MUTED
		itemStroke.Color = LINE
		itemStroke.Thickness = 1
	end
end
player:GetAttributeChangedSignal("HoopsItem"):Connect(refreshItem)

--------------------------------------------------------------------------------
-- Join wheel
--------------------------------------------------------------------------------

local wheelGui: ScreenGui
local results: Frame
local bumpWheel: () -> ()
do
	wheelGui = new("ScreenGui", {
		Name = "HoopsWheel",
		ResetOnSpawn = false,
		DisplayOrder = 40,
		Enabled = false,
		IgnoreGuiInset = true,
		Parent = playerGui,
	})
	local wheelShade = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		Active = true, -- clicks here don't shoot
		Parent = wheelGui,
	})
	-- The shade covers the screen; the stage holds the wheel and scales on small screens.
	local wheelStage = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Parent = wheelShade,
	})
	local wheelTitle = label({
		Size = UDim2.new(1, 0, 0, 50),
		Position = UDim2.new(0, 0, 0.5, -270),
		Text = "WHO ARE YOU TONIGHT?",
		TextSize = 44,
		Font = DISPLAY,
		Parent = wheelStage,
	})
	textStroke(wheelTitle, 3)
	local wheelOdds = label({
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.new(0, 0, 0.5, -222),
		Text = "",
		TextSize = 13,
		Font = BOLD,
		TextColor3 = GOLD,
		Parent = wheelStage,
	})
	textStroke(wheelOdds, 1.5)

	-- Everything on the wheel screen shrinks together on short screens.
	local wheelScale = new("UIScale", { Parent = wheelStage })
	local function fitWheel()
		local view = camera.ViewportSize
		wheelScale.Scale = math.clamp(math.min(view.Y / 760, view.X / 640), 0.5, 1)
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitWheel)
	fitWheel()

	local WHEEL_SIZE = 380
	local wheelHolder = new("Frame", {
		Size = UDim2.fromOffset(WHEEL_SIZE, WHEEL_SIZE),
		Position = UDim2.new(0.5, 0, 0.5, -10),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Parent = wheelStage,
	})
	local wheel = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(28, 22, 18),
		Parent = wheelHolder,
	})
	new("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = wheel })
	outline(wheel, 6, ORANGE)
	local hub = new("Frame", {
		Size = UDim2.fromOffset(64, 64),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = ORANGE,
		ZIndex = 5,
		Parent = wheelHolder,
	})
	new("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = hub })
	outline(hub, 3, INK)
	label({
		Size = UDim2.fromScale(1, 1),
		Text = "SPIN",
		TextSize = 16,
		Font = DISPLAY,
		TextColor3 = INK,
		ZIndex = 6,
		Parent = hub,
	})
	-- Pointer at the top
	local pointer = label({
		Size = UDim2.fromOffset(40, 40),
		Position = UDim2.new(0.5, -20, 0, -30),
		Text = "▼",
		TextSize = 40,
		Font = HEAVY,
		TextColor3 = WHITE,
		ZIndex = 6,
		Parent = wheelHolder,
	})
	textStroke(pointer, 3)

	-- Result card under the wheel
	local result = panel({
		Size = UDim2.fromOffset(420, 120),
		Position = UDim2.new(0.5, -210, 0.5, 200),
		BackgroundColor3 = INK,
		Visible = false,
		Parent = wheelStage,
	})
	local resultStroke = result:FindFirstChildOfClass("UIStroke") :: UIStroke
	local resultName = label({
		Size = UDim2.new(1, -20, 0, 34),
		Position = UDim2.fromOffset(10, 6),
		Text = "",
		TextSize = 32,
		Font = DISPLAY,
		Parent = result,
	})
	textStroke(resultName, 2)
	local resultSub = label({
		Size = UDim2.new(1, -20, 0, 16),
		Position = UDim2.fromOffset(10, 40),
		Text = "",
		TextSize = 12,
		Font = BOLD,
		TextColor3 = MUTED,
		Parent = result,
	})
	local resultAbility = label({
		Size = UDim2.new(1, -20, 0, 18),
		Position = UDim2.fromOffset(10, 60),
		Text = "",
		TextSize = 14,
		Font = HEAVY,
		TextColor3 = ORANGE,
		Parent = result,
	})
	local resultBlurb = label({
		Size = UDim2.new(1, -20, 0, 32),
		Position = UDim2.fromOffset(10, 80),
		Text = "",
		TextSize = 12,
		Font = BODY,
		TextWrapped = true,
		TextColor3 = MUTED,
		Parent = result,
	})

	local wheelSpinning = false
	local wheelToken = 0

	local function clearWheel()
		for _, child in wheel:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	end

	local function buildWheel(slots: { any })
		clearWheel()
		local n = #slots
		local step = 360 / n
		local r = WHEEL_SIZE / 2
		for i, slot in slots do
			local angle = (i - 1) * step
			local rad = math.rad(angle)
			-- Divider between slices
			local dRad = math.rad(angle + step / 2)
			new("Frame", {
				Size = UDim2.fromOffset(3, r - 34),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, math.sin(dRad) * (r + 34) / 2, 0.5, -math.cos(dRad) * (r + 34) / 2),
				Rotation = angle + step / 2,
				BackgroundColor3 = Color3.fromRGB(70, 55, 45),
				BorderSizePixel = 0,
				Parent = wheel,
			})
			-- Slice card, text reading across the slice
			local dist = r * 0.62
			local tile = new("Frame", {
				Size = UDim2.fromOffset(110, 58),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, math.sin(rad) * dist, 0.5, -math.cos(rad) * dist),
				Rotation = angle,
				BackgroundColor3 = if slot.hof
					then GOLD
					elseif i % 2 == 0 then Color3.fromRGB(44, 36, 30)
					else Color3.fromRGB(58, 46, 36),
				BorderSizePixel = 0,
				Parent = wheel,
			})
			corner(tile, 6)
			if slot.hof then
				outline(tile, 2, WHITE)
			end
			local textColor = if slot.hof then INK else WHITE
			label({
				Size = UDim2.new(1, -6, 0, 14),
				Position = UDim2.fromOffset(3, 4),
				Text = if slot.hof
					then "HALL OF FAME"
					else string.format("%s · %d", slot.position or "?", slot.overall or 0),
				TextSize = 10,
				Font = HEAVY,
				TextColor3 = if slot.hof then Color3.fromRGB(90, 50, 0) else ORANGE,
				Parent = tile,
			})
			label({
				Size = UDim2.new(1, -6, 0, 34),
				Position = UDim2.fromOffset(3, 19),
				Text = string.upper(slot.name or "?"),
				TextScaled = true,
				TextWrapped = true,
				Font = HEAVY,
				TextColor3 = textColor,
				Parent = tile,
			})
		end
	end

	local function showResult(slot: any)
		local ab = Abilities.forPersona(slot.position, slot.hof)
		resultName.Text = string.upper(slot.name or "?")
		resultName.TextColor3 = if slot.hof then GOLD else WHITE
		resultSub.Text = string.format(
			"%s · %d OVR%s",
			slot.position or "?",
			slot.overall or 0,
			if slot.school then " · " .. string.upper(slot.school) else ""
		)
		resultAbility.Text = if slot.hof
			then "HALL OF FAME · ADDED TO YOUR COLLECTION"
			else "SIGNATURE: " .. string.upper(ab.name) .. "  [G]"
		resultAbility.TextColor3 = if slot.hof then GOLD else ORANGE
		resultBlurb.Text = if slot.hof
			then Abilities.legendName(slot.name) .. " [G]: " .. ab.blurb .. " for " .. Config.LEGEND_TIME .. "s."
			else ab.blurb .. "."
		resultStroke.Color = if slot.hof then GOLD else ORANGE
		resultStroke.Thickness = 2
		result.Visible = true
		result.Size = UDim2.fromOffset(380, 100)
		TweenService:Create(result, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(420, 120) })
			:Play()
	end

	local function spinWheel(slots: { any }, winner: number, spinTime: number, info: any?)
		wheelToken += 1
		local token = wheelToken
		wheelSpinning = true
		buildWheel(slots)
		result.Visible = false
		local hofCount = 0
		for _, slot in slots do
			if slot.hof then
				hofCount += 1
			end
		end
		wheelOdds.Text = if hofCount > 0
			then string.format(
				"%d HALL OF FAME SLICE%s ON THE WHEEL · %.1f%% EACH",
				hofCount,
				if hofCount > 1 then "S" else "",
				Config.WHEEL_HOF_CHANCE * 100
			)
			else "NO HALL OF FAMERS THIS SPIN"
		local lucky = info and info.lucky
		wheelTitle.Text = if lucky then "LUCKY SPIN!" else "WHO ARE YOU TONIGHT?"
		wheelTitle.TextColor3 = if lucky then GOLD else WHITE
		if not lucky and info and info.untilLucky then
			wheelOdds.Text ..= string.format("  ·  LUCKY SPIN IN %d", info.untilLucky)
		end
		wheelGui.Enabled = true
		wheel.Rotation = 0

		local step = 360 / #slots
		local jitter = (math.random() - 0.5) * step * 0.6
		local target = -(360 * 6 + (winner - 1) * step) + jitter
		local tween =
			TweenService:Create(wheel, TweenInfo.new(spinTime, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
				Rotation = target,
			})
		tween:Play()
		-- Click each time a divider passes the pointer.
		local lastSlice = 0
		local conn = RunService.RenderStepped:Connect(function()
			local slice = math.floor((-wheel.Rotation + step / 2) / step)
			if slice ~= lastSlice then
				lastSlice = slice
				tickSound()
				pointer.Rotation = 18
				TweenService:Create(pointer, TweenInfo.new(0.12), { Rotation = 0 }):Play()
			end
		end)
		task.delay(spinTime, function()
			conn:Disconnect()
			if token ~= wheelToken then
				return
			end
			wheelSpinning = false
			local slot = slots[winner]
			showResult(slot)
			pingSound(if slot.hof then 1.5 else 1)
			if slot.hof then
				sfx("fire", 0.9)
				sfx("coin", 1.1)
				for _ = 1, 3 do
					TweenService:Create(wheel, TweenInfo.new(0.1), { Size = UDim2.fromScale(1.04, 1.04) }):Play()
					task.wait(0.12)
					TweenService:Create(wheel, TweenInfo.new(0.1), { Size = UDim2.fromScale(1, 1) }):Play()
					task.wait(0.12)
				end
			end
			task.wait(if slot.hof then 4 else 2.6)
			if token == wheelToken then
				wheelGui.Enabled = false
			end
		end)
	end

	Remotes.Wheel.OnClientEvent:Connect(function(slots: { any }, winner: number, spinTime: number, info: any?)
		if onCourt() and typeof(slots) == "table" and slots[winner] then
			spinWheel(slots, winner, spinTime, info)
		end
	end)

	-- Click to skip the result card.
	wheelShade.InputBegan:Connect(function(input)
		if
			not wheelSpinning
			and (
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			)
		then
			wheelToken += 1
			wheelGui.Enabled = false
		end
	end)

	--------------------------------------------------------------------------------
	-- Results screen
	--------------------------------------------------------------------------------

	results = panel({
		Size = UDim2.fromOffset(520, 380),
		Position = UDim2.new(0.5, -260, 0.5, -175),
		BackgroundColor3 = INK,
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	})
	local resultsTitle = label({
		Size = UDim2.new(1, 0, 0, 44),
		Position = UDim2.fromOffset(0, 8),
		Text = "",
		TextSize = 40,
		Font = DISPLAY,
		ZIndex = 11,
		Parent = results,
	})
	textStroke(resultsTitle, 2)
	local resultsMvp = label({
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.fromOffset(0, 52),
		Text = "",
		TextSize = 13,
		Font = HEAVY,
		TextColor3 = GOLD,
		ZIndex = 11,
		Parent = results,
	})
	local resultsList = new("Frame", {
		Size = UDim2.new(1, -24, 0, 196),
		Position = UDim2.fromOffset(12, 78),
		BackgroundTransparency = 1,
		ZIndex = 11,
		Parent = results,
	})
	new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = resultsList })
	local resultsFx = label({
		Size = UDim2.new(1, -20, 0, 26),
		Position = UDim2.new(0, 10, 1, -76),
		Text = "",
		TextSize = 20,
		Font = DISPLAY,
		ZIndex = 11,
		Parent = results,
	})
	textStroke(resultsFx, 1.5)
	local resultsCash = label({
		Size = UDim2.new(1, 0, 0, 30),
		Position = UDim2.new(0, 0, 1, -44),
		Text = "",
		TextSize = 22,
		Font = DISPLAY,
		TextColor3 = Color3.fromRGB(110, 235, 130),
		ZIndex = 11,
		Parent = results,
	})
	textStroke(resultsCash, 1.5)

	local function resultRow(order: number, cols: { string }, color: Color3, bold: boolean?)
		local row = new("Frame", {
			Size = UDim2.new(1, 0, 0, 20),
			BackgroundTransparency = if order % 2 == 0 then 1 else 0.85,
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
			LayoutOrder = order,
			ZIndex = 11,
			Parent = resultsList,
		})
		local widths = { 0.3, 0.3, 0.1, 0.1, 0.1, 0.1 }
		local x = 0
		for i, text in cols do
			label({
				Size = UDim2.new(widths[i], -6, 1, 0),
				Position = UDim2.new(x, 6, 0, 0),
				Text = text,
				TextSize = 12,
				Font = if bold then HEAVY else BOLD,
				TextColor3 = if i == 1 then color else (if bold then MUTED else WHITE),
				TextXAlignment = if i <= 2 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right,
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 12,
				Parent = row,
			})
			x += widths[i]
		end
	end

	local function fmtCash(n: number): string
		local s = tostring(math.floor(n))
		repeat
			local k
			s, k = string.gsub(s, "^(-?%d+)(%d%d%d)", "%1,%2")
		until k == 0
		return "$" .. s
	end

	local resultsToken = 0
	Remotes.Results.OnClientEvent:Connect(function(summary: any)
		if not onCourt() or typeof(summary) ~= "table" then
			return
		end
		resultsToken += 1
		local token = resultsToken
		for _, child in resultsList:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		local winner = summary.winner
		resultsTitle.Text = if winner
			then string.format("%s WINS  %d–%d", string.upper(winner), summary.red or 0, summary.blue or 0)
			else string.format("DRAW  %d–%d", summary.red or 0, summary.blue or 0)
		resultsTitle.TextColor3 = if winner and Config.TEAMS[winner] then Config.TEAMS[winner].color else WHITE
		resultsMvp.Text = (if summary.mvp then "MVP: " .. string.upper(summary.mvp) else "")
			.. (if summary.stays then string.format("  ·  YOU STAY ON (x%d)", summary.streak or 1) else "")
		resultRow(0, { "BALLER", "PLAYING AS", "PTS", "AST", "STL", "BLK" }, MUTED, true)
		for i, line in summary.lines or {} do
			if i > 8 then
				break
			end
			local color = if line.team and Config.TEAMS[line.team] then Config.TEAMS[line.team].color else WHITE
			local name = line.name .. (if line.userId == player.UserId then " (YOU)" else "")
			resultRow(i, {
				name,
				(if line.hof then "★ " else "") .. (line.card or ""),
				tostring(line.pts or 0),
				tostring(line.ast or 0),
				tostring(line.stl or 0),
				tostring(line.blk or 0),
			}, color)
		end
		resultsCash.Text = if summary.cash then "+" .. fmtCash(summary.cash) .. " TO YOUR COLLEGE HOOPS WALLET" else ""
		resultsFx.Text = ""
		local drop = summary.fx
		if typeof(drop) == "table" and ScoreFx.RARITIES[drop.rarity] then
			local rarity = ScoreFx.RARITIES[drop.rarity]
			task.delay(1.8, function()
				if token ~= resultsToken then
					return
				end
				resultsFx.Text = "NEW SCORE EFFECT: "
					.. string.upper(drop.rarity)
					.. " "
					.. string.upper(drop.name or "")
				resultsFx.TextColor3 = rarity.color
				for i, clip in RARITY_SFX[drop.rarity] or {} do
					task.delay((i - 1) * 0.12, function()
						sfx(clip[1], clip[2])
					end)
				end
			end)
		end
		results.Visible = true
		sfx("buzzer")
		if summary.cash then
			task.delay(1.1, function()
				sfx("coin")
			end)
		end
		task.delay(Config.END_TIME - 0.5, function()
			if token == resultsToken then
				results.Visible = false
			end
		end)
	end)

	bumpWheel = function()
		wheelToken += 1
	end
end

--------------------------------------------------------------------------------
-- Announcements & effects
--------------------------------------------------------------------------------

local announceToken = 0
local function announce(text: string, color: Color3?, small: boolean?)
	announceToken += 1
	local token = announceToken
	announceLabel.Text = text
	announceLabel.TextColor3 = color or WHITE
	announceSize.MaxTextSize = if small then 38 else 66
	announceLabel.TextTransparency = 0
	announceStroke.Transparency = 0
	announceLabel.Position = UDim2.new(0.05, 0, 0.19, 0)
	announceLabel.Rotation = -2
	TweenService:Create(announceLabel, TweenInfo.new(0.25, Enum.EasingStyle.Back), {
		Position = UDim2.new(0.05, 0, 0.21, 0),
		Rotation = 0,
	}):Play()
	task.delay(2.2, function()
		if token ~= announceToken then
			return
		end
		local info = TweenInfo.new(0.5)
		TweenService:Create(announceLabel, info, { TextTransparency = 1 }):Play()
		TweenService:Create(announceStroke, info, { Transparency = 1 }):Play()
	end)
end

local function pop(text: string, color: Color3)
	popLabel.Text = text
	popLabel.TextColor3 = color
	popLabel.TextTransparency = 0
	popStroke.Transparency = 0
	local info = TweenInfo.new(1.2)
	TweenService:Create(popLabel, info, { TextTransparency = 1 }):Play()
	TweenService:Create(popStroke, info, { Transparency = 1 }):Play()
end

local shakeUntil, shakePower = 0, 0
local function shake(power: number, duration: number)
	shakePower = math.max(shakePower, power)
	shakeUntil = math.max(shakeUntil, os.clock() + duration)
end

local function burst(pos: Vector3, color: Color3, count: number, speed: number)
	local p = new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Size = Vector3.one,
		Position = pos,
		Parent = workspace,
	})
	local e = new("ParticleEmitter", {
		Color = ColorSequence.new(color),
		LightEmission = 0.6,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) }),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Lifetime = NumberRange.new(0.4, 0.9),
		Drag = 3,
		Rate = 0,
		Parent = p,
	})
	e:Emit(count)
	Debris:AddItem(p, 1.5)
end

-- A flat expanding ring on the floor (thunder, quake, slams).
local function ring(pos: Vector3, color: Color3, radius: number)
	local here = Courts.at(pos) or myCourt()
	local floorY = Courts.floorY(here) + 0.1
	local r = new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.2,
		Size = Vector3.new(0.2, 2, 2),
		CFrame = CFrame.new(Vector3.new(pos.X, floorY, pos.Z)) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = workspace,
	})
	TweenService:Create(r, TweenInfo.new(0.45, Enum.EasingStyle.Quad), {
		Size = Vector3.new(0.2, radius * 2, radius * 2),
		Transparency = 1,
	}):Play()
	Debris:AddItem(r, 0.6)
end

-- A beam from a to b for a moment (freeze ray, magnet).
local function zap(a: Vector3, b: Vector3, color: Color3)
	local d = (b - a).Magnitude
	local beam = new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Material = Enum.Material.Neon,
		Color = color,
		Size = Vector3.new(0.4, 0.4, d),
		CFrame = CFrame.lookAt(a:Lerp(b, 0.5), b),
		Parent = workspace,
	})
	TweenService:Create(beam, TweenInfo.new(0.35), { Transparency = 1, Size = Vector3.new(0.05, 0.05, d) }):Play()
	Debris:AddItem(beam, 0.4)
end

local function nearMe(pos: Vector3, range: number): boolean
	local _, root = parts()
	return root ~= nil and (root.Position - pos).Magnitude < range
end

Remotes.Announce.OnClientEvent:Connect(function(text: string, color: Color3?, small: boolean?)
	if onCourt() then
		announce(text, color, small)
	end
end)

Remotes.Feed.OnClientEvent:Connect(function(text: string, color: Color3?)
	if onCourt() then
		pushFeed(text, color)
	end
end)

do
	local SHOT_POP = {
		layup = "LAYUP",
		reverse = "REVERSE LAYUP",
		stepback = "STEP-BACK",
		pullup = "PULL-UP",
		fadeaway = "FADEAWAY",
	}

	-- Sound for each server effect: { clip, pitch }. Played at the effect's spot.
	local EFFECT_SFX: { [string]: { any } } = {
		score = { "swish", 1 },
		slam = { "slam", 1 },
		steal = { "pop", 1.3 },
		stealMiss = { "whoosh", 1.5 },
		block = { "impact", 0.8 },
		inbound = { "buzzer", 1.6 },
		check = { "click", 0.7 },
		cleared = { "bright", 1.2 },
		shove = { "hit", 1.1 },
		tackle = { "whoosh", 0.8 },
		tackleHit = { "impact", 1 },
		fumble = { "hit", 1.4 },
		blocked = { "impact", 1.3 },
		ankles = { "whoosh", 0.7 },
		boxOpen = { "pop", 1 },
		freeze = { "ice", 1 },
		freezeMiss = { "ice", 1.4 },
		magnet = { "zap", 0.6 },
		thunder = { "thunder", 1 },
		giant = { "slam", 0.6 },
		slip = { "whoosh", 1.6 },
	}
	local ITEM_SFX: { [string]: { any } } = {
		Rocket = { "rocket", 1 },
		Bubble = { "pop", 0.8 },
		Banana = { "pop", 0.6 },
	}

	-- Score effect banner: "LEGENDARY · INFERNO" slides in for the scorer's cosmetic.
	local fxBanner = label({
		Size = UDim2.fromOffset(420, 34),
		Position = UDim2.new(0.5, -210, 0.21, 74),
		Text = "",
		TextSize = 26,
		Font = DISPLAY,
		TextTransparency = 1,
		Parent = gui,
	})
	local fxBannerStroke = textStroke(fxBanner, 2.5)
	fxBannerStroke.Transparency = 1
	local fxBannerToken = 0
	local function showFxBanner(text: string, color: Color3)
		fxBannerToken += 1
		local token = fxBannerToken
		fxBanner.Text = text
		fxBanner.TextColor3 = color
		fxBanner.TextTransparency = 0
		fxBannerStroke.Transparency = 0
		fxBanner.Size = UDim2.fromOffset(500, 44)
		TweenService:Create(fxBanner, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(420, 34) })
			:Play()
		task.delay(1.8, function()
			if token == fxBannerToken then
				TweenService:Create(fxBanner, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
				TweenService:Create(fxBannerStroke, TweenInfo.new(0.4), { Transparency = 1 }):Play()
			end
		end)
	end

	-- Effects play for everyone on the court and for spectators close enough to see.
	local function canSee(pos: Vector3?): boolean
		if onCourt() then
			return true
		end
		return pos ~= nil and (camera.CFrame.Position - pos).Magnitude < 220
	end

	Remotes.Effect.OnClientEvent:Connect(function(kind: string, pos: Vector3, extra: any, who: Model?)
		if not canSee(if typeof(pos) == "Vector3" then pos else nil) then
			return
		end
		if kind == "pose" then
			if typeof(who) == "Instance" and typeof(extra) == "string" and Poses.has(extra) then
				Poses.play(who, extra)
			end
			return
		end
		local at = if typeof(pos) == "Vector3" then pos else nil
		local clip = EFFECT_SFX[kind]
		if kind == "ability" then
			clip = if extra == "Legend" or extra == "Quake" then { "thunder", 1 } else { "zap", 1 }
		elseif kind == "useItem" then
			clip = ITEM_SFX[extra]
		elseif kind == "release" and extra == "PERFECT RELEASE" then
			clip = { "bright", 1.5 }
			at = nil
		end
		if clip then
			sfx(clip[1], clip[2], at)
		end
		if kind == "score" then
			local info = if typeof(extra) == "table" then extra else { team = extra }
			local color = Config.TEAMS[info.team] and Config.TEAMS[info.team].color or WHITE
			local here = Courts.at(pos) or myCourt()
			ScoreFxPlayer.play(info.fx, pos, color, Courts.floorY(here), who)
			local fx = ScoreFx.get(info.fx)
			if fx then
				local rarity = ScoreFx.RARITIES[fx.rarity]
				for i, clip in RARITY_SFX[fx.rarity] or {} do
					task.delay((i - 1) * 0.12, function()
						sfx(clip[1], clip[2], pos)
					end)
				end
				if onCourt() then
					showFxBanner(string.upper(fx.rarity) .. " · " .. string.upper(fx.name), rarity.color)
				end
				if rarity.rank >= 4 and nearMe(pos, 60) then
					shake(0.8, 0.5)
				end
			end
			if nearMe(pos, 30) then
				shake(0.4, 0.4)
			end
		elseif kind == "slam" then
			burst(pos, Color3.fromRGB(255, 150, 40), 60, 35)
			ring(pos, Color3.fromRGB(255, 150, 40), Config.DUNK_SHOCKWAVE)
			if nearMe(pos, 30) then
				shake(1.2, 0.5)
			end
		elseif kind == "shove" then
			burst(pos, WHITE, 12, 12)
		elseif kind == "tackleHit" then
			burst(pos, Color3.fromRGB(255, 200, 80), 25, 20)
			if nearMe(pos, 20) then
				shake(0.6, 0.3)
			end
		elseif kind == "fumble" then
			burst(pos, Color3.fromRGB(255, 120, 40), 15, 10)
		elseif kind == "tipoff" then
			burst(pos, WHITE, 20, 10)
		elseif kind == "release" then
			local color = if extra == "PERFECT RELEASE"
				then Color3.fromRGB(80, 255, 120)
				elseif extra == "GOOD" then GOLD
				else Color3.fromRGB(255, 90, 90)
			pop(extra, color)
		elseif kind == "shotType" then
			if SHOT_POP[extra] and nearMe(pos, 8) then
				task.delay(0.35, function()
					pop(SHOT_POP[extra], WHITE)
				end)
			end
		elseif kind == "blocked" then
			burst(pos, Color3.fromRGB(180, 160, 255), 14, 14)
		elseif kind == "abilityReady" then
			pingSound(1.4)
			pop(string.upper(tostring(extra)) .. " READY · PRESS G", GOLD)
		elseif kind == "ability" then
			local color = if extra == "Legend" then GOLD else ORANGE
			burst(pos, color, 70, 30)
			ring(pos, color, if extra == "Quake" then 20 elseif extra == "Ankles" then 15 else 8)
			if (extra == "Quake" or extra == "Legend") and nearMe(pos, 30) then
				shake(1.3, 0.6)
			end
		elseif kind == "move" then
			burst(pos, Color3.fromRGB(200, 230, 255), 10, 10)
			if nearMe(pos, 4) then
				swoosh()
			end
		elseif kind == "ankles" then
			burst(pos, Color3.fromRGB(120, 220, 255), 30, 16)
			if nearMe(pos, 30) then
				shake(0.5, 0.3)
			end
		elseif kind == "boxSpawn" then
			burst(pos, GOLD, 20, 8)
		elseif kind == "boxOpen" then
			local item = Items.BY_ID[extra]
			burst(pos, if item then item.color else GOLD, 35, 18)
		elseif kind == "gotItem" then
			local item = Items.BY_ID[extra]
			if item then
				pingSound(1.1)
				pop(string.upper(item.name) .. " · PRESS T", item.color)
				pushFeed("You got " .. item.name .. ": " .. item.blurb, item.color)
			end
		elseif kind == "useItem" then
			local item = Items.BY_ID[extra]
			burst(pos, if item then item.color else WHITE, 25, 14)
		elseif kind == "freeze" then
			zap(extra, pos, Color3.fromRGB(150, 230, 255))
			burst(pos, Color3.fromRGB(200, 240, 255), 40, 12)
		elseif kind == "freezeMiss" then
			burst(pos, Color3.fromRGB(200, 240, 255), 15, 8)
		elseif kind == "magnet" then
			zap(pos, extra, Color3.fromRGB(230, 60, 90))
		elseif kind == "thunder" then
			ring(pos, Color3.fromRGB(255, 255, 140), 17)
			burst(pos, Color3.fromRGB(255, 255, 160), 60, 35)
			if nearMe(pos, 30) then
				shake(1.1, 0.4)
			end
		elseif kind == "giant" then
			burst(pos, Color3.fromRGB(80, 230, 120), 50, 20)
			if nearMe(pos, 25) then
				shake(0.8, 0.4)
			end
		elseif kind == "slip" then
			burst(pos, Color3.fromRGB(255, 225, 60), 20, 12)
		elseif kind == "steal" then
			burst(pos, Color3.fromRGB(120, 200, 255), 30, 16)
			if who == character() then
				pop("STOLEN!", Color3.fromRGB(120, 200, 255))
			end
		elseif kind == "stealMiss" then
			if who == character() then
				pop("REACH!", Color3.fromRGB(255, 120, 120))
			end
		elseif kind == "block" then
			burst(pos + Vector3.new(0, 4, 0), Color3.fromRGB(190, 120, 255), 45, 24)
			ring(pos, Color3.fromRGB(190, 120, 255), 9)
			if nearMe(pos, 25) then
				shake(0.7, 0.3)
			end
			if who == character() then
				pop("BLOCKED!", Color3.fromRGB(190, 120, 255))
			end
		elseif kind == "blockMiss" then
			if who == character() then
				pop("MISTIMED", MUTED)
			end
		elseif kind == "inbound" then
			ring(pos, Config.TEAMS[extra] and Config.TEAMS[extra].color or WHITE, 6)
			if who == character() then
				pop("INBOUND · PASS IT IN", GOLD)
			end
		elseif kind == "check" then
			ring(pos, Config.TEAMS[extra] and Config.TEAMS[extra].color or WHITE, 5)
			if who == character() then
				pop("CHECK BALL", GOLD)
			end
		elseif kind == "padTaken" then
			-- Off-court, so the HUD is hidden: use a Roblox notification.
			pcall(function()
				game:GetService("StarterGui"):SetCore("SendNotification", {
					Title = "Pad taken",
					Text = (if typeof(extra) == "string"
						then extra .. " is on that pad."
						else "Someone is on that pad.") .. " Pick another one.",
					Duration = 2,
				})
			end)
			sfx("click", 0.6)
		elseif kind == "cleared" then
			ring(pos, Color3.fromRGB(90, 230, 150), 5)
			if who == character() then
				pop("CLEARED", Color3.fromRGB(90, 230, 150))
			end
		end
	end)

	-- Held poses (guard stance, inbounding) for everyone I can see.
	task.spawn(function()
		while true do
			task.wait(0.15)
			local list = {}
			for _, p in Players:GetPlayers() do
				if p.Character and p:GetAttribute("HoopsTeam") then
					table.insert(list, p.Character)
				end
			end
			local bots = workspace:FindFirstChild("IllegalHoopsBots")
			if bots then
				for _, m in bots:GetChildren() do
					if m:IsA("Model") then
						table.insert(list, m)
					end
				end
			end
			for _, m in list do
				local root = m:FindFirstChild("HumanoidRootPart") :: BasePart?
				if root and (camera.CFrame.Position - root.Position).Magnitude < 200 then
					local want = if m:GetAttribute("Inbounding")
						then "inbound"
						elseif m:GetAttribute("Guarding") then "guard"
						else nil
					Poses.hold(m, want)
				end
			end
		end
	end)
end

--------------------------------------------------------------------------------
-- Server-driven motion of my own character
--------------------------------------------------------------------------------

local charging = false
local chargeStart = 0

Remotes.Knockback.OnClientEvent:Connect(function(velocity: Vector3, stun: number)
	local char = character()
	if char then
		charging = false
		Motion.knockback(char, velocity, stun)
		shake(1, 0.35)
	end
end)

Remotes.Dunk.OnClientEvent:Connect(function(rim: Vector3, travel: number, hang: number)
	local char = character()
	if char then
		charging = false
		Motion.dunk(char, rim, travel, hang)
	end
end)

Remotes.Burst.OnClientEvent:Connect(function(velocity: Vector3, time: number, turns: number)
	local char = character()
	if char then
		Motion.burst(char, velocity, time, turns)
	end
end)

--------------------------------------------------------------------------------
-- Controls
--------------------------------------------------------------------------------

local onStats: (string, Enum.UserInputState, any) -> any
-- The TAB chip is clickable too (mouse players, and anyone who doesn't know Tab).
for _, c in chips do
	if c.base == "STATS" then
		local hit = Instance.new("TextButton")
		hit:SetAttribute("NoButtonDepth", true)
		hit.Size = UDim2.new(1, 44, 1, 8)
		hit.Position = UDim2.fromOffset(-40, -4)
		hit.BackgroundTransparency = 1
		hit.Text = ""
		hit.ZIndex = c.text.ZIndex + 1
		hit.Parent = c.text
		hit.Activated:Connect(function()
			if onStats then
				onStats("HoopsStats", Enum.UserInputState.Begin, nil)
			end
		end)
	end
end
local cooldownUntil = { Shove = 0, Tackle = 0, Move = 0, Steal = 0, Block = 0 }
local stamina = 100
local sprintHeld = false
local guarding = false

-- Defense without the ball: reach for a steal, or jump to block. Blocks are
-- all timing: press as the shooter goes up (the window is short).
local function defend(kind: string)
	if stunned() or os.clock() < cooldownUntil[kind] then
		return
	end
	local me = character()
	if me and me:GetAttribute("Inbounding") then
		return
	end
	cooldownUntil[kind] = os.clock() + (if kind == "Steal" then Config.STEAL_COOLDOWN else Config.BLOCK_COOLDOWN)
	if kind == "Block" then
		local hum = parts()
		if hum then
			hum.Jump = true
		end
	end
	Remotes.Action:FireServer(kind)
end

local function setGuard(on: boolean)
	if guarding == on then
		return
	end
	guarding = on
	Remotes.Action:FireServer("Guard", on)
end

local BLOCK_KEYS = {
	[Enum.KeyCode.ButtonR2] = true,
}

local function releaseShot()
	if not charging then
		return
	end
	charging = false
	meter.Visible = false
	local charge = (os.clock() - chargeStart) / Config.SHOT_FILL_TIME
	-- Rise into the shot.
	local hum = parts()
	if hum then
		hum.Jump = true
	end
	Remotes.Action:FireServer("Shoot", charge)
end

local function onShoot(actionName: string, inputState: Enum.UserInputState, input: InputObject?)
	if inputState == Enum.UserInputState.Begin then
		if not hasBall() then
			-- No ball: LMB / E steal, R2 blocks (Space blocks too; touch: the button decides).
			local key = input and input.KeyCode
			if actionName == "HoopsBlock" or (key and BLOCK_KEYS[key]) then
				defend("Block")
			else
				defend("Steal")
			end
			return Enum.ContextActionResult.Sink
		end
		if stunned() then
			return Enum.ContextActionResult.Pass
		end
		local dist = distToMyHoop()
		if dist and dist <= dunkRange() then
			-- Close enough: dunk on tap.
			Remotes.Action:FireServer("Shoot", Config.SWEET_SPOT)
			return Enum.ContextActionResult.Sink
		end
		charging = true
		chargeStart = os.clock()
		meter.Visible = true
		return Enum.ContextActionResult.Sink
	elseif inputState == Enum.UserInputState.End then
		if charging then
			releaseShot()
			return Enum.ContextActionResult.Sink
		end
	end
	return Enum.ContextActionResult.Pass
end

local function onPass(_, inputState: Enum.UserInputState)
	-- No ball: hold to get in guard stance.
	if not hasBall() then
		if inputState == Enum.UserInputState.Begin then
			setGuard(true)
		elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
			setGuard(false)
		end
		return Enum.ContextActionResult.Pass
	end
	if inputState == Enum.UserInputState.Begin and hasBall() and not stunned() then
		charging = false
		meter.Visible = false
		local look = camera.CFrame.LookVector * FLAT
		Remotes.Action:FireServer("Pass", if look.Magnitude > 0.01 then look.Unit else flatLook())
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onShove(_, inputState: Enum.UserInputState)
	if inputState ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if stunned() or os.clock() < cooldownUntil.Shove then
		return Enum.ContextActionResult.Sink
	end
	cooldownUntil.Shove = os.clock() + Config.SHOVE_COOLDOWN
	Remotes.Action:FireServer("Shove")
	return Enum.ContextActionResult.Sink
end

local function onTackle(_, inputState: Enum.UserInputState)
	if inputState ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if stunned() or hasBall() or os.clock() < cooldownUntil.Tackle then
		return Enum.ContextActionResult.Sink
	end
	local char = character()
	if not char then
		return Enum.ContextActionResult.Sink
	end
	cooldownUntil.Tackle = os.clock() + Config.TACKLE_COOLDOWN
	local dir = flatLook()
	Motion.dive(char, dir, Config.TACKLE_SELF_STUN)
	Remotes.Action:FireServer("Tackle", dir)
	return Enum.ContextActionResult.Sink
end

-- Space: jump to block when you don't have the ball (a normal jump when you do).
local function onBlock(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin and not hasBall() and not stunned() then
		defend("Block")
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

-- F: hold for guard stance.
local function onGuard(_, inputState: Enum.UserInputState)
	if hasBall() then
		setGuard(false)
		return Enum.ContextActionResult.Pass
	end
	if inputState == Enum.UserInputState.Begin then
		setGuard(true)
	elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
		setGuard(false)
	end
	return Enum.ContextActionResult.Sink
end

-- 1 / 2 / 3: pass straight to that teammate (numbers float over their heads).
local teammateOrder: () -> { Model }
local onPassTo: (string, Enum.UserInputState, InputObject?) -> any
do
	local PASS_KEYS = {
		[Enum.KeyCode.One] = 1,
		[Enum.KeyCode.Two] = 2,
		[Enum.KeyCode.Three] = 3,
		[Enum.KeyCode.KeypadOne] = 1,
		[Enum.KeyCode.KeypadTwo] = 2,
		[Enum.KeyCode.KeypadThree] = 3,
	}
	local function byName(a: Model, b: Model): boolean
		return a.Name < b.Name
	end
	-- Humans first, then bots, each by name, so the numbers don't jump around.
	teammateOrder = function(): { Model }
		local me = character()
		local team, court = myTeam(), myCourtId()
		local humans, bots = {}, {}
		if not team then
			return humans
		end
		for _, p in Players:GetPlayers() do
			local c = p.Character
			if c and c ~= me and p:GetAttribute("HoopsTeam") == team and p:GetAttribute("HoopsCourt") == court then
				table.insert(humans, c)
			end
		end
		local folder = workspace:FindFirstChild("IllegalHoopsBots")
		if folder then
			for _, m in folder:GetChildren() do
				if m:IsA("Model") and m:GetAttribute("Team") == team and m:GetAttribute("Court") == court then
					table.insert(bots, m)
				end
			end
		end
		table.sort(humans, byName)
		table.sort(bots, byName)
		for _, m in bots do
			table.insert(humans, m)
		end
		return humans
	end
	onPassTo = function(_, inputState: Enum.UserInputState, input: InputObject?)
		if inputState ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		local i = input and PASS_KEYS[input.KeyCode]
		if not i or not hasBall() or stunned() then
			return Enum.ContextActionResult.Pass
		end
		local target = teammateOrder()[i]
		if target then
			charging = false
			meter.Visible = false
			Remotes.Action:FireServer("PassTo", target)
		end
		return Enum.ContextActionResult.Sink
	end

	-- Number tags over teammates' heads.
	local tags: { BillboardGui } = {}
	local playerGui = player:WaitForChild("PlayerGui")
	for i = 1, 3 do
		local b = Instance.new("BillboardGui")
		b.Name = "HoopsPassTag" .. i
		b.Size = UDim2.fromOffset(30, 30)
		b.StudsOffset = Vector3.new(0, 3.4, 0)
		b.AlwaysOnTop = true
		b.ResetOnSpawn = false
		b.Enabled = false
		local t = new("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = GOLD,
			Text = tostring(i),
			TextScaled = true,
			Font = DISPLAY,
			TextColor3 = INK,
			Parent = b,
		})
		corner(t, 15)
		new("UIStroke", { Color = INK, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = t })
		b.Parent = playerGui
		tags[i] = b
	end
	task.spawn(function()
		while true do
			task.wait(0.2)
			local list = if onCourt() then teammateOrder() else {}
			local mine = hasBall()
			for i, b in tags do
				local m = list[i]
				local head = m and (m:FindFirstChild("Head") or m:FindFirstChild("HumanoidRootPart"))
				b.Adornee = head
				b.Enabled = head ~= nil
				local t = b:FindFirstChildOfClass("TextLabel")
				if t then
					-- Bright when you can pass to them, faded otherwise.
					t.BackgroundTransparency = if mine then 0 else 0.55
					t.TextTransparency = if mine then 0 else 0.4
				end
			end
		end
	end)
end

local MOVE_KEYS = {
	[Enum.KeyCode.Z] = "hesi",
	[Enum.KeyCode.X] = "stepback",
	[Enum.KeyCode.C] = "spin",
	[Enum.KeyCode.DPadLeft] = "hesi",
	[Enum.KeyCode.DPadDown] = "stepback",
	[Enum.KeyCode.DPadRight] = "spin",
}
local MOVE_NAMES = { HoopsHesi = "hesi", HoopsStepBack = "stepback", HoopsSpin = "spin" }
local function onMove(actionName: string, inputState: Enum.UserInputState, input: InputObject)
	if inputState ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if not hasBall() or stunned() or os.clock() < cooldownUntil.Move then
		return Enum.ContextActionResult.Pass
	end
	local kind = MOVE_KEYS[input.KeyCode] or MOVE_NAMES[actionName]
	if not kind then
		return Enum.ContextActionResult.Pass
	end
	charging = false
	meter.Visible = false
	cooldownUntil.Move = os.clock() + 0.6 -- the server decides the real cooldown
	Remotes.Action:FireServer("Move", kind, moveDir())
	return Enum.ContextActionResult.Sink
end

local function onAbility(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		if (player:GetAttribute("HoopsAbility") or 0) >= 100 and not stunned() then
			Remotes.Action:FireServer("Ability")
		end
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onItem(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		if player:GetAttribute("HoopsItem") then
			Remotes.Action:FireServer("Item")
		end
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onSprint(_, inputState: Enum.UserInputState)
	sprintHeld = inputState == Enum.UserInputState.Begin
	return Enum.ContextActionResult.Pass
end

--------------------------------------------------------------------------------
-- Touch pad (phones / tablets): big thumb buttons around the jump button that
-- change with possession. Replaces the default grey ContextActionService ones.
--------------------------------------------------------------------------------

local UserInputService = game:GetService("UserInputService")

local function touchMode(): boolean
	return (UserInputService.TouchEnabled and not UserInputService.MouseEnabled)
		or workspace:GetAttribute("IllegalHoopsForceTouch") == true
end

local updatePad: () -> ()
do
	local pad = new("Frame", {
		Name = "TouchPad",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	local padScale = new("UIScale", { Parent = pad })

	type PadButton = {
		button: TextButton,
		stroke: UIStroke,
		text: TextLabel,
		sub: TextLabel,
		size: number,
		color: Color3,
		show: (() -> boolean)?,
	}
	local padButtons: { [string]: PadButton } = {}
	local FAKE_INPUT = { KeyCode = Enum.KeyCode.Unknown }

	-- Positions are offsets (in points) from the centre of Roblox's jump button.
	local function padButton(
		name: string,
		text: string,
		size: number,
		offset: Vector2,
		color: Color3,
		handler: (string, Enum.UserInputState, any) -> any,
		show: (() -> boolean)?
	): PadButton
		local button = new("TextButton", {
			Name = name,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(size, size),
			Position = UDim2.fromOffset(offset.X, offset.Y),
			BackgroundColor3 = INK,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Selectable = false,
			Text = "",
		})
		-- Opt out of ButtonDepth's square bevel strips before the button is
		-- parented (that script styles buttons as they are added).
		button:SetAttribute("NoButtonDepth", true)
		button.Parent = pad
		new("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = button })
		local stroke = outline(button, 3, color)
		local t = label({
			Size = UDim2.new(1, -6, 0.5, 0),
			Text = text,
			TextScaled = true,
			Font = DISPLAY,
			Position = UDim2.new(0, 3, 0.24, 0),
			Parent = button,
		})
		new("UITextSizeConstraint", { MaxTextSize = math.floor(size * 0.3), Parent = t })
		textStroke(t, 1.5)
		local sub = label({
			Size = UDim2.new(1, -8, 0, 12),
			Position = UDim2.new(0, 4, 0.7, 0),
			Text = "",
			TextScaled = true,
			Font = BOLD,
			TextColor3 = MUTED,
			Parent = button,
		})
		local entry = { button = button, stroke = stroke, text = t, sub = sub, size = size, color = color, show = show }
		padButtons[name] = entry

		-- Track the exact touch that pressed us, so sliding a thumb off the button
		-- still releases it (needed for the hold-to-charge shot).
		local held: InputObject? = nil
		local function press(state: Enum.UserInputState)
			local grow = if state == Enum.UserInputState.Begin then 0.9 else 1
			button.Size = UDim2.fromOffset(size * grow, size * grow)
			button.BackgroundTransparency = if state == Enum.UserInputState.Begin then 0 else 0.2
			handler(name, state, FAKE_INPUT)
		end
		button.InputBegan:Connect(function(input)
			local kind = input.UserInputType
			if held or (kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1) then
				return
			end
			held = input
			press(Enum.UserInputState.Begin)
		end)
		UserInputService.InputEnded:Connect(function(input)
			local h = held
			if
				h
				and (
					input == h
					or (
						h.UserInputType == Enum.UserInputType.MouseButton1
						and input.UserInputType == Enum.UserInputType.MouseButton1
					)
				)
			then
				held = nil
				press(Enum.UserInputState.End)
			end
		end)
		return entry
	end

	local function withBall(): boolean
		return hasBall()
	end
	local function withoutBall(): boolean
		return not hasBall()
	end

	-- Touch sprint is a toggle: holding RUN while steering with the other thumb
	-- would leave no thumb for anything else.
	local function onTouchRun(_, inputState: Enum.UserInputState)
		if inputState == Enum.UserInputState.Begin then
			sprintHeld = not sprintHeld
			tickSound()
		end
	end

	local RED = Color3.fromRGB(255, 80, 80)
	local SKY = Color3.fromRGB(120, 200, 255)
	local MINT = Color3.fromRGB(90, 230, 150)

	padButton("HoopsShoot", "SHOOT", 88, Vector2.new(-100, 8), ORANGE, onShoot, withBall)
	padButton("HoopsSteal", "STEAL", 88, Vector2.new(-100, 8), SKY, onShoot, withoutBall)
	padButton("HoopsBlock", "BLOCK", 62, Vector2.new(-180, 18), Color3.fromRGB(190, 120, 255), onShoot, withoutBall)
	padButton("HoopsPass", "PASS", 62, Vector2.new(-180, 18), SKY, onPass, withBall)
	padButton("HoopsTackle", "TACKLE", 52, Vector2.new(-80, -98), RED, onTackle, withoutBall)
	padButton("HoopsShove", "SHOVE", 52, Vector2.new(-196, -52), RED, onShove)
	-- Guard is a toggle on touch (no spare thumb to hold it).
	padButton("HoopsGuard", "GUARD", 52, Vector2.new(-140, -82), MINT, function(_, state)
		if state == Enum.UserInputState.Begin then
			setGuard(not guarding)
			tickSound()
		end
	end, withoutBall)
	padButton("HoopsHesi", "HESI", 52, Vector2.new(-196, -52), WHITE, onMove, withBall)
	padButton("HoopsStepBack", "STEP", 52, Vector2.new(-140, -82), WHITE, onMove, withBall)
	padButton("HoopsSpin", "SPIN", 52, Vector2.new(-80, -98), WHITE, onMove, withBall)
	padButton("HoopsSprint", "RUN", 52, Vector2.new(-258, 20), MINT, onTouchRun)
	padButton("HoopsAbility", "G", 66, Vector2.new(0, -104), GOLD, onAbility)
	padButton("HoopsStatsPad", "TAB", 44, Vector2.new(-258, -40), MUTED, function(_, state)
		if state == Enum.UserInputState.Begin and onStats then
			onStats("HoopsStats", state, nil)
		end
	end)
	padButton("HoopsItem", "?", 58, Vector2.new(0, -180), MUTED, onItem)
	-- With the ball the shove button moves out of the pass slot.
	padButtons.HoopsShove.show = withoutBall

	-- Anchor the pad to wherever Roblox put the jump button for this screen size.
	local function jumpCentre(): Vector2
		local touchGui = playerGui:FindFirstChild("TouchGui")
		local jump = touchGui and touchGui:FindFirstChild("JumpButton", true)
		local view = gui.AbsoluteSize
		if jump and jump:IsA("GuiObject") and jump.AbsoluteSize.X > 0 then
			local centre = jump.AbsolutePosition + jump.AbsoluteSize / 2 - gui.AbsolutePosition
			return centre
		end
		-- No jump button yet (or forced touch mode on desktop): Roblox's defaults.
		local small = math.min(view.X, view.Y) <= 500
		return if small then view - Vector2.new(60, 55) else view - Vector2.new(110, 150)
	end

	-- On phones the card moves to the top-left corner (the thumbstick lives in the
	-- bottom-left) and the scoreboard shrinks so they don't collide.
	local cardScale = new("UIScale", { Parent = card })
	local boardScale = new("UIScale", { Parent = board })
	local CARD_HOME = card.Position
	local FEED_HOME = feed.Position

	updatePad = function()
		local on = touchMode()
		local view = gui.AbsoluteSize
		local small = math.min(view.X, view.Y) <= 500
		pad.Visible = on
		dock.Visible = not on
		hint.Position = if on then UDim2.new(0.5, -160, 1, -60) else UDim2.new(0.5, -160, 1, -232)
		card.Position = if on then UDim2.fromOffset(8, 4) else CARD_HOME
		cardScale.Scale = if on and small then 0.6 elseif on then 0.8 else 1
		feed.Position = if on then UDim2.fromOffset(12, if small then 100 else 130) else FEED_HOME
		boardScale.Scale = if on and small then 0.75 else 1
		if not on then
			return
		end
		local scale = if math.min(view.X, view.Y) > 500 then 1.25 else 1
		padScale.Scale = scale
		local centre = jumpCentre() / scale
		for _, b in padButtons do
			b.button.Visible = if b.show then b.show() else true
		end
		for _, b in padButtons do
			local base = b.button:GetAttribute("Offset")
			if not base then
				base = Vector2.new(b.button.Position.X.Offset, b.button.Position.Y.Offset)
				b.button:SetAttribute("Offset", base)
			end
			b.button.Position = UDim2.fromOffset(centre.X + base.X, centre.Y + base.Y)
		end

		-- Shoot: show the dunk / layup call on the button itself.
		local shoot = padButtons.HoopsShoot
		local dist = distToMyHoop()
		shoot.text.Text = if dist and dist <= dunkRange() then "DUNK" else "SHOOT"

		local guardButton = padButtons.HoopsGuard
		guardButton.stroke.Thickness = if guarding then 5 else 3
		guardButton.sub.Text = if guarding then "ON" else ""

		-- Cooldowns
		for name, cd in { HoopsShove = "Shove", HoopsTackle = "Tackle", HoopsSteal = "Steal", HoopsBlock = "Block" } do
			local left = cooldownUntil[cd] - os.clock()
			padButtons[name].sub.Text = if left > 0 then string.format("%.0f", math.ceil(left)) else ""
		end
		local moveLeft = cooldownUntil.Move > os.clock()
		for _, name in { "HoopsHesi", "HoopsStepBack", "HoopsSpin" } do
			padButtons[name].button.BackgroundTransparency = if moveLeft then 0.6 else 0.2
		end

		-- Run toggle
		local run = padButtons.HoopsSprint
		run.stroke.Thickness = if sprintHeld then 5 else 3
		run.button.BackgroundColor3 = if sprintHeld then Color3.fromRGB(30, 90, 60) else INK
		run.sub.Text = if sprintHeld then "ON" else ""

		-- Ability: percent, glow when ready
		local abilityButton = padButtons.HoopsAbility
		local pct = player:GetAttribute("HoopsAbility") or 0
		local char = character()
		local remaining = (char and char:GetAttribute("AbilityUntil") or 0) - now()
		local p = persona()
		local ab = myAbility(p)
		abilityButton.stroke.Color = ab.color
		if remaining > 0 then
			abilityButton.text.Text = string.format("%.0f", math.ceil(remaining))
			abilityButton.sub.Text = "ACTIVE"
			abilityButton.stroke.Thickness = 5
		elseif pct >= 100 then
			abilityButton.text.Text = "GO!"
			abilityButton.sub.Text = string.upper(ab.name)
			abilityButton.stroke.Thickness = 4 + 2 * math.sin(os.clock() * 8)
		else
			abilityButton.text.Text = string.format("%d%%", pct)
			abilityButton.sub.Text = "ABILITY"
			abilityButton.stroke.Thickness = 2
		end

		-- Item: icon in the item's colour
		local itemButton = padButtons.HoopsItem
		local id = player:GetAttribute("HoopsItem")
		local item = id and Items.BY_ID[id]
		itemButton.text.Text = if item then ITEM_GLYPH[item.id] or "!" else "?"
		itemButton.text.TextColor3 = if item then item.color else Color3.fromRGB(90, 90, 104)
		itemButton.stroke.Color = if item then item.color else LINE
		itemButton.sub.Text = if item then string.upper(item.name) else "ITEM"
	end

	--------------------------------------------------------------------------------
	-- Tab: box score for my court and my score-effect collection
	--------------------------------------------------------------------------------
end

local statsPanel: Frame
do
	statsPanel = panel({
		Name = "Stats",
		Size = UDim2.fromOffset(600, 430),
		Position = UDim2.new(0.5, -300, 0.5, -215),
		BackgroundColor3 = PANEL,
		Visible = false,
		ZIndex = 30,
		Parent = gui,
	})
	local statsScale = new("UIScale", { Parent = statsPanel })
	-- The results screen takes over: close the stats panel so they don't overlap.
	Remotes.Results.OnClientEvent:Connect(function()
		statsPanel.Visible = false
	end)
	local statsTitle = label({
		Size = UDim2.new(1, -20, 0, 36),
		Position = UDim2.fromOffset(14, 8),
		Text = "BOX SCORE",
		TextSize = 30,
		Font = DISPLAY,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 31,
		Parent = statsPanel,
	})
	textStroke(statsTitle, 2)
	label({
		Size = UDim2.fromOffset(200, 20),
		Position = UDim2.new(1, -214, 0, 16),
		Text = "TAB TO CLOSE",
		TextSize = 13,
		Font = BOLD,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 31,
		Parent = statsPanel,
	})
	local statsList = new("Frame", {
		Size = UDim2.new(1, -24, 0, 226),
		Position = UDim2.fromOffset(12, 50),
		BackgroundTransparency = 1,
		ZIndex = 31,
		Parent = statsPanel,
	})
	new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = statsList })

	local STAT_COLS = { 0.3, 0.3, 0.08, 0.08, 0.08, 0.08, 0.08 }
	local function statsRow(order: number, cols: { string }, color: Color3, header: boolean?, mine: boolean?)
		local row = new("Frame", {
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = if mine then 0.3 elseif order % 2 == 0 then 1 else 0.88,
			BackgroundColor3 = if mine then color else WHITE,
			BorderSizePixel = 0,
			LayoutOrder = order,
			ZIndex = 31,
			Parent = statsList,
		})
		corner(row, 6)
		if mine then
			new("UIStroke", { Color = GOLD, Thickness = 2, Parent = row })
		end
		local x = 0
		for i, text in cols do
			local cell = label({
				Size = UDim2.new(STAT_COLS[i], -6, 1, 0),
				Position = UDim2.new(x, 6, 0, 0),
				Text = text,
				TextSize = if header then 13 else 15,
				Font = if header then BOLD else HEAVY,
				TextColor3 = if mine then WHITE elseif i == 1 then color elseif header then MUTED else WHITE,
				TextXAlignment = if i <= 2 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 32,
				Parent = row,
			})
			if mine then
				textStroke(cell, 1.5)
			end
			x += STAT_COLS[i]
		end
	end

	-- Score effects strip
	local fxTitle = label({
		Size = UDim2.new(1, -24, 0, 24),
		Position = UDim2.fromOffset(14, 282),
		Text = "SCORE EFFECTS · CLICK ONE TO EQUIP",
		TextSize = 18,
		Font = DISPLAY,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 31,
		Parent = statsPanel,
	})
	textStroke(fxTitle, 1.5)
	local fxStrip = new("ScrollingFrame", {
		Size = UDim2.new(1, -24, 0, 112),
		Position = UDim2.fromOffset(12, 308),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollingDirection = Enum.ScrollingDirection.X,
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		CanvasSize = UDim2.new(),
		ZIndex = 31,
		Parent = statsPanel,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = fxStrip,
	})
	new("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), Parent = fxStrip })

	local function ownedFx(): { [string]: number }
		local raw = player:GetAttribute("HoopsFxOwned")
		if typeof(raw) ~= "string" then
			return {}
		end
		local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
		return if ok and typeof(data) == "table" then data else {}
	end

	local function refreshFxStrip()
		for _, child in fxStrip:GetChildren() do
			if child:IsA("GuiButton") then
				child:Destroy()
			end
		end
		local owned = ownedFx()
		local equipped = player:GetAttribute("HoopsFx")
		for i, fx in ScoreFx.LIST do
			local rarity = ScoreFx.RARITIES[fx.rarity]
			local count = owned[fx.id]
			local tile = gameButton({
				Name = fx.id,
				Text = "",
				Size = UDim2.fromOffset(104, 96),
				LayoutOrder = i,
				ZIndex = 32,
				Parent = fxStrip,
			}, if count then rarity.color else Color3.fromRGB(60, 58, 72))
			local stroke = tile:FindFirstChildOfClass("UIStroke") :: UIStroke
			if equipped == fx.id then
				stroke.Color = WHITE
				stroke.Thickness = 4
			end
			label({
				Size = UDim2.new(1, -8, 0, 16),
				Position = UDim2.fromOffset(4, 6),
				Text = string.upper(fx.rarity),
				TextSize = 12,
				Font = BOLD,
				TextColor3 = if count then INK else MUTED,
				ZIndex = 33,
				Parent = tile,
			})
			local name = label({
				Size = UDim2.new(1, -8, 0, 40),
				Position = UDim2.fromOffset(4, 24),
				Text = string.upper(fx.name),
				TextScaled = true,
				Font = DISPLAY,
				TextColor3 = if count then WHITE else MUTED,
				ZIndex = 33,
				Parent = tile,
			})
			textStroke(name, 1.5)
			label({
				Size = UDim2.new(1, -8, 0, 18),
				Position = UDim2.new(0, 4, 1, -24),
				Text = if equipped == fx.id then "EQUIPPED" elseif count then "x" .. count else "LOCKED",
				TextSize = 13,
				Font = BOLD,
				TextColor3 = if count then INK else MUTED,
				ZIndex = 33,
				Parent = tile,
			})
			tile.Activated:Connect(function()
				if count then
					Remotes.Action:FireServer("FxEquip", if equipped == fx.id then "" else fx.id)
				end
			end)
		end
	end
	player:GetAttributeChangedSignal("HoopsFxOwned"):Connect(refreshFxStrip)
	player:GetAttributeChangedSignal("HoopsFx"):Connect(refreshFxStrip)

	local function athleteRows(): { any }
		local rows = {}
		local court = myCourtId()
		for _, p in Players:GetPlayers() do
			local team = p:GetAttribute("HoopsTeam")
			if team and p:GetAttribute("HoopsCourt") == court then
				local card = ""
				local raw = p:GetAttribute("HoopsPersona")
				if typeof(raw) == "string" then
					local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
					if ok and typeof(data) == "table" then
						card = (if data.hof or data.nonCollege then "★ " else "") .. tostring(data.name or "")
					end
				end
				table.insert(rows, { name = p.DisplayName, card = card, team = team, owner = p, mine = p == player })
			end
		end
		local bots = workspace:FindFirstChild("IllegalHoopsBots")
		if bots then
			for _, m in bots:GetChildren() do
				if m:GetAttribute("Court") == court and m:GetAttribute("Team") then
					local name = m:GetAttribute("DisplayName") or m.Name
					table.insert(rows, {
						name = name,
						card = (if m:GetAttribute("HOF") or m:GetAttribute("NonCollege") then "★ " else "")
							.. "BOT · "
							.. tostring(m:GetAttribute("Position") or "")
							.. " "
							.. tostring(m:GetAttribute("Overall") or ""),
						team = m:GetAttribute("Team"),
						owner = m,
						mine = false,
					})
				end
			end
		end
		table.sort(rows, function(a, b)
			if a.team ~= b.team then
				return a.team == "Red"
			end
			return (a.owner:GetAttribute("HoopsPoints") or 0) > (b.owner:GetAttribute("HoopsPoints") or 0)
		end)
		return rows
	end

	local function refreshStats()
		for _, child in statsList:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		local state = courtState()
		statsTitle.Text = string.format(
			"%s  ·  RED %d - %d BLUE",
			myCourt().label,
			state:GetAttribute("RedScore") or 0,
			state:GetAttribute("BlueScore") or 0
		)
		statsRow(0, { "BALLER", "PLAYING AS", "PTS", "AST", "STL", "BLK", "HITS" }, MUTED, true)
		for i, row in athleteRows() do
			if i > 9 then
				break
			end
			local o = row.owner
			statsRow(i, {
				row.name .. (if row.mine then " (YOU)" else ""),
				row.card,
				tostring(o:GetAttribute("HoopsPoints") or 0),
				tostring(o:GetAttribute("HoopsAssists") or 0),
				tostring(o:GetAttribute("HoopsSteals") or 0),
				tostring(o:GetAttribute("HoopsBlocks") or 0),
				tostring(o:GetAttribute("HoopsShoves") or 0),
			}, Config.TEAMS[row.team] and Config.TEAMS[row.team].color or WHITE, false, row.mine)
		end
	end

	local function showStats(on: boolean)
		statsPanel.Visible = on
		if on then
			local view = camera.ViewportSize
			statsScale.Scale = math.clamp(math.min(view.X / 660, view.Y / 480), 0.55, 1)
			refreshStats()
			refreshFxStrip()
			sfx("click", 0.9)
			task.spawn(function()
				while statsPanel.Visible do
					task.wait(0.5)
					if statsPanel.Visible then
						refreshStats()
					end
				end
			end)
		end
	end

	onStats = function(_, inputState: Enum.UserInputState)
		if inputState == Enum.UserInputState.Begin then
			showStats(not statsPanel.Visible)
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end
end

local ACTIONS = {
	"HoopsGuard",
	"HoopsBlockKey",
	"HoopsPassTo",
	"HoopsShoot",
	"HoopsPass",
	"HoopsShove",
	"HoopsTackle",
	"HoopsSprint",
	"HoopsHesi",
	"HoopsStepBack",
	"HoopsSpin",
	"HoopsAbility",
	"HoopsItem",
	"HoopsStealPad",
	"HoopsStats",
}

-- Controls only exist while on the court, so the lobby keeps its clicks and keys.
local function bindControls()
	ContextActionService:BindAction(
		"HoopsShoot",
		onShoot,
		false,
		Enum.UserInputType.MouseButton1,
		Enum.KeyCode.E,
		Enum.KeyCode.ButtonR2
	)
	ContextActionService:BindAction("HoopsPass", onPass, false, Enum.KeyCode.Q, Enum.KeyCode.ButtonL1)
	ContextActionService:BindAction("HoopsShove", onShove, false, Enum.KeyCode.V, Enum.KeyCode.ButtonX)
	ContextActionService:BindAction("HoopsGuard", onGuard, false, Enum.KeyCode.F)
	-- Above the default jump binding, so Space blocks when you're on defense.
	ContextActionService:BindActionAtPriority(
		"HoopsBlockKey",
		onBlock,
		false,
		Enum.ContextActionPriority.High.Value,
		Enum.KeyCode.Space
	)
	ContextActionService:BindAction(
		"HoopsPassTo",
		onPassTo,
		false,
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.KeypadOne,
		Enum.KeyCode.KeypadTwo,
		Enum.KeyCode.KeypadThree
	)
	ContextActionService:BindAction("HoopsTackle", onTackle, false, Enum.KeyCode.R, Enum.KeyCode.ButtonY)
	ContextActionService:BindAction("HoopsSprint", onSprint, false, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL3)
	ContextActionService:BindAction("HoopsHesi", onMove, false, Enum.KeyCode.Z, Enum.KeyCode.DPadLeft)
	ContextActionService:BindAction("HoopsStepBack", onMove, false, Enum.KeyCode.X, Enum.KeyCode.DPadDown)
	ContextActionService:BindAction("HoopsSpin", onMove, false, Enum.KeyCode.C, Enum.KeyCode.DPadRight)
	ContextActionService:BindAction("HoopsAbility", onAbility, false, Enum.KeyCode.G, Enum.KeyCode.ButtonB)
	ContextActionService:BindAction("HoopsItem", onItem, false, Enum.KeyCode.T, Enum.KeyCode.ButtonR1)
	ContextActionService:BindAction("HoopsStealPad", onShoot, false, Enum.KeyCode.DPadUp)
	ContextActionService:BindAction("HoopsStats", onStats, false, Enum.KeyCode.Tab, Enum.KeyCode.ButtonSelect)
	pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, false)
end

local function unbindControls()
	for _, name in ACTIONS do
		ContextActionService:UnbindAction(name)
	end
	charging = false
	sprintHeld = false
	meter.Visible = false
	setGuard(false)
	pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, true)
end

--------------------------------------------------------------------------------
-- Per-frame: HUD, meter, sprint, camera shake, spinning boxes
--------------------------------------------------------------------------------

local function fmtTime(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function statFactor(name: string): number
	return math.clamp(((player:GetAttribute(name) or 66) - 50) / 49, 0, 1)
end

local boxSpin = 0

RunService.RenderStepped:Connect(function(dt)
	if not onCourt() then
		return
	end
	-- Scoreboard
	local state = courtState()
	redScore.Text = tostring(state:GetAttribute("RedScore") or 0)
	blueScore.Text = tostring(state:GetAttribute("BlueScore") or 0)
	local phase = state:GetAttribute("Phase") or ""
	local timeLeft = state:GetAttribute("TimeLeft") or 0
	if phase == "Waiting" then
		clock.Text = "--"
		phaseLabel.Text = "WAITING"
	elseif phase == "Intermission" then
		clock.Text = fmtTime(timeLeft)
		phaseLabel.Text = "SHOOTAROUND"
	elseif phase == "Playing" then
		clock.Text = fmtTime(timeLeft)
		phaseLabel.Text = "FIRST TO " .. (state:GetAttribute("WinScore") or Config.WIN_SCORE)
	elseif phase == "Overtime" then
		clock.Text = fmtTime(timeLeft)
		phaseLabel.Text = "SUDDEN DEATH"
	else
		clock.Text = "FINAL"
		phaseLabel.Text = "NEXT GAME IN " .. timeLeft
	end

	local team = myTeam()
	teamTag.Text = if team then "TEAM " .. string.upper(team) else ""
	local king = state:GetAttribute("King")
	local streakText = if king and (state:GetAttribute("KingStreak") or 0) > 0
		then string.format("  ·  👑 %s x%d", string.upper(king), state:GetAttribute("KingStreak"))
		else ""
	courtTag.Text = myCourt().label .. streakText
	teamTag.TextColor3 = if team then Config.TEAMS[team].color else WHITE

	local b = ball()
	local holderName = b and b:GetAttribute("HolderName")
	local holderTeam = b and b:GetAttribute("HolderTeam")
	if hasBall() then
		possession.Text = "YOUR BALL"
		possession.TextColor3 = GOLD
	elseif holderName then
		possession.Text = string.upper(holderName)
		possession.TextColor3 = if holderTeam and Config.TEAMS[holderTeam]
			then Config.TEAMS[holderTeam].color
			else WHITE
	else
		possession.Text = "LOOSE BALL"
		possession.TextColor3 = WHITE
	end

	-- Shot meter
	if charging then
		if not hasBall() or stunned() then
			charging = false
			meter.Visible = false
		else
			local charge = (os.clock() - chargeStart) / Config.SHOT_FILL_TIME
			fill.Size = UDim2.fromScale(1, math.min(charge / meterMax, 1))
			tick.Position = UDim2.new(-0.4, 0, 1 - math.min(charge / meterMax, 1), 0)
			if charge >= Config.OVERCHARGE then
				releaseShot()
			end
		end
	end

	-- Hint
	local dist = distToMyHoop()
	local myChar = character()
	local clearTeam = b and b:GetAttribute("NeedsClear")
	if myChar and myChar:GetAttribute("Inbounding") then
		hint.Text = "INBOUND IT · PRESS 1 / 2 / 3 TO PASS"
	elseif hasBall() and clearTeam == team then
		hint.Text = "TAKE IT BACK PAST THE ARC"
	elseif not hasBall() and clearTeam and clearTeam ~= team and team then
		hint.Text = "THEY HAVE TO CLEAR IT"
	elseif guarding then
		hint.Text = "GUARD STANCE"
	elseif hasBall() and dist and not charging then
		if dist <= dunkRange() then
			hint.Text = "TAP SHOOT TO DUNK"
		elseif dist <= Config.LAYUP_RANGE then
			hint.Text = "LAYUP RANGE"
		elseif dist >= Config.HEAVE_RADIUS then
			hint.Text = "HALF-COURT HEAVE · 4 PTS"
		elseif dist >= Config.THREE_RADIUS then
			hint.Text = "3 PT RANGE"
		else
			hint.Text = ""
		end
	else
		hint.Text = ""
	end

	if guarding and hasBall() then
		setGuard(false)
	end

	-- Moves strip: dim what you can't do right now, show cooldowns.
	local holding = hasBall()
	for _, c in chips do
		local usable = c.withBall == nil or c.withBall == holding
		local left = if c.cd then cooldownUntil[c.cd] - os.clock() else 0
		c.text.Text = if left > 0 and c.cd ~= "Move" then string.format("%s %.0f", c.base, math.ceil(left)) else c.base
		c.frame.Visible = usable
	end

	-- Ability bar
	local p = persona()
	local ab = myAbility(p)
	local pct = player:GetAttribute("HoopsAbility") or 0
	local char = character()
	local activeUntil = char and char:GetAttribute("AbilityUntil") or 0
	local remaining = activeUntil - now()
	local title = if ab.id == "Legend" then Abilities.legendName(p and p.name) else string.upper(ab.name)
	if remaining > 0 then
		abilityName.Text =
			string.format("%s · %.0fs", (char and char:GetAttribute("AbilityName")) or title, math.ceil(remaining))
		abilityPct.Text = "ACTIVE"
		abilityFill.Size = UDim2.fromScale(
			math.clamp(remaining / (if active("LegendUntil") then Config.LEGEND_TIME else Config.ABILITY_TIME), 0, 1),
			1
		)
	else
		abilityName.Text = title
		abilityPct.Text = string.format("%d%%", pct)
		abilityFill.Size = UDim2.fromScale(pct / 100, 1)
	end
	abilityFill.BackgroundColor3 = ab.color
	if pct >= 100 and remaining <= 0 then
		local pulse = 0.5 + 0.5 * math.sin(os.clock() * 8)
		abilityStroke.Color = ab.color
		abilityStroke.Thickness = 2 + pulse * 2
		abilityGradient.Offset = Vector2.new(math.sin(os.clock() * 3) * 0.3, 0)
	else
		abilityStroke.Color = LINE
		abilityStroke.Thickness = 1
		abilityGradient.Offset = Vector2.zero
	end

	updatePad()

	-- Sprint & stamina, scaled by the rolled card's SPD / STA.
	local hum = parts()
	if hum then
		local spd = statFactor("HoopsSpeedStat")
		local sta = statFactor("HoopsStaminaStat")
		local moving = hum.MoveDirection.Magnitude > 0.1
		local boosted = active("TurboUntil")
		local sprinting = (sprintHeld or boosted) and moving and (stamina > 1 or boosted)
		if sprinting and not boosted then
			stamina = math.max(0, stamina - Config.STAMINA_DRAIN * (1.4 - 0.7 * sta) * dt)
		elseif not sprinting then
			stamina = math.min(100, stamina + Config.STAMINA_REGEN * dt)
		end
		local walk = Config.WALK_SPEED - 1 + 3 * spd
		local sprint = Config.SPRINT_SPEED - 2 + 5 * spd
		local speed = if sprinting then sprint else walk
		if active("RocketUntil") then
			speed = 40
		elseif boosted then
			speed = math.max(speed, Config.SPRINT_SPEED + 4)
		end
		if holding then
			speed -= Config.CARRY_PENALTY
		end
		if guarding then
			speed *= Config.GUARD_SPEED
		end
		if active("ReachUntil") then
			speed *= 0.55 -- reached in and missed
		end
		local me = character()
		if active("FrozenUntil") or (me and me:GetAttribute("Inbounding")) then
			speed = 0
			hum.Jump = false
		end
		hum.WalkSpeed = speed

		-- Guard stance: square up to the ball handler.
		local root = me and me:FindFirstChild("HumanoidRootPart") :: BasePart?
		local weld = b and b:FindFirstChild("Dribble") :: Weld?
		local carrier = weld and weld.Part0
		if guarding and root and carrier and not hasBall() and not stunned() then
			hum.AutoRotate = false
			local look = (carrier.Position - root.Position) * FLAT
			if look.Magnitude > 0.5 then
				root.CFrame = CFrame.lookAt(root.Position, root.Position + look.Unit)
			end
		else
			hum.AutoRotate = true
		end
	end
	staminaFill.Size = UDim2.fromScale(stamina / 100, 1)

	-- Camera shake
	if hum then
		if os.clock() < shakeUntil then
			hum.CameraOffset = Vector3.new(
				(math.random() - 0.5) * shakePower,
				(math.random() - 0.5) * shakePower,
				(math.random() - 0.5) * shakePower
			)
		else
			shakePower = 0
			hum.CameraOffset = Vector3.zero
		end
	end

	-- Mystery boxes spin and bob (local only; the server keeps them still).
	boxSpin += dt
	local boxes = workspace:FindFirstChild("IllegalHoopsBoxes")
	if boxes then
		for _, box in boxes:GetChildren() do
			if box.Name == "MysteryBox" and box:IsA("BasePart") then
				local home = box:GetAttribute("Home")
				if not home then
					home = box.Position
					box:SetAttribute("Home", home)
				end
				box.CFrame = CFrame.new(home + Vector3.new(0, math.sin(boxSpin * 2 + home.X) * 0.4, 0))
					* CFrame.Angles(math.rad(20), boxSpin * 1.5, math.rad(20))
			end
		end
	end
end)

--------------------------------------------------------------------------------
-- Lobby entry button, Leave button, entering and leaving the court
--------------------------------------------------------------------------------

local lobbyGui = new("ScreenGui", {
	Name = "HoopsIllegalUI",
	ResetOnSpawn = false,
	DisplayOrder = 16,
	ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
	Parent = playerGui,
})

-- Same frame as the other lobby buttons; LobbyButtons sizes, places and styles it.
local entry = new("TextButton", {
	Name = "IllegalHoops",
	Text = "ILLEGAL HOOPS",
	Size = UDim2.fromOffset(184, 52),
	Position = UDim2.new(1, -208, 1, -300),
	BackgroundColor3 = Color3.fromRGB(9, 14, 22),
	TextColor3 = WHITE,
	Font = BOLD,
	TextSize = 16,
	BorderSizePixel = 0,
	Selectable = true,
	Parent = lobbyGui,
})
new("UIStroke", {
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	Color = ORANGE,
	Thickness = 2,
	Parent = entry,
})

-- Court picker: every court in the park with its live status. The main court
-- is drop-in; the others queue you on their pads (you can also just walk there).
local picker: Frame
local refreshPicker: () -> ()
do
	picker = panel({
		Name = "CourtPicker",
		Size = UDim2.fromOffset(420, 360),
		Position = UDim2.new(0.5, -210, 0.5, -180),
		BackgroundColor3 = PANEL,
		Visible = false,
		ZIndex = 5,
		Parent = lobbyGui,
	})
	local pickerScale = new("UIScale", { Parent = picker })
	local pickerTitle = label({
		Size = UDim2.new(1, -60, 0, 40),
		Position = UDim2.fromOffset(14, 8),
		Text = "ILLEGAL HOOPS PARK",
		TextSize = 30,
		Font = DISPLAY,
		TextColor3 = Color3.fromRGB(255, 96, 170),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
		Parent = picker,
	})
	textStroke(pickerTitle, 2)
	local pickerClose = gameButton({
		Text = "X",
		Size = UDim2.fromOffset(36, 36),
		Position = UDim2.new(1, -46, 0, 10),
		TextSize = 20,
		ZIndex = 6,
		Parent = picker,
	}, Color3.fromRGB(220, 60, 70))
	label({
		Size = UDim2.new(1, -28, 0, 18),
		Position = UDim2.fromOffset(14, 46),
		Text = "The park is right in front of spawn. Walk onto a pad, or pick a court:",
		TextSize = 13,
		Font = BOLD,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
		Parent = picker,
	})
	local pickerList = new("Frame", {
		Size = UDim2.new(1, -24, 1, -80),
		Position = UDim2.fromOffset(12, 70),
		BackgroundTransparency = 1,
		ZIndex = 6,
		Parent = picker,
	})
	new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = pickerList })

	local pickerStatus: { [string]: TextLabel } = {}
	for i, c in Courts.LIST do
		local row = new("Frame", {
			Size = UDim2.new(1, 0, 0, 48),
			BackgroundColor3 = INK,
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			LayoutOrder = i,
			ZIndex = 6,
			Parent = pickerList,
		})
		corner(row, 10)
		local name = label({
			Size = UDim2.new(0.6, -10, 0, 24),
			Position = UDim2.fromOffset(10, 3),
			Text = c.label,
			TextSize = 20,
			Font = DISPLAY,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 7,
			Parent = row,
		})
		textStroke(name, 1.5)
		pickerStatus[c.id] = label({
			Size = UDim2.new(0.68, -10, 0, 16),
			Position = UDim2.fromOffset(10, 27),
			Text = "",
			TextSize = 12,
			Font = BOLD,
			TextColor3 = MUTED,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 7,
			Parent = row,
		})
		local go = gameButton({
			Text = if c.queue then "QUEUE" else "PLAY",
			Size = UDim2.fromOffset(100, 38),
			Position = UDim2.new(1, -106, 0, 5),
			TextSize = 20,
			ZIndex = 7,
			Parent = row,
		}, if c.queue then Color3.fromRGB(60, 150, 255) else Color3.fromRGB(255, 140, 40))
		go.Activated:Connect(function()
			picker.Visible = false
			if c.queue then
				Remotes.Action:FireServer("Queue", c.id)
			else
				Remotes.Action:FireServer("Join")
			end
		end)
	end

	refreshPicker = function()
		for id, lbl in pickerStatus do
			local st = stateRoot:FindFirstChild(id)
			if st then
				lbl.Text = string.format(
					"%s  ·  %d ON COURT",
					st:GetAttribute("Status") or "",
					st:GetAttribute("Players") or 0
				)
			end
		end
	end

	pickerClose.Activated:Connect(function()
		picker.Visible = false
	end)
end

local joinPending = false
entry.Activated:Connect(function()
	if joinPending or onCourt() then
		return
	end
	local view = camera.ViewportSize
	local pickerScale = picker:FindFirstChildOfClass("UIScale") :: UIScale
	pickerScale.Scale = math.clamp(math.min(view.X / 480, view.Y / 420), 0.55, 1)
	picker.Visible = not picker.Visible
	if picker.Visible then
		refreshPicker()
		task.spawn(function()
			while picker.Visible do
				task.wait(0.5)
				refreshPicker()
			end
		end)
	end
end)
leaveButton.Activated:Connect(function()
	Remotes.Action:FireServer("Leave")
end)

local function refreshEntry()
	local main = playerGui:FindFirstChild("CollegeHoopsUI")
	entry.Visible = not onCourt()
		and not playerGui:GetAttribute("HoopsPanel")
		and not (main and main:GetAttribute("PanelOpen"))
end
local function bindMain(object: Instance)
	if object.Name == "CollegeHoopsUI" then
		object:GetAttributeChangedSignal("PanelOpen"):Connect(refreshEntry)
		refreshEntry()
	end
end
playerGui.ChildAdded:Connect(bindMain)
for _, object in playerGui:GetChildren() do
	bindMain(object)
end
playerGui:GetAttributeChangedSignal("HoopsPanel"):Connect(refreshEntry)

-- Night-time street lighting, only for players on the court.
local NIGHT = {
	ClockTime = 20.2,
	Brightness = 1.2,
	Ambient = Color3.fromRGB(70, 70, 95),
	OutdoorAmbient = Color3.fromRGB(85, 85, 115),
}
local savedLighting: { [string]: any }? = nil
local hiddenMain: ScreenGui? = nil
local mainWasEnabled = true

local function enterCourt()
	picker.Visible = false
	savedLighting = {}
	for key, value in NIGHT do
		(savedLighting :: any)[key] = (Lighting :: any)[key];
		(Lighting :: any)[key] = value
	end
	-- Hide the card-game menus while playing.
	local main = playerGui:FindFirstChild("CollegeHoopsUI")
	if main and main:IsA("ScreenGui") then
		hiddenMain = main
		mainWasEnabled = main.Enabled
		main.Enabled = false
	end
	playerGui:SetAttribute("HoopsPanel", "IllegalHoops")
	gui.Enabled = true
	results.Visible = false
	stamina = 100
	refreshCard()
	refreshItem()
	bindControls()
	task.delay(Config.WHEEL_SPIN_TIME + 3, function()
		if onCourt() then
			pushFeed(
				if touchMode()
					then "Ball: SHOOT · PASS · MOVES  ·  No ball: STEAL · BLOCK · GUARD"
					else "E shoot · 1/2/3 pass to a teammate · Space block (time it!) · hold F guard · V shove",
				ORANGE
			)
		end
	end)
end

local function leaveCourt()
	unbindControls()
	statsPanel.Visible = false
	gui.Enabled = false
	wheelGui.Enabled = false
	bumpWheel()
	results.Visible = false
	if savedLighting then
		for key, value in savedLighting do
			(Lighting :: any)[key] = value
		end
		savedLighting = nil
	end
	if hiddenMain and hiddenMain.Parent then
		hiddenMain.Enabled = mainWasEnabled
	end
	hiddenMain = nil
	if playerGui:GetAttribute("HoopsPanel") == "IllegalHoops" then
		playerGui:SetAttribute("HoopsPanel", nil)
	end
	local hum = parts()
	if hum then
		hum.WalkSpeed = 16
		hum.CameraOffset = Vector3.zero
	end
	joinPending = false
	entry.Text = "ILLEGAL HOOPS"
	for _, child in feed:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
end

player:GetAttributeChangedSignal("HoopsTeam"):Connect(function()
	if onCourt() then
		if not gui.Enabled then
			enterCourt()
		end
	else
		leaveCourt()
	end
	refreshEntry()
end)
if onCourt() then
	enterCourt()
end
refreshEntry()
