-- Mystery boxes: "?" crates pop up around the court. Run through one to grab a
-- random item (teams that are losing roll the comeback items more often), then
-- press T to use it. One item at a time.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Items = require(Shared.Items)
local Courts = require(Shared.Courts)
local Characters = require(script.Parent.Characters)
local BallService = require(script.Parent.BallService)

local ItemService = {}

-- Set by MatchService (per court).
ItemService.getPhase = function(_court: string): string
	return "Playing"
end
ItemService.getScore = function(_court: string, _team: string): number
	return 0
end

local FLAT = Vector3.new(1, 0, 1)
local rng = Random.new()
local folder: Folder
local peels: { [BasePart]: string } = {} -- peel -> team that dropped it

local function ownerOf(model: Model): Instance
	return Players:GetPlayerFromCharacter(model) or model
end

function ItemService.itemOf(model: Model): string?
	return ownerOf(model):GetAttribute("HoopsItem")
end

local function setItem(model: Model, id: string?)
	ownerOf(model):SetAttribute("HoopsItem", id)
end

function ItemService.clear(owner: Instance)
	owner:SetAttribute("HoopsItem", nil)
end

--------------------------------------------------------------------------------
-- Boxes
--------------------------------------------------------------------------------

local function spawnBox(courtId: string)
	local court = Courts.get(courtId)
	if not court then
		return
	end
	local hx = court.length / 2 - Courts.HOOP_IN - 8
	local hz = court.width / 2 - 5
	local pos = court.origin + Vector3.new(rng:NextNumber(-hx, hx), Config.FLOOR_Y + 2.4, rng:NextNumber(-hz, hz))
	local box = Instance.new("Part")
	box.Name = "MysteryBox"
	box.Size = Vector3.new(3, 3, 3)
	box.Anchored = true
	box.CanCollide = false
	box.CanQuery = false
	box.Material = Enum.Material.Neon
	box.Color = Color3.fromRGB(255, 170, 40)
	box.Transparency = 0.15
	box.CFrame = CFrame.new(pos) * CFrame.Angles(math.rad(20), 0, math.rad(20))
	local light = Instance.new("PointLight")
	light.Color = box.Color
	light.Range = 10
	light.Brightness = 2
	light.Parent = box
	local tag = Instance.new("BillboardGui")
	tag.Size = UDim2.fromOffset(46, 46)
	tag.StudsOffset = Vector3.new(0, 3.4, 0) -- above the glowing crate, not inside it
	tag.MaxDistance = 140
	tag.AlwaysOnTop = false
	tag.LightInfluence = 0
	tag.Parent = box
	local q = Instance.new("TextLabel")
	q.Size = UDim2.fromScale(1, 1)
	q.BackgroundTransparency = 1
	q.Text = "?"
	q.Font = Enum.Font.GothamBlack
	q.TextScaled = true
	q.TextColor3 = Color3.new(1, 1, 1)
	q.Parent = tag
	local s = Instance.new("UIStroke")
	s.Thickness = 3
	s.Color = Color3.fromRGB(60, 30, 0)
	s.Parent = q
	box:SetAttribute("Court", courtId)
	box.Parent = folder
	Remotes.Effect:FireAllClients("boxSpawn", pos)
end

local function deficitOf(model: Model): number
	local team = Characters.teamOf(model)
	local court = Characters.courtOf(model)
	if not team or not court then
		return 0
	end
	return ItemService.getScore(court, Config.otherTeam(team)) - ItemService.getScore(court, team)
end

local function grab(model: Model, box: BasePart)
	local item = Items.roll(deficitOf(model), rng)
	box:Destroy()
	setItem(model, item.id)
	local player = Characters.playerOf(model)
	if player then
		Remotes.Effect:FireClient(player, "gotItem", box.Position, item.id)
	end
	Remotes.Effect:FireAllClients("boxOpen", box.Position, item.id)
end

--------------------------------------------------------------------------------
-- Using items
--------------------------------------------------------------------------------

local function facingEnemy(model: Model, range: number): Model?
	local root = Characters.root(model)
	if not root then
		return nil
	end
	local look = root.CFrame.LookVector * FLAT
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(1, 0, 0)
	local best, bestScore = nil, -math.huge
	for _, enemy in Characters.enemiesNear(Characters.teamOf(model), root.Position, range, Characters.courtOf(model)) do
		local eroot = Characters.root(enemy) :: BasePart
		local offset = (eroot.Position - root.Position) * FLAT
		local d = offset.Magnitude
		local dot = if d > 0.1 then offset.Unit:Dot(look) else 1
		-- Prefer the ball carrier, then whoever is in front and close.
		local score = dot * 2 - d / range + (if enemy:GetAttribute("HasBall") then 1.5 else 0)
		if (dot > 0.3 or d < 10) and score > bestScore then
			best, bestScore = enemy, score
		end
	end
	return best
end

