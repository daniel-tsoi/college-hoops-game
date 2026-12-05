-- The signature ability meter. It fills from buckets, hits and steals (and a
-- trickle over time); at 100% press G. Position signatures last 8s; a Hall of
-- Famer gets Legend Mode: 18s of unstoppable.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Abilities = require(Shared.Abilities)
local Characters = require(script.Parent.Characters)
local Persona = require(script.Parent.Persona)

local AbilityService = {}

-- Set by MatchService: phase of a court ("Playing", "Overtime", ...).
AbilityService.getPhase = function(_court: string?): string
	return "Playing"
end

local FLAT = Vector3.new(1, 0, 1)
local meters: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function ownerOf(model: Model): any
	return Players:GetPlayerFromCharacter(model) or model
end

local function publish(owner: any)
	if typeof(owner) == "Instance" then
		owner:SetAttribute("HoopsAbility", math.floor(meters[owner] or 0))
	end
end

-- Hall of Famers and non-college pros get Legend Mode once per game; after that
-- their meter fills into their position's signature like everyone else.
function AbilityService.abilityFor(model: Model): Abilities.Ability
	local persona = Persona.of(model)
	local legendary = persona.hof or persona.nonCollege
	if legendary and ownerOf(model):GetAttribute("HoopsLegendUsed") then
		legendary = false
	end
	return Abilities.forPersona(persona.position, legendary)
end

-- New game: Legend Mode is available again.
function AbilityService.newGame(owner: any)
	if typeof(owner) == "Instance" then
		owner:SetAttribute("HoopsLegendUsed", nil)
	end
	AbilityService.reset(owner)
end

function AbilityService.get(model: Model): number
	return meters[ownerOf(model)] or 0
end

function AbilityService.add(model: Model, amount: number)
	local owner = ownerOf(model)
	local before = meters[owner] or 0
	meters[owner] = math.clamp(before + amount, 0, 100)
	publish(owner)
	if before < 100 and meters[owner] >= 100 then
		local player = Players:GetPlayerFromCharacter(model)
		if player then
			Remotes.Effect:FireClient(player, "abilityReady", Vector3.zero, AbilityService.abilityFor(model).name)
		end
	end
end

function AbilityService.reset(owner: any)
	meters[owner] = 0
	publish(owner)
end

local function aura(model: Model, color: Color3, seconds: number)
	local root = Characters.root(model)
	if not root then
		return
	end
	local glow = Instance.new("Highlight")
	glow.Name = "AbilityAura"
	glow.FillColor = color
	glow.OutlineColor = color
	glow.FillTransparency = 0.6
	glow.DepthMode = Enum.HighlightDepthMode.Occluded
	glow.Parent = model
	local fire = Instance.new("ParticleEmitter")
	fire.Name = "AbilityFlames"
	fire.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	fire.LightEmission = 0.8
	fire.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 0) })
	fire.Transparency = NumberSequence.new(0.2, 1)
	fire.Lifetime = NumberRange.new(0.4, 0.7)
	fire.Rate = 40
	fire.Speed = NumberRange.new(3, 6)
	fire.SpreadAngle = Vector2.new(25, 25)
	fire.Acceleration = Vector3.new(0, 10, 0)
	fire.Parent = root
	task.delay(seconds, function()
		glow:Destroy()
		fire:Destroy()
	end)
end

local function blast(model: Model, radius: number, force: number, up: number, stun: number, label: string): number
	local root = Characters.root(model)
	if not root then
		return 0
	end
	local count = 0
	for _, enemy in Characters.enemiesNear(Characters.teamOf(model), root.Position, radius, Characters.courtOf(model)) do
		local eroot = Characters.root(enemy)
		if eroot then
			local dir = (eroot.Position - root.Position) * FLAT
			dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(1, 0, 0)
			if Characters.knockback(enemy, dir * force + Vector3.new(0, up, 0), stun) then
				count += 1
				Characters.hit(model, enemy, label)
			end
		end
	end
	return count
end

-- Bulldozer / Legend: anyone you run into goes flying.
local bulldozers: { [Model]: boolean } = {}

