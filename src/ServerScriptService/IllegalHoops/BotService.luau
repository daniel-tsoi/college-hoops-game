-- Bots fill empty spots on every court. When a team has a human with a saved
-- Best Team, its bots are those cards: same names, and a higher OVR plays better.
-- Bots move the ball (lots of passing), get open, guard their man, reach for
-- steals and time blocks.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Courts = require(Shared.Courts)
local Characters = require(script.Parent.Characters)
local BallService = require(script.Parent.BallService)
local CombatService = require(script.Parent.CombatService)
local Persona = require(script.Parent.Persona)
local AbilityService = require(script.Parent.AbilityService)
local ItemService = require(script.Parent.ItemService)
local MoveService = require(script.Parent.MoveService)

local BotService = {}

-- Set by MatchService so bots stand still between games.
BotService.getPhase = function(_court: string): string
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
	"Swish",
	"Glass Cleaner",
	"Pick Pocket",
	"Lefty",
	"Splash",
	"Hops",
	"Boxout Bob",
	"Fadeaway Fred",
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

type Squad = { bots: { Model }, lineup: { any }?, key: string }
local squads: { [string]: { [string]: Squad } } = {}
for _, court in Courts.LIST do
	squads[court.id] = {
		Red = { bots = {}, lineup = nil, key = "" },
		Blue = { bots = {}, lineup = nil, key = "" },
	}
end

local spots: { [Model]: Vector3 } = setmetatable({}, { __mode = "k" }) :: any
local caughtAt: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function usedNames(): { [string]: boolean }
	local used = {}
	for _, teams in squads do
		for _, squad in teams do
			for _, m in squad.bots do
				used[m:GetAttribute("DisplayName")] = true
			end
		end
	end
	return used
end

-- 0 (OVR 60 or lower) .. 1 (OVR 105+)
local function skillOf(model: Model): number
	return math.clamp(((model:GetAttribute("Overall") or STREET_OVERALL) - 60) / 45, 0, 1)
end

-- Next Best Team card not already on the court for this team, best first.
local function pickCard(squad: Squad): any?
	local cards = squad.lineup
	if not cards then
		return nil
	end
	local used = {}
	for _, m in squad.bots do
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

local function flatDist(a: Vector3, b: Vector3): number
	return ((a - b) * FLAT).Magnitude
end

-- How open a spot is: distance to the nearest enemy.
local function openness(team: string, pos: Vector3, court: string): number
	local enemies = Characters.enemiesNear(team, pos, 40, court)
	local e = enemies[1]
	local r = e and Characters.root(e)
	return if r then flatDist(r.Position, pos) else 40
end

-- The best teammate to pass to: open, and ideally closer to the rim.
local function bestOutlet(model: Model, team: string, court: string, rim: Vector3, me: Vector3): BasePart?
	local best, bestScore = nil, -math.huge
	local myDist = flatDist(rim, me)
	for _, mate in Characters.list(court) do
		local r = Characters.root(mate)
		if mate ~= model and r and Characters.teamOf(mate) == team and not Characters.isStunned(mate) then
			local d = flatDist(r.Position, me)
			if d > 6 and d < 80 then
				local open = math.min(openness(team, r.Position, court), 16)
				local closer = myDist - flatDist(rim, r.Position)
				-- Human teammates get the ball a bit more (they asked for it).
				local human = if Characters.playerOf(mate) then 4 else 0
				local score = open * 1.4 + closer * 0.35 + human - d * 0.05
				if score > bestScore then
					best, bestScore = r, score
				end
			end
		end
	end
	return best
end

