-- Client: draws a score effect at the rim. Every bucket gets the basic burst;
-- an equipped effect (Common..Mythical, see ScoreFx) adds its own show on top.
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local ScoreFx = require(script.Parent.ScoreFx)

local Player = {}

local function new(className: string, props: { [string]: any }): any
	local obj = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(obj :: any)[k] = v
		end
	end
	obj.Parent = props.Parent
	return obj
end

local function anchor(pos: Vector3, life: number): Part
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
	Debris:AddItem(p, life)
	return p
end

local function emit(pos: Vector3, props: { [string]: any }, count: number, life: number?)
	local p = anchor(pos, life or 3)
	props.Rate = 0
	props.Parent = p
	local e = new("ParticleEmitter", props)
	e:Emit(count)
	return e
end

local function neonPart(props: { [string]: any }, life: number): Part
	props.Anchored = true
	props.CanCollide = false
	props.CanQuery = false
	props.CanTouch = false
	props.Material = props.Material or Enum.Material.Neon
	props.Parent = workspace
	local p = new("Part", props)
	Debris:AddItem(p, life)
	return p
end

local function floorRing(center: Vector3, color: Color3, radius: number, time: number, thickness: number?)
	local r = neonPart({
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = 0.1,
		Size = Vector3.new(thickness or 0.3, 2, 2),
		CFrame = CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90)),
	}, time + 0.1)
	TweenService:Create(r, TweenInfo.new(time, Enum.EasingStyle.Quad), {
		Size = Vector3.new(thickness or 0.3, radius * 2, radius * 2),
		Transparency = 1,
	}):Play()
end

local function sparks(pos: Vector3, color: Color3, count: number, speed: number)
	emit(pos, {
		Color = ColorSequence.new(color),
		LightEmission = 0.8,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) }),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = Vector2.new(180, 180),
		Lifetime = NumberRange.new(0.4, 0.9),
		Drag = 3,
	}, count, 1.5)
end

local function bolt(top: Vector3, bottom: Vector3, color: Color3)
	local points = { top }
	local segs = 7
	for i = 1, segs - 1 do
		local a = top:Lerp(bottom, i / segs)
		table.insert(points, a + Vector3.new(math.random(-25, 25) / 10, 0, math.random(-25, 25) / 10))
	end
	table.insert(points, bottom)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local seg = neonPart({
			Color = color,
			Size = Vector3.new(0.35, 0.35, (b - a).Magnitude),
			CFrame = CFrame.lookAt((a + b) / 2, b),
		}, 0.5)
		TweenService:Create(seg, TweenInfo.new(0.4), { Transparency = 1 }):Play()
	end
end

local SHOWS: { [string]: (Vector3, Color3, number, Model?) -> () } = {}

SHOWS.Spark = function(rim, team)
	sparks(rim, Color3.fromRGB(255, 220, 90), 70, 26)
	sparks(rim, team, 30, 14)
end

SHOWS.Swish = function(rim)
	for i = 0, 2 do
		task.delay(i * 0.12, function()
			local r = neonPart({
				Shape = Enum.PartType.Cylinder,
				Color = Color3.new(1, 1, 1),
				Transparency = 0.2,
				Size = Vector3.new(0.15, 5, 5),
				CFrame = CFrame.new(rim) * CFrame.Angles(0, 0, math.rad(90)),
			}, 0.8)
			TweenService:Create(r, TweenInfo.new(0.6), {
				CFrame = CFrame.new(rim - Vector3.new(0, 5, 0)) * CFrame.Angles(0, 0, math.rad(90)),
				Size = Vector3.new(0.15, 1.5, 1.5),
				Transparency = 1,
			}):Play()
		end)
	end
end

SHOWS.Confetti = function(rim, team)
	emit(rim + Vector3.new(0, 2, 0), {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, team),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 230, 80)),
			ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
		}),
		Size = NumberSequence.new(0.35),
		Speed = NumberRange.new(25, 45),
		SpreadAngle = Vector2.new(60, 60),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -30, 0),
		Lifetime = NumberRange.new(1.5, 2.5),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-300, 300),
		Drag = 1.5,
		Shape = Enum.ParticleEmitterShape.Box,
	}, 180, 3)
end

SHOWS.Splash = function(rim, _team, floorY)
	local water = Color3.fromRGB(80, 180, 255)
	emit(rim, {
		Color = ColorSequence.new(water, Color3.new(1, 1, 1)),
		LightEmission = 0.3,
		Transparency = NumberSequence.new(0.1, 1),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0.2) }),
		Speed = NumberRange.new(18, 32),
		SpreadAngle = Vector2.new(80, 80),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -60, 0),
		Lifetime = NumberRange.new(0.8, 1.3),
	}, 140, 2)
	floorRing(Vector3.new(rim.X, floorY, rim.Z), water, 14, 0.7, 0.2)
end

SHOWS.NeonRing = function(rim, team, floorY)
	for i = 0, 2 do
		task.delay(i * 0.15, function()
			floorRing(
				Vector3.new(rim.X, floorY + 0.1, rim.Z),
				if i == 1 then Color3.new(1, 1, 1) else team,
				34,
				0.9,
				0.4
			)
		end)
	end
	sparks(rim, team, 60, 30)
end

SHOWS.Lightning = function(rim)
	local yellow = Color3.fromRGB(255, 250, 150)
	for i = 0, 2 do
		task.delay(i * 0.08, function()
			bolt(rim + Vector3.new(math.random(-6, 6), 60, math.random(-6, 6)), rim, yellow)
		end)
	end
	local flash = new("PointLight", { Color = yellow, Range = 60, Brightness = 8, Parent = anchor(rim, 0.6) })
	TweenService:Create(flash, TweenInfo.new(0.5), { Brightness = 0 }):Play()
	sparks(rim, yellow, 80, 35)