function AbilityService.activate(model: Model): boolean
	if AbilityService.get(model) < 100 or not Characters.alive(model) or Characters.isStunned(model) then
		return false
	end
	local root = Characters.root(model) :: BasePart
	local persona = Persona.of(model)
	local ability = AbilityService.abilityFor(model)
	local name = Characters.displayName(model)
	local team = Characters.teamOf(model)
	local teamColor = if team then Config.TEAMS[team].color else Color3.new(1, 1, 1)
	AbilityService.reset(ownerOf(model))

	local title = string.upper(ability.name)
	local time = Config.ABILITY_TIME
	if ability.id == "Legend" then
		time = Config.LEGEND_TIME
		title = Abilities.legendName(persona.name)
		local owner = ownerOf(model)
		if typeof(owner) == "Instance" then
			owner:SetAttribute("HoopsLegendUsed", true)
		end
		for _, attr in { "LegendUntil", "UnstoppableUntil", "HeatUntil", "TurboUntil" } do
			Characters.setFor(model, attr, time)
		end
		bulldozers[model] = true
		task.delay(time, function()
			bulldozers[model] = nil
		end)
	elseif ability.id == "Heat" then
		Characters.setFor(model, "HeatUntil", time)
	elseif ability.id == "Turbo" then
		Characters.setFor(model, "TurboUntil", time)
	elseif ability.id == "Bulldozer" then
		Characters.setFor(model, "UnstoppableUntil", time)
		bulldozers[model] = true
		task.delay(time, function()
			bulldozers[model] = nil
		end)
	elseif ability.id == "Ankles" then
		time = 1.5
		blast(model, 15, 18, 12, 1.8, "ankles")
		Characters.setFor(model, "TurboUntil", 3)
	elseif ability.id == "Quake" then
		time = 1.5
		blast(model, 20, 50, 45, 1.8, "quake")
	end

	aura(model, ability.color, time)
	Characters.setFor(model, "AbilityUntil", time)
	model:SetAttribute("AbilityName", title)
	Remotes.Effect:FireAllClients("ability", root.Position, ability.id)
	-- Bots' abilities go in the feed with a small banner; players and legends get the big one.
	local isPlayer = Players:GetPlayerFromCharacter(model) ~= nil
	Characters.announce(
		Characters.courtOf(model),
		name .. ": " .. title,
		if ability.id == "Legend" then ability.color else teamColor,
		not isPlayer and ability.id ~= "Legend"
	)
	Characters.feed(name .. " activated " .. title, ability.color)
	return true
end

function AbilityService.init()
	Characters.onHit = function(attacker: Model, _victim: Model, kind: string)
		AbilityService.add(attacker, if kind == "steal" then Config.ABILITY_PER_STEAL else Config.ABILITY_PER_HIT)
	end

	-- Passive trickle + bulldozer contact hits.
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		for model in bulldozers do
			local root = Characters.root(model)
			if not root or not Characters.alive(model) then
				bulldozers[model] = nil
				continue
			end
			for _, enemy in
				Characters.enemiesNear(Characters.teamOf(model), root.Position, 3.6, Characters.courtOf(model))
			do
				if not Characters.isStunned(enemy) then
					local eroot = Characters.root(enemy) :: BasePart
					local dir = (eroot.Position - root.Position) * FLAT
					dir = if dir.Magnitude > 0.1 then dir.Unit else root.CFrame.LookVector
					if Characters.knockback(enemy, dir * 55 + Vector3.new(0, 30, 0), 1.4) then
						Characters.hit(model, enemy, "bulldoze")
						Remotes.Effect:FireAllClients("tackleHit", eroot.Position)
					end
				end
			end
		end

		acc += dt
		if acc < 1 then
			return
		end
		acc -= 1
		for _, model in Characters.list() do
			local phase = AbilityService.getPhase(Characters.courtOf(model))
			if phase ~= "Playing" and phase ~= "Overtime" then
				continue
			end
			-- Bots charge at half speed so the court isn't a constant fireworks show.
			local rate = if Players:GetPlayerFromCharacter(model) then 1 else 0.5
			AbilityService.add(model, Config.ABILITY_PASSIVE * rate)
		end
	end)
end

return AbilityService