local function think(model: Model, hum: Humanoid, root: BasePart)
	if Characters.isStunned(model) or model:GetAttribute("Dunking") or model:GetAttribute("DebugFrozen") then
		return
	end
	local courtId = model:GetAttribute("Court") :: string
	local court = Courts.get(courtId)
	if not court then
		return
	end
	local phase = BotService.getPhase(courtId)
	if phase == "Ended" or phase == "Waiting" or phase == "Queue" then
		hum:MoveTo(root.Position)
		model:SetAttribute("Guarding", nil)
		return
	end

	local team = model:GetAttribute("Team") :: string
	local skill = skillOf(model)

	-- Speed: card speed, plus Rocket Sneakers / Turbo / Legend Mode; slower in guard stance.
	local speed = 15.5 + 2 * skill + 2.5 * Persona.factor(model, "speed")
	if Characters.active(model, "RocketUntil") then
		speed = 36
	elseif Characters.active(model, "TurboUntil") then
		speed = math.max(speed, 29)
	end
	if model:GetAttribute("Guarding") then
		speed *= Config.GUARD_SPEED
	end
	if Characters.active(model, "ReachUntil") then
		speed *= 0.55
	end
	if model:GetAttribute("Inbounding") then
		speed = 0
	end
	hum.WalkSpeed = speed

	local rim = Courts.rimFor(court, team)
	local rimFlat = Vector3.new(rim.X, root.Position.Y, rim.Z)
	local toCenter = Courts.towardCenter(court, rim)
	local me = root.Position
	local holder = BallService.getHolder(courtId)
	local enemies = Characters.enemiesNear(team, me, 14, courtId)
	local nearest = enemies[1]
	local nearestDist = if nearest then flatDist((Characters.root(nearest) :: BasePart).Position, me) else math.huge

	-- Signature ability at 100%.
	if AbilityService.get(model) >= 100 and not model:GetAttribute("Inbounding") then
		local id = AbilityService.abilityFor(model).id
		local want = if id == "Ankles" or id == "Quake"
			then #enemies >= 2 or (holder and holder ~= model and nearestDist < 9)
			else holder == model
		if want then
			AbilityService.activate(model)
			return
		end
	end

	-- Mystery box item.
	local item = ItemService.itemOf(model)
	if item and not model:GetAttribute("Inbounding") then
		local enemyHolder = holder and holder ~= model and Characters.teamOf(holder) ~= team
		local hroot = enemyHolder and Characters.root(holder :: Model)
		local holderDist = if hroot then flatDist(hroot.Position, me) else math.huge
		local use = false
		if item == "Rocket" or item == "Bubble" then
			use = holder == model and (nearestDist < 10 or math.random() < 0.05)
		elseif item == "Giant" then
			use = nearestDist < 8
		elseif item == "Freeze" then
			use = enemyHolder and holderDist < 35
		elseif item == "Thunder" then
			use = #Characters.enemiesNear(team, me, 15, courtId) >= 2 or (enemyHolder and holderDist < 12)
		elseif item == "Magnet" then
			use = enemyHolder and holderDist < 30
				or (holder == nil and (BallService.position(courtId) - me).Magnitude > 20)
		elseif item == "Banana" then
			use = nearestDist < 12 or math.random() < 0.02
		end
		if use and ItemService.use(model) then
			return
		end
	end

	if holder == model then
		model:SetAttribute("Guarding", nil)
		caughtAt[model] = caughtAt[model] or os.clock()
		local held = os.clock() - (caughtAt[model] :: number)
		local dist = flatDist(rimFlat, me)

		-- Inbound: look for the open man, then throw it in.
		if model:GetAttribute("Inbounding") then
			if held > 0.7 + math.random() * 1.2 then
				local outlet = bestOutlet(model, team, courtId, rim, me)
				if outlet then
					BallService.pass(model, outlet.Position - me)
				end
			end
			return
		end

		-- Half court after a change of possession: take it back past the arc first.
		if BallService.needsClear(courtId) == team then
			local out = rimFlat + toCenter * (Config.THREE_RADIUS + 5)
			hum:MoveTo(out + Vector3.new(0, 0, math.sin(os.clock() + me.X) * 8))
			if nearestDist < 4 and math.random() < 0.08 then
				local outlet = bestOutlet(model, team, courtId, rim, me)
				if outlet then
					BallService.pass(model, outlet.Position - me)
				end
			end
			return
		end

		-- Dribble moves when someone is in the way.
		if
			nearestDist < 7
			and MoveService.cooldownLeft(model) <= 0
			and math.random() < 0.1 + 0.15 * Persona.factor(model, "dribbling")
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

		-- Move the ball. Pass when pressured or when someone is open closer in.
		local outlet = held > 0.6 and bestOutlet(model, team, courtId, rim, me)
		if outlet then
			local outletOpen = openness(team, outlet.Position, courtId)
			local outletCloser = flatDist(rim, outlet.Position) < dist - 6
			local pressure = nearestDist < 6
			local chance = 0.05
			if pressure then
				chance += 0.22
			end
			if outletOpen > 9 and outletCloser then
				chance += 0.2
			end
			if held > 3 then
				chance += 0.15 -- don't be a ball hog
			end
			if math.random() < chance then
				BallService.pass(model, outlet.Position - me)
				return
			end
		end

		local openShot = nearestDist > 7
		if dist < 26 and ((openShot and math.random() < 0.09) or (nearestDist < 5 and math.random() < 0.12)) then
			-- Better cards release closer to the sweet spot.
			local spread = (0.75 - 0.55 * skill) * 0.7 -- scaled to the tighter meter
			BallService.shoot(model, Config.SWEET_SPOT + (math.random() - 0.5) * spread)
			return
		end
		if nearestDist < 4 and math.random() < 0.1 then
			CombatService.shove(model) -- stiff arm
		end
		-- Drive at the rim, weaving a little.
		local weave = Vector3.new(0, 0, math.sin(os.clock() * 1.5 + me.X) * 4)
		hum:MoveTo(rimFlat + toCenter * 4 + weave)
		return
	end
	caughtAt[model] = nil

	if holder == nil then
		model:SetAttribute("Guarding", nil)
		-- Loose ball: the two closest on each team chase it; the rest spread out.
		local ballPos = BallService.position(courtId)
		local rank = 0
		local myD = flatDist(ballPos, me)
		for _, m in Characters.list(courtId) do
			local r = Characters.root(m)
			if m ~= model and r and Characters.teamOf(m) == team and flatDist(ballPos, r.Position) < myD then
				rank += 1
			end
		end
		if rank < 2 then
			hum:MoveTo(ballPos)
		else
			hum:MoveTo(rimFlat + toCenter * 18)
		end
		return
	end

	local hroot = Characters.root(holder)
	if not hroot then
		return
	end

	if Characters.teamOf(holder) == team then
		model:SetAttribute("Guarding", nil)
		-- Grab a mystery box on the way if there's one nearby.
		local box = not item and ItemService.nearestBox(me, 20, courtId)
		if box then
			hum:MoveTo(box.Position)
			return
		end
		-- Get open: a spot around the arc / in the corner, away from defenders,
		-- and away from the ball handler so the floor is spaced.
		local spot = spots[model]
		if not spot or math.random() < 0.03 or flatDist(spot, hroot.Position) < 10 then
			local bestSpot, bestScore = nil, -math.huge
			for _ = 1, 6 do
				local angle = math.rad(math.random(-80, 80))
				local radius = math.random(10, 25)
				local dir = CFrame.Angles(0, angle, 0):VectorToWorldSpace(toCenter)
				local cand = rimFlat + dir * radius
				if Courts.inBounds(court, cand, -3) then
					local score = openness(team, cand, courtId) + flatDist(cand, hroot.Position) * 0.2
					if score > bestScore then
						bestSpot, bestScore = cand, score
					end
				end
			end
			spot = bestSpot or (rimFlat + toCenter * 15)
			spots[model] = spot
		end
		hum:MoveTo(spot :: Vector3)
		return
	end

	-- Defense. The closest defender pressures the ball; everyone else marks a man.
	local defendRim = Courts.defendRim(court, team)
	local hd = flatDist(hroot.Position, me)
	local onBall = true
	for _, m in Characters.list(courtId) do
		local r = Characters.root(m)
		if m ~= model and r and Characters.teamOf(m) == team and flatDist(r.Position, hroot.Position) < hd - 1 then
			onBall = false
			break
		end
	end

	if onBall then
		-- Stay between the ball and our rim, in guard stance when close.
		local toRim = (defendRim - hroot.Position) * FLAT
		local spot = hroot.Position + (if toRim.Magnitude > 0.1 then toRim.Unit else toCenter) * 3
		hum:MoveTo(spot)
		model:SetAttribute("Guarding", if hd < 12 then true else nil)
		local def = Persona.factor(model, "defense")
		if hd < Config.STEAL_RANGE and math.random() < 0.06 + 0.06 * def then
			BallService.steal(model)
		elseif hd < 6 and math.random() < 0.06 then
			CombatService.shove(model)
		elseif hd > 5 and hd < 10 and math.random() < 0.03 then
			CombatService.tackle(model, hroot.Position - me)
		end
	else
		model:SetAttribute("Guarding", nil)
		-- Mark the nearest attacker who isn't the ball, on the rim side; jump passing lanes.
		local mark, markD = nil, math.huge
		for _, e in Characters.list(courtId) do
			local r = Characters.root(e)
			if e ~= holder and r and Characters.teamOf(e) ~= team then
				local d = flatDist(r.Position, me)
				if d < markD then
					mark, markD = r, d
				end
			end
		end
		if mark then
			local toRim = (defendRim - mark.Position) * FLAT
			local lane = (hroot.Position - mark.Position) * FLAT
			local spot = mark.Position
				+ (if toRim.Magnitude > 0.1 then toRim.Unit else toCenter) * 4
				+ (if lane.Magnitude > 0.1 then lane.Unit else Vector3.zero) * 2
			hum:MoveTo(spot)
		else
			hum:MoveTo(Vector3.new(defendRim.X, me.Y, defendRim.Z) + Courts.towardCenter(court, defendRim) * 10)
		end
	end