end

SHOWS.Inferno = function(rim, _team, floorY)
	local p = anchor(rim, 3)
	new("Fire", {
		Size = 12,
		Heat = 20,
		Color = Color3.fromRGB(255, 90, 20),
		SecondaryColor = Color3.fromRGB(255, 220, 60),
		Parent = p,
	})
	floorRing(Vector3.new(rim.X, floorY + 0.1, rim.Z), Color3.fromRGB(255, 110, 30), 22, 1.1, 0.5)
	emit(rim, {
		Color = ColorSequence.new(Color3.fromRGB(255, 200, 60), Color3.fromRGB(255, 50, 10)),
		LightEmission = 1,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0) }),
		Speed = NumberRange.new(10, 25),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, 25, 0),
		Lifetime = NumberRange.new(0.6, 1.2),
	}, 120, 2.5)
end

SHOWS.Fireworks = function(rim, team)
	local colors = { team, Color3.fromRGB(255, 220, 70), Color3.fromRGB(120, 255, 160), Color3.fromRGB(255, 120, 220) }
	for i = 1, 4 do
		task.delay((i - 1) * 0.25, function()
			local from = rim + Vector3.new(math.random(-12, 12), -8, math.random(-12, 12))
			local top = from + Vector3.new(0, 34 + math.random(0, 12), 0)
			local rocket = neonPart(
				{ Color = Color3.new(1, 1, 1), Size = Vector3.new(0.4, 0.4, 1.2), CFrame = CFrame.lookAt(from, top) },
				1
			)
			TweenService:Create(
				rocket,
				TweenInfo.new(0.5, Enum.EasingStyle.Quad),
				{ CFrame = CFrame.lookAt(top, top + Vector3.yAxis) }
			):Play()
			task.delay(0.5, function()
				sparks(top, colors[i], 120, 40)
			end)
		end)
	end
end

SHOWS.Crown = function(rim, _team, _floorY, scorer)
	local root = scorer and scorer:FindFirstChild("Head") :: BasePart?
	local base = if root then root.Position + Vector3.new(0, 2.6, 0) else rim + Vector3.new(0, 4, 0)
	local gold = Color3.fromRGB(255, 205, 60)
	local parts = {}
	local band = neonPart({
		Shape = Enum.PartType.Cylinder,
		Color = gold,
		Material = Enum.Material.Metal,
		Size = Vector3.new(0.7, 2.4, 2.4),
		CFrame = CFrame.new(base) * CFrame.Angles(0, 0, math.rad(90)),
	}, 3.2)
	table.insert(parts, band)
	for i = 0, 4 do
		local a = i / 5 * math.pi * 2
		local spike = neonPart({
			Color = gold,
			Material = Enum.Material.Metal,
			Size = Vector3.new(0.35, 1, 0.35),
			CFrame = CFrame.new(base + Vector3.new(math.cos(a) * 1.05, 0.7, math.sin(a) * 1.05)),
		}, 3.2)
		table.insert(parts, spike)
	end
	local gem = neonPart(
		{
			Color = Color3.fromRGB(255, 60, 110),
			Size = Vector3.new(0.5, 0.5, 0.5),
			CFrame = CFrame.new(base + Vector3.new(0, 0.2, -1.2)),
		},
		3.2
	)
	table.insert(parts, gem)
	local start = os.clock()
	local conn
	conn = game:GetService("RunService").RenderStepped:Connect(function()
		local t = os.clock() - start
		if t > 3 then
			conn:Disconnect()
			return
		end
		local head = scorer and scorer:FindFirstChild("Head") :: BasePart?
		local at = if head then head.Position + Vector3.new(0, 2.6, 0) else base
		local offset = at - base
		for _, p in parts do
			if p.Parent then
				p.CFrame = CFrame.new(offset) * CFrame.Angles(0, 0, 0) * p.CFrame
			end
		end
		base = at
	end)
	sparks(base, gold, 90, 24)
end

SHOWS.Galaxy = function(rim, team, floorY)
	local purple = Color3.fromRGB(150, 80, 255)
	local orb = neonPart({
		Shape = Enum.PartType.Ball,
		Color = purple,
		Material = Enum.Material.ForceField,
		Size = Vector3.one * 2,
		CFrame = CFrame.new(rim),
	}, 1.6)
	TweenService:Create(orb, TweenInfo.new(1.4, Enum.EasingStyle.Quad), { Size = Vector3.one * 40, Transparency = 1 })
		:Play()
	emit(rim, {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(0.5, purple),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(60, 140, 255)),
		}),
		LightEmission = 1,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 0) }),
		Speed = NumberRange.new(5, 30),
		SpreadAngle = Vector2.new(180, 180),
		Lifetime = NumberRange.new(1, 2.2),
		Drag = 1,
	}, 260, 3)
	floorRing(Vector3.new(rim.X, floorY + 0.1, rim.Z), team, 40, 1.4, 0.5)
end

-- fxId may be nil (no cosmetic): just the basic burst.
function Player.play(fxId: string?, rim: Vector3, team: Color3, floorY: number, scorer: Model?)
	sparks(rim, team, 60, 28)
	sparks(rim, Color3.new(1, 1, 1), 25, 16)
	local show = fxId and SHOWS[fxId]
	if show then
		local ok, err = pcall(show, rim, team, floorY, scorer)
		if not ok then
			warn("[ScoreFx] " .. tostring(err))
		end
	end
end

function Player.rarityOf(fxId: string?): ScoreFx.Rarity?
	local fx = ScoreFx.get(fxId)
	return fx and ScoreFx.RARITIES[fx.rarity]
end

return Player
