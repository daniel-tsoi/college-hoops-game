-- Bots fill empty team slots. When a team has a human with a saved Best Team,
-- its bots are those cards: same names, and a higher OVR plays better.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Characters = require(script.Parent.Characters)
local BallService = require(script.Parent.BallService)
local CombatService = require(script.Parent.CombatService)
local Persona = require(script.Parent.Persona)
local AbilityService = require(script.Parent.AbilityService)
local ItemService = require(script.Parent.ItemService)
local MoveService = require(script.Parent.MoveService)
local Abilities = require(Shared.Abilities)

local BotService = {}

-- Set by MatchService so bots stand still between games.
BotService.getPhase = function(): string
	return "Playing"
end

local NAMES = {
	"Big Mack",
	"Lil Dribbz",
	"Uncle Buckets",
	"Tank",
	"Ice Cold",
	"Moose",
	"Sneaky Pete",
	"Elbows",
	"Downtown Dee",
	"Slab",
	"No-Look Lou",
	"Brick Layer",
}
local SKIN = {
	Color3.fromRGB(255, 204, 153),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(204, 142, 105),
	Color3.fromRGB(160, 102, 70),
	Color3.fromRGB(124, 76, 50),
	Color3.fromRGB(86, 52, 36),
}

local FLAT = Vector3.new(1, 0, 1)
local STREET_OVERALL = 70
local teams: { [string]: { Model } } = { Red = {}, Blue = {} }
local lineups: { [string]: { any }? } = {}
local lineupKeys: { [string]: string } = { Red = "", Blue = "" }
local spots: { [Model]: Vector3 } = setmetatable({}, { __mode = "k" }) :: any

local function usedNames(): { [string]: boolean }
	local used = {}
	for _, list in teams do
		for _, m in list do
			used[m:GetAttribute("DisplayName")] = true
		end
	end
	return used
end

-- 0 (OVR 60 or lower) .. 1 (OVR 105+)
local function skillOf(model: Model): number
	return math.clamp(((model:GetAttribute("Overall") or STREET_OVERALL) - 60) / 45, 0, 1)
end

-- Next Best Team card not already on the court for this team, best first.
local function pickCard(team: string): any?
	local cards = lineups[team]
	if not cards then
		return nil
	end
	local used = {}
	for _, m in teams[team] do
		used[m:GetAttribute("CardId") or ""] = true
	end
	local best = nil
	for _, card in cards do
		local id = tostring(card.id or card.name)
		if not used[id] and (best == nil or (card.overall or 0) > (best.overall or 0)) then
			best = card
		end
	end
	return best
end

local function pickName(): string
	local used = usedNames()
	local free = {}
	for _, n in NAMES do
		if not used[n] then
			table.insert(free, n)
		end
	end
	return if #free > 0 then free[math.random(#free)] else "Baller " .. math.random(10, 99)
end