end

-- A shot went up: nearby bot defenders try to time a block.
BallService.onShot = function(courtId: string, shooter: Model, kind: string)
	local sroot = Characters.root(shooter)
	if not sroot then
		return
	end
	for _, d in Characters.enemiesNear(Characters.teamOf(shooter), sroot.Position, Config.BLOCK_RANGE, courtId) do
		if Characters.isBot(d) and not Characters.isStunned(d) then
			local chance = 0.25 + 0.35 * Persona.factor(d, "defense")
			if math.random() < chance then
				local delay = if kind == "dunk" then 0.12 + math.random() * 0.3 else math.random() * 0.3
				task.delay(delay, function()
					if d.Parent then
						BallService.block(d)
					end
				end)
			end
		end
	end
end

local function spawnPoint(court: Courts.Court, team: string): CFrame
	local base = court.spawns[team]
	local rim = Courts.rimFor(court, team)
	local spread = if court.kind == "half" then 4 else 8
	local pos = base + Vector3.new(math.random(-4, 4), 4, math.random(-spread, spread))
	return CFrame.lookAt(pos, Vector3.new(rim.X, pos.Y, rim.Z))
end
BotService.spawnPoint = spawnPoint

local function spawnBot(courtId: string, team: string): Model
	local court = Courts.get(courtId) :: Courts.Court
	local squad = squads[courtId][team]
	local desc = Instance.new("HumanoidDescription")
	local skin = SKIN[math.random(#SKIN)]
	desc.HeadColor = skin
	desc.LeftArmColor = skin
	desc.RightArmColor = skin
	desc.TorsoColor = Config.TEAMS[team].color
	desc.LeftLegColor = Color3.fromRGB(30, 30, 34)
	desc.RightLegColor = Color3.fromRGB(30, 30, 34)

	local model = Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	local card = pickCard(squad)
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
	Characters.addBot(model, team, courtId)
	Characters.decorate(model, team)

	model:PivotTo(spawnPoint(court, team))
	model.Parent = Characters.botFolder
	local root = Characters.root(model) :: BasePart
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	table.insert(squad.bots, model)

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

local function removeBot(courtId: string, team: string)
	local model = table.remove(squads[courtId][team].bots)
	if model then
		Characters.removeBot(model)
		model:Destroy()
	end
end

-- Studio debug: forces this many bots per team when set.
BotService.override = nil :: number?

function BotService.list(courtId: string, team: string): { Model }
	return squads[courtId][team].bots
end

-- Uses these Best Team cards (or street ballers when nil) for the team's bots.
-- Changing the lineup swaps the current bots for the new cards.
function BotService.setLineup(courtId: string, team: string, cards: { any }?)
	local squad = squads[courtId][team]
	local key = if cards then HttpService:JSONEncode(cards) else ""
	if key == squad.key then
		return
	end
	squad.key = key
	squad.lineup = cards
	while #squad.bots > 0 do
		removeBot(courtId, team)
	end
end

-- Keeps exactly `count` bots on `team`.
function BotService.setCount(courtId: string, team: string, count: number)
	local squad = squads[courtId][team]
	while #squad.bots < count do
		spawnBot(courtId, team)
	end
	while #squad.bots > count do
		removeBot(courtId, team)
	end
end

-- Sends every bot on the court back to its team's side.
function BotService.resetPositions(courtId: string)
	local court = Courts.get(courtId) :: Courts.Court
	for team, squad in squads[courtId] do
		for _, model in squad.bots do
			model:SetAttribute("StunnedUntil", nil)
			model:SetAttribute("Dunking", nil)
			model:SetAttribute("Guarding", nil)
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
			model:PivotTo(spawnPoint(court, team))
		end
	end
end

return BotService