local function timedVisual(model: Model, name: string, seconds: number, build: (BasePart) -> Instance)
	local root = Characters.root(model)
	if not root then
		return
	end
	local old = model:FindFirstChild(name, true)
	if old then
		old:Destroy()
	end
	local thing = build(root)
	thing.Name = name
	task.delay(seconds, function()
		thing:Destroy()
	end)
end

local USE = {}

function USE.Rocket(model: Model): boolean
	Characters.setFor(model, "RocketUntil", 5)
	timedVisual(model, "RocketFlames", 5, function(root)
		local e = Instance.new("ParticleEmitter")
		e.Color = ColorSequence.new(Color3.fromRGB(255, 160, 40), Color3.fromRGB(255, 60, 20))
		e.LightEmission = 1
		e.Size = NumberSequence.new(0.8, 0)
		e.Lifetime = NumberRange.new(0.3, 0.5)
		e.Rate = 60
		e.Speed = NumberRange.new(2, 4)
		e.EmissionDirection = Enum.NormalId.Bottom
		e.Parent = root
		return e
	end)
	return true
end

function USE.Freeze(model: Model): boolean
	local target = facingEnemy(model, 45)
	local root = Characters.root(model) :: BasePart
	if not target then
		Remotes.Effect:FireAllClients("freezeMiss", root.Position + root.CFrame.LookVector * 10)
		return true
	end
	if Characters.isImmune(target) then
		Remotes.Effect:FireAllClients("blocked", (Characters.root(target) :: BasePart).Position)
		return true
	end
	Characters.stun(target, 2.6)
	Characters.setFor(target, "FrozenUntil", 2.6)
	BallService.strip(target)
	Characters.hit(model, target, "freeze")
	timedVisual(target, "FrozenIce", 2.6, function(troot)
		local ice = Instance.new("Highlight")
		ice.FillColor = Color3.fromRGB(150, 230, 255)
		ice.OutlineColor = Color3.new(1, 1, 1)
		ice.FillTransparency = 0.25
		ice.Parent = troot.Parent
		return ice
	end)
	Remotes.Effect:FireAllClients("freeze", (Characters.root(target) :: BasePart).Position, root.Position)
	Characters.feed(
		Characters.displayName(model) .. " froze " .. Characters.displayName(target),
		Color3.fromRGB(120, 220, 255)
	)
	return true
end

function USE.Banana(model: Model): boolean
	local root = Characters.root(model) :: BasePart
	local team = Characters.teamOf(model) :: string
	local back = -(root.CFrame.LookVector * FLAT)
	back = if back.Magnitude > 0.01 then back.Unit else Vector3.new(1, 0, 0)
	local peel = Instance.new("Part")
	peel.Name = "BananaPeel"
	peel.Size = Vector3.new(2.2, 0.3, 1.2)
	peel.Anchored = true
	peel.CanCollide = false
	peel.CanQuery = false
	peel.Color = Color3.fromRGB(255, 225, 60)
	peel.Material = Enum.Material.SmoothPlastic
	local court = Courts.get(Characters.courtOf(model))
	local floor = (if court then Courts.floorY(court) else root.Position.Y - 3) + 0.15
	peel.CFrame = CFrame.new(Vector3.new(root.Position.X, floor, root.Position.Z) + back * 3)
		* CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	peel:SetAttribute("Court", Characters.courtOf(model))
	peel.Parent = folder
	peels[peel] = team
	task.delay(25, function()
		peels[peel] = nil
		peel:Destroy()
	end)
	return true
end

function USE.Magnet(model: Model): boolean
	local root = Characters.root(model) :: BasePart
	local court = Characters.courtOf(model)
	local holder = BallService.getHolder(court)
	if holder == model then
		return false -- keep it for later
	end
	local ballPos = BallService.position(court)
	local d = (ballPos - root.Position).Magnitude
	if holder and Characters.teamOf(holder) == Characters.teamOf(model) then
		return false
	end
	if d > 50 or BallService.isFrozen(court) then
		Remotes.Effect:FireAllClients("freezeMiss", root.Position)
		return true
	end
	if holder then
		Characters.hit(model, holder, "steal")
		Characters.feed(
			Characters.displayName(model) .. " magnet-stole from " .. Characters.displayName(holder),
			Color3.fromRGB(230, 60, 90)
		)
	end
	Remotes.Effect:FireAllClients("magnet", ballPos, root.Position)
	BallService.giveTo(model)
	return true
end

function USE.Bubble(model: Model): boolean
	Characters.setFor(model, "BubbleUntil", 6)
	timedVisual(model, "Bubble", 6, function(root)
		local bubble = Instance.new("Part")
		bubble.Shape = Enum.PartType.Ball
		bubble.Size = Vector3.one * 8
		bubble.Material = Enum.Material.ForceField
		bubble.Color = Color3.fromRGB(160, 140, 255)
		bubble.CanCollide = false
		bubble.CanQuery = false
		bubble.CanTouch = false
		bubble.Massless = true
		bubble.CFrame = root.CFrame
		bubble.CollisionGroup = "IllegalHoopsAthletes"
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = bubble
		weld.Parent = bubble
		bubble.Parent = root.Parent
		return bubble
	end)
	return true