local function think(model: Model, hum: Humanoid, root: BasePart)
	if Characters.isStunned(model) or model:GetAttribute("Dunking") or model:GetAttribute("DebugFrozen") then
		return
	end
	local phase = BotService.getPhase()
	if phase == "Ended" then
		hum:MoveTo(root.Position)
		return
	end

	local team = model:GetAttribute("Team") :: string
	local persona = Persona.of(model)

	-- Speed: card speed, plus Rocket Sneakers / Turbo / Legend Mode.
	local speed = 15.5 + 2 * skillOf(model) + 2.5 * Persona.factor(model, "speed")
	if Characters.active(model, "RocketUntil") then
		speed = 36
	elseif Characters.active(model, "TurboUntil") then
		speed = math.max(speed, 29)
	end
	hum.WalkSpeed = speed

	local rim = Config.HOOPS[Config.ATTACKS[team]]
	local rimFlat = rim * FLAT
	local toCenter = Config.towardCenter(rim)
	local me = root.Position
	local holder = BallService.getHolder()
	local enemies = Characters.enemiesNear(team, me, 12)
	local nearest = enemies[1]
	local nearestDist = if nearest
		then (((Characters.root(nearest) :: BasePart).Position - me) * FLAT).Magnitude
		else math.huge

	-- Signature ability at 100%.
	if AbilityService.get(model) >= 100 then
		local id = Abilities.forPersona(persona.position, persona.hof).id
		local close = #enemies
		local want = if id == "Ankles" or id == "Quake"
			then close >= 2 or (holder and holder ~= model and nearestDist < 9)
			else holder == model
		if want then
			AbilityService.activate(model)
			return
		end
	end

	-- Mystery box item.
	local item = ItemService.itemOf(model)
	if item then
		local enemyHolder = holder and holder ~= model and Characters.teamOf(holder) ~= team
		local hroot = enemyHolder and Characters.root(holder :: Model)
		local holderDist = if hroot then ((hroot.Position - me) * FLAT).Magnitude else math.huge
		local use = false
		if item == "Rocket" or item == "Bubble" then
			use = holder == model and (nearestDist < 10 or math.random() < 0.05)
		elseif item == "Giant" then
			use = nearestDist < 8
		elseif item == "Freeze" then
			use = enemyHolder and holderDist < 35
		elseif item == "Thunder" then
			use = #Characters.enemiesNear(team, me, 15) >= 2 or (enemyHolder and holderDist < 12)
		elseif item == "Magnet" then
			use = enemyHolder and holderDist < 30 or (holder == nil and (BallService.position() - me).Magnitude > 20)
		elseif item == "Banana" then
			use = nearestDist < 12 or math.random() < 0.02
		end
		if use and ItemService.use(model) then
			return
		end
	end

	if holder == model then
		local dist = ((rimFlat - me) * FLAT).Magnitude
		-- Dribble moves when someone is in the way.
		if
			nearestDist < 7
			and MoveService.cooldownLeft(model) <= 0
			and math.random() < 0.12 + 0.15 * Persona.factor(model, "dribbling")
		then
			local kind = if dist > 20 and dist < 30 then "stepback" elseif math.random() < 0.5 then "spin" else "hesi"
			if MoveService.perform(model, kind, rimFlat - me) then
				return
			end
		end
		if dist <= BallService.dunkRange(model) - 1 then
			BallService.shoot(model, Config.SWEET_SPOT)
			return
		end
		if dist < 26 and (math.random() < 0.06 or (nearestDist < 5 and math.random() < 0.2)) then
			-- Better cards release closer to the sweet spot.
			local spread = 0.75 - 0.55 * skillOf(model)
			BallService.shoot(model, Config.SWEET_SPOT + (math.random() - 0.5) * spread)
			return
		end
		if nearestDist < 4 and math.random() < 0.15 then
			CombatService.shove(model) -- stiff arm
		end
		if nearestDist < 5 and math.random() < 0.06 then
			for _, mate in teams[team] do
				local mroot = Characters.root(mate)
				if mate ~= model and mroot then
					BallService.pass(model, mroot.Position - me)
					return
				end
			end
		end
		-- Drive at the rim, weaving a little.
		local weave = Vector3.new(0, 0, math.sin(os.clock() * 1.5 + me.X) * 4)
		hum:MoveTo(rimFlat + toCenter * 4 + weave)
	elseif holder == nil then
		hum:MoveTo(BallService.position())
	elseif Characters.teamOf(holder) == team then
		-- Grab a mystery box on the way if there's one nearby.
		local box = not item and ItemService.nearestBox(me, 24)
		if box then
			hum:MoveTo(box.Position)
			return
		end
		-- Get open for a pass.
		local spot = spots[model]
		if not spot or math.random() < 0.02 then
			spot = rimFlat + toCenter * math.random(10, 22) + Vector3.new(0, 0, math.random(-18, 18))
			spots[model] = spot
		end
		hum:MoveTo(spot :: Vector3)
	else
		-- Defense, street style.
		local hroot = Characters.root(holder)
		if not hroot then
			return
		end
		local d = ((hroot.Position - me) * FLAT).Magnitude
		hum:MoveTo(hroot.Position)
		if d < 6 and math.random() < 0.2 then
			CombatService.shove(model)
		elseif d > 5 and d < 10 and math.random() < 0.05 then
			CombatService.tackle(model, hroot.Position - me)
		end
	end
