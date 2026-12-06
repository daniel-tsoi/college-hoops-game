-- "IllegalHoopsAthletes" are player characters and bot characters. This module answers
-- who is on the court, which team they are on, and applies knockbacks.
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)

local Characters = {}

-- Set by BallService so a knocked-down carrier fumbles the ball.
Characters.onKnocked = nil :: ((Model, Vector3) -> ())?
-- Set by AbilityService: an attacker landed a hit (shove, tackle, ankle break...).
Characters.onHit = nil :: ((Model, Model, string) -> ())?

local bots: { [Model]: string } = {}

-- Bots live here so clients can list them (scoreboard / Tab stats).
local botFolder = Instance.new("Folder")
botFolder.Name = "IllegalHoopsBots"
botFolder.Parent = workspace
Characters.botFolder = botFolder

PhysicsService:RegisterCollisionGroup("IllegalHoopsBall")
PhysicsService:RegisterCollisionGroup("IllegalHoopsAthletes")
PhysicsService:CollisionGroupSetCollidable("IllegalHoopsBall", "IllegalHoopsAthletes", false)

function Characters.addBot(model: Model, team: string, court: string)
	bots[model] = team
	model:SetAttribute("Team", team)
	model:SetAttribute("Court", court)
end

function Characters.removeBot(model: Model)
	bots[model] = nil
end

function Characters.isBot(model: Model): boolean
	return bots[model] ~= nil
end

function Characters.root(model: Model): BasePart?
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function alive(model: Model?): boolean
	if not model or not model.Parent then
		return false
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health > 0 and Characters.root(model) ~= nil
end
Characters.alive = alive

-- Court id of an athlete (players: attribute on the Player; bots: on the model).
function Characters.courtOf(model: Model?): string?
	if not model then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return if player:GetAttribute("HoopsTeam") then player:GetAttribute("HoopsCourt") else nil
	end
	return if bots[model] then model:GetAttribute("Court") else nil
end

-- Everyone on the court (`court` = nil lists every court).
function Characters.list(court: string?): { Model }
	local out = {}
	for _, player in Players:GetPlayers() do
		local char = player.Character
		if
			alive(char)
			and player:GetAttribute("HoopsTeam")
			and (court == nil or player:GetAttribute("HoopsCourt") == court)
		then
			table.insert(out, char :: Model)
		end
	end
	for model in bots do
		if alive(model) and (court == nil or model:GetAttribute("Court") == court) then
			table.insert(out, model)
		end
	end
	return out
end

function Characters.playerOf(model: Model): Player?
	return Players:GetPlayerFromCharacter(model)
end

function Characters.teamOf(model: Model): string?
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return player:GetAttribute("HoopsTeam")
	end
	return bots[model]
end

function Characters.displayName(model: Model): string
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return player.DisplayName
	end
	return model:GetAttribute("DisplayName") or model.Name
end

function Characters.isStunned(model: Model): boolean
	return (model:GetAttribute("StunnedUntil") or 0) > workspace:GetServerTimeNow()
end

function Characters.stun(model: Model, seconds: number)
	local untilTime = workspace:GetServerTimeNow() + seconds
	if untilTime > (model:GetAttribute("StunnedUntil") or 0) then
		model:SetAttribute("StunnedUntil", untilTime)
	end
end

-- Enemies of `team` within `range` studs of `pos` (flat distance), nearest first.
-- `court` keeps the search on one court (courts can sit close together).
function Characters.enemiesNear(team: string?, pos: Vector3, range: number, court: string?): { Model }
	local found = {}
	for _, model in Characters.list(court) do
		local root = Characters.root(model)
		if root and Characters.teamOf(model) ~= team then
			local d = (root.Position - pos) * Vector3.new(1, 0, 1)
			if d.Magnitude <= range then
				table.insert(found, { model = model, d = d.Magnitude })
			end
		end
	end
	table.sort(found, function(a, b)
		return a.d < b.d
	end)
	local out = {}
	for _, entry in found do
		table.insert(out, entry.model)
	end
	return out
end

-- Timed states live in attributes holding a server time, e.g. "BubbleUntil".
function Characters.setFor(model: Model, name: string, seconds: number)
	model:SetAttribute(name, workspace:GetServerTimeNow() + seconds)
end

function Characters.active(model: Model?, name: string): boolean
	return model ~= nil and (model:GetAttribute(name) or 0) > workspace:GetServerTimeNow()
end