end

function USE.Thunder(model: Model): boolean
	local root = Characters.root(model) :: BasePart
	local count = 0
	for _, enemy in Characters.enemiesNear(Characters.teamOf(model), root.Position, 17, Characters.courtOf(model)) do
		local eroot = Characters.root(enemy) :: BasePart
		local dir = (eroot.Position - root.Position) * FLAT
		dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(1, 0, 0)
		if Characters.knockback(enemy, dir * 60 + Vector3.new(0, 35, 0), 1.7) then
			count += 1
			Characters.hit(model, enemy, "thunder")
		end
	end
	Remotes.Effect:FireAllClients("thunder", root.Position)
	if count >= 2 then
		Characters.feed(Characters.displayName(model) .. "'s Thunder Clap hit " .. count, Color3.fromRGB(255, 255, 140))
	end
	return true
end

function USE.Giant(model: Model): boolean
	if Characters.active(model, "GiantUntil") then
		return false
	end
	local ok, base = pcall(function()
		return model:GetScale()
	end)
	if not ok then
		return false
	end
	pcall(function()
		model:ScaleTo(base * 1.6)
	end)
	Characters.setFor(model, "GiantUntil", 8)
	Remotes.Effect:FireAllClients("giant", (Characters.root(model) :: BasePart).Position)
	task.delay(8, function()
		if model.Parent then
			pcall(function()
				model:ScaleTo(base)
			end)
		end
	end)
	return true
end

function ItemService.use(model: Model): boolean
	local id = ItemService.itemOf(model)
	if not id or not USE[id] or not Characters.alive(model) then
		return false
	end
	if Characters.isStunned(model) and id ~= "Bubble" then
		return false
	end
	local used = USE[id](model)
	if used then
		setItem(model, nil)
		local root = Characters.root(model)
		Remotes.Effect:FireAllClients("useItem", if root then root.Position else Vector3.zero, id)
	end
	return used
end

-- Nearest box to `pos` within `range` (bots go grab them).
function ItemService.nearestBox(pos: Vector3, range: number, court: string?): BasePart?
	local best, bestD = nil, range
	for _, box in folder:GetChildren() do
		if box.Name == "MysteryBox" and box:IsA("BasePart") and box:GetAttribute("Court") == court then
			local d = ((box.Position - pos) * FLAT).Magnitude
			if d < bestD then
				best, bestD = box, d
			end
		end
	end
	return best
end

ItemService.spawnBox = spawnBox

function ItemService.clearBoxes(court: string)
	for _, child in folder:GetChildren() do
		if child:GetAttribute("Court") == court then
			peels[child :: BasePart] = nil
			child:Destroy()
		end
	end
end

function ItemService.init()
	folder = Instance.new("Folder")
	folder.Name = "IllegalHoopsBoxes"
	folder.Parent = workspace

	task.spawn(function()
		while true do
			task.wait(Config.BOX_RESPAWN + rng:NextNumber(0, 4))
			for _, court in Courts.LIST do
				local phase = ItemService.getPhase(court.id)
				if phase == "Playing" or phase == "Overtime" or phase == "Intermission" then
					local count = 0
					for _, child in folder:GetChildren() do
						if child.Name == "MysteryBox" and child:GetAttribute("Court") == court.id then
							count += 1
						end
					end
					if count < court.boxes then
						spawnBox(court.id)
					end
				end
			end
		end
	end)

	RunService.Heartbeat:Connect(function()
		local athletes = Characters.list()
		if #athletes == 0 then
			return
		end
		for _, box in folder:GetChildren() do
			if box.Name == "MysteryBox" and box:IsA("BasePart") and box.Parent then
				for _, model in athletes do
					local root = Characters.root(model)
					if
						root
						and (root.Position - box.Position).Magnitude < 4.2
						and not ItemService.itemOf(model)
						and Characters.courtOf(model) == box:GetAttribute("Court")
					then
						grab(model, box)
						break
					end
				end
			end
		end
		for peel, team in peels do
			for _, model in athletes do
				local root = Characters.root(model)
				if
					root
					and Characters.teamOf(model) ~= team
					and ((root.Position - peel.Position) * FLAT).Magnitude < 2.4
				then
					peels[peel] = nil
					local fwd = root.AssemblyLinearVelocity * FLAT
					fwd = if fwd.Magnitude > 1 then fwd.Unit else root.CFrame.LookVector
					Characters.knockback(model, fwd * 30 + Vector3.new(0, 40, 0), 1.9)
					Remotes.Effect:FireAllClients("slip", peel.Position)
					Characters.feed(
						Characters.displayName(model) .. " slipped on a banana peel",
						Color3.fromRGB(255, 225, 60)
					)
					peel:Destroy()
					break
				end
			end
		end
	end)
end

return ItemService