end

local function spawnBot(team: string): Model
	local desc = Instance.new("HumanoidDescription")
	local skin = SKIN[math.random(#SKIN)]
	desc.HeadColor = skin
	desc.LeftArmColor = skin
	desc.RightArmColor = skin
	desc.TorsoColor = Config.TEAMS[team].color
	desc.LeftLegColor = Color3.fromRGB(30, 30, 34)
	desc.RightLegColor = Color3.fromRGB(30, 30, 34)

	local model = Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	local card = pickCard(team)
	local name = if card and typeof(card.name) == "string" then card.name else pickName()
	local overall = if card and typeof(card.overall) == "number" then math.floor(card.overall) else STREET_OVERALL
	model.Name = "Bot_" .. name:gsub("[^%w]", "")
	model:SetAttribute("DisplayName", name)
	model:SetAttribute("Overall", overall)
	if card then
		model:SetAttribute("CardId", tostring(card.id or card.name))
	end
	Persona.set(
		model,
		if card
			then Persona.fromCard(card)
			else Persona.fromCard({
				name = name,
				position = ({ "PG", "SG", "SF", "PF", "C" })[math.random(5)],
				overall = overall,
			})
	)
	local hum = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	hum.DisplayName = if card then string.format("%s · %s %d", name, tostring(card.position or ""), overall) else name
	hum.WalkSpeed = 15.5 + 3 * skillOf(model)
	hum.BreakJointsOnDeath = false
	Characters.addBot(model, team)
	Characters.decorate(model, team)

	local spawnPos = Config.SPAWNS[team] + Vector3.new(math.random(-6, 6), 4, math.random(-10, 10))
	model:PivotTo(CFrame.new(spawnPos))
	model.Parent = workspace
	local root = Characters.root(model) :: BasePart
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	table.insert(teams[team], model)

	task.spawn(function()
		while model.Parent do
			task.wait(0.15 + math.random() * 0.05)
			if hum.Health > 0 and root.Parent then
				local ok, err = pcall(think, model, hum, root)
				if not ok then
					warn("[Bot] " .. tostring(err))
				end
			end
		end
	end)
	return model
end

local function removeBot(team: string)
	local model = table.remove(teams[team])
	if model then
		Characters.removeBot(model)
		model:Destroy()
	end
end

-- Studio debug: forces this many bots per team when set.
BotService.override = nil :: number?

function BotService.list(team: string): { Model }
	return teams[team]
end

-- Uses these Best Team cards (or street ballers when nil) for the team's bots.
-- Changing the lineup swaps the current bots for the new cards.
function BotService.setLineup(team: string, cards: { any }?)
	local key = if cards then HttpService:JSONEncode(cards) else ""
	if key == lineupKeys[team] then
		return
	end
	lineupKeys[team] = key
	lineups[team] = cards
	while #teams[team] > 0 do
		removeBot(team)
	end
end

-- Keeps exactly `count` bots on `team`.
function BotService.setCount(team: string, count: number)
	while #teams[team] < count do
		spawnBot(team)
	end
	while #teams[team] > count do
		removeBot(team)
	end
end

-- Sends every bot back to its team's side.
function BotService.resetPositions()
	for team, list in teams do
		for _, model in list do
			model:SetAttribute("StunnedUntil", nil)
			model:SetAttribute("Dunking", nil)
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
			model:PivotTo(CFrame.new(Config.SPAWNS[team] + Vector3.new(math.random(-6, 6), 4, math.random(-10, 10))))
		end
	end
end

return BotService