-- Legend Mode, Bulldozer, Bubble Shield, Giant Mode and the spin move shrug off hits.
function Characters.isImmune(model: Model): boolean
	return Characters.active(model, "UnstoppableUntil")
		or Characters.active(model, "BubbleUntil")
		or Characters.active(model, "GiantUntil")
		or Characters.active(model, "SpinUntil")
		-- Inbounders and players checking the ball are off limits.
		or model:GetAttribute("Inbounding") == true
		or Characters.active(model, "CheckUntil")
end

function Characters.hit(attacker: Model?, victim: Model, kind: string)
	if attacker and Characters.onHit then
		Characters.onHit(attacker, victim, kind)
	end
end

-- Returns false when the target shrugged it off.
function Characters.knockback(model: Model, velocity: Vector3, stun: number, force: boolean?): boolean
	if not force and Characters.isImmune(model) then
		local root = Characters.root(model)
		if root then
			Remotes.Effect:FireAllClients("blocked", root.Position)
		end
		return false
	end
	Characters.stun(model, stun)
	model:SetAttribute("Dunking", nil)
	if Characters.onKnocked then
		Characters.onKnocked(model, velocity)
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		Remotes.Knockback:FireClient(player, velocity, stun)
	else
		Motion.knockback(model, velocity, stun)
	end
	return true
end

-- Per-player stats live in attributes (College Hoops has no leaderstats).
function Characters.addStat(model: Model, stat: string, amount: number)
	local player = Players:GetPlayerFromCharacter(model)
	local name = "Hoops" .. stat
	local holder: Instance = player or model
	holder:SetAttribute(name, (holder:GetAttribute(name) or 0) + amount)
end

function Characters.getStat(model: Model, stat: string): number
	local player = Players:GetPlayerFromCharacter(model)
	local holder: Instance = player or model
	return holder:GetAttribute("Hoops" .. stat) or 0
end

-- Players on `court`, plus lobby players standing near it (spectators).
function Characters.audience(court: string?): { Player }
	local Courts = require(Shared.Courts)
	local c = Courts.get(court)
	local out = {}
	for _, player in Players:GetPlayers() do
		local on = player:GetAttribute("HoopsTeam") and player:GetAttribute("HoopsCourt")
		if c == nil then
			table.insert(out, player)
		elseif on == court then
			table.insert(out, player)
		elseif not on then
			local char = player.Character
			local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root and Courts.inBounds(c, root.Position, Courts.FENCE + 30) then
				table.insert(out, player)
			end
		end
	end
	return out
end

-- Big banner for everyone on (or watching) one court.
function Characters.announce(court: string?, text: string, color: Color3?, small: boolean?)
	for _, player in Characters.audience(court) do
		Remotes.Announce:FireClient(player, text, color, small)
	end
end

-- Short line in everyone's event feed.
function Characters.feed(text: string, color: Color3?)
	Remotes.Feed:FireAllClients(text, color)
end

local groupConnections: { [Model]: RBXScriptConnection } = {}

-- Team outline + collision group so the ball passes through people.
function Characters.decorate(model: Model, team: string)
	local function setGroup(part: Instance)
		if part:IsA("BasePart") then
			part.CollisionGroup = "IllegalHoopsAthletes"
		end
	end
	for _, d in model:GetDescendants() do
		setGroup(d)
	end
	if groupConnections[model] then
		groupConnections[model]:Disconnect()
	end
	groupConnections[model] = model.DescendantAdded:Connect(setGroup)

	local old = model:FindFirstChild("TeamOutline")
	if old then
		old:Destroy()
	end
	local hl = Instance.new("Highlight")
	hl.Name = "TeamOutline"
	hl.FillTransparency = 0.85
	hl.FillColor = Config.TEAMS[team].color
	hl.OutlineColor = Config.TEAMS[team].color
	hl.DepthMode = Enum.HighlightDepthMode.Occluded
	hl.Parent = model
end

-- Undo decorate() when a player walks off the court.
function Characters.undecorate(model: Model)
	if groupConnections[model] then
		groupConnections[model]:Disconnect()
		groupConnections[model] = nil
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.CollisionGroup == "IllegalHoopsAthletes" then
			d.CollisionGroup = "Default"
		end
	end
	local outline = model:FindFirstChild("TeamOutline")
	if outline then
		outline:Destroy()
	end
	model:SetAttribute("StunnedUntil", nil)
	model:SetAttribute("Dunking", nil)
end

return Characters
