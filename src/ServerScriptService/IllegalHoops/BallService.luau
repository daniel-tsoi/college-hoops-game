-- The one ball: possession, dribbling, shooting, passing, dunks and scoring.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)
local Characters = require(script.Parent.Characters)
local Persona = require(script.Parent.Persona)

local BallService = {}

-- Set by MatchService: (team, points, shooter?, kind, rimPos)
BallService.onScored = nil :: ((string, number, Model?, string, Vector3) -> ())?

type Shot = { team: string, points: number, shooter: Model, hoop: string, kind: string }

-- Last dribble move per athlete, so the next shot can be a pull-up / step-back.
local lastMove: { [Model]: { kind: string, at: number } } = setmetatable({}, { __mode = "k" }) :: any
function BallService.noteMove(model: Model, kind: string)
	lastMove[model] = { kind = kind, at = os.clock() }
end

-- Dunk range grows in Legend Mode.
function BallService.dunkRange(model: Model): number
	return if Characters.active(model, "LegendUntil") then Config.DUNK_RANGE * 2.6 else Config.DUNK_RANGE
end

local ball: Part
local holder: Model? = nil
local weld: Weld? = nil
local shot: Shot? = nil
local frozen = false -- no pickups between a bucket and the next tip-off
local noPickup: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local lastPos = Vector3.zero

local FLAT = Vector3.new(1, 0, 1)

local function claimPhysics()
	pcall(function()
		ball:SetNetworkOwner(nil)
	end)
end

-- Velocity that carries the ball from `from` to `to` in `t` seconds.
local function launchVelocity(from: Vector3, to: Vector3, t: number): Vector3
	return (to - from) / t + Vector3.new(0, 0.5 * workspace.Gravity * t, 0)
end

local function setHolderAttributes(model: Model?)
	if model then
		local player = Characters.playerOf(model)
		ball:SetAttribute("HolderId", if player then player.UserId else 0)
		ball:SetAttribute("HolderName", Characters.displayName(model))
		ball:SetAttribute("HolderTeam", Characters.teamOf(model))
	else
		ball:SetAttribute("HolderId", nil)
		ball:SetAttribute("HolderName", nil)
		ball:SetAttribute("HolderTeam", nil)
	end
end

local function release(): Model?
	local prev = holder
	if weld then
		weld:Destroy()
		weld = nil
	end
	holder = nil
	ball.Massless = false
	ball.CanCollide = true
	setHolderAttributes(nil)
	if prev then
		prev:SetAttribute("HasBall", nil)
		noPickup[prev] = os.clock() + 0.6
	end
	claimPhysics()
	return prev
end

local function attach(model: Model)
	local root = Characters.root(model)
	if not root then
		return
	end
	release()
	holder = model
	shot = nil
	ball.CanCollide = false
	ball.Massless = true
	ball.AssemblyLinearVelocity = Vector3.zero
	ball.AssemblyAngularVelocity = Vector3.zero
	local w = Instance.new("Weld")
	w.Name = "Dribble"
	w.Part0 = root
	w.Part1 = ball
	w.C0 = CFrame.new(1.3, -1.2, -1.1)
	w.Parent = ball
	weld = w
	model:SetAttribute("HasBall", true)
	setHolderAttributes(model)
end

-- Ball Magnet: hands the ball straight to `model`.
function BallService.giveTo(model: Model)
	if frozen then
		return
	end
	attach(model)
end

-- Knocks the ball loose from its carrier without knocking them over (Freeze Ray).
function BallService.strip(model: Model)
	if holder == model then
		release()
		noPickup[model] = os.clock() + 1.5
		ball.AssemblyLinearVelocity = Vector3.new(math.random(-8, 8), 18, math.random(-8, 8))
		Remotes.Effect:FireAllClients("fumble", ball.Position)
	end
end

function BallService.isFrozen(): boolean
	return frozen
end

function BallService.debugGive(model: Model)
	frozen = false
	attach(model)
end

function BallService.getBall(): Part
	return ball
end

function BallService.getHolder(): Model?
	return holder
end

function BallService.position(): Vector3
	return ball.Position
end

function BallService.resetToCenter()
	release()
	shot = nil
	frozen = false
	ball.CFrame = CFrame.new(Config.ORIGIN + Vector3.new(0, 16, 0))
	ball.AssemblyLinearVelocity = Vector3.new(0, 10, 0)
	ball.AssemblyAngularVelocity = Vector3.zero
	lastPos = ball.Position
	Remotes.Effect:FireAllClients("tipoff", ball.Position)
end

function BallService.freeze()
	frozen = true
end

local function hoopFor(model: Model): (string?, Vector3?)
	local team = Characters.teamOf(model)
	if not team then
		return nil, nil
	end
	local hoop = Config.ATTACKS[team]
	return hoop, Config.HOOPS[hoop]
end

local function canAct(model: Model): boolean
	return holder == model and not Characters.isStunned(model) and not model:GetAttribute("Dunking")
end

local function dunk(model: Model, hoop: string, rim: Vector3)
	local team = Characters.teamOf(model) :: string
	model:SetAttribute("Dunking", true)
	local player = Characters.playerOf(model)
	if player then
		Remotes.Dunk:FireClient(player, rim, Config.DUNK_TRAVEL, Config.DUNK_HANG)
	else
		Motion.dunk(model, rim, Config.DUNK_TRAVEL, Config.DUNK_HANG)
	end

	task.delay(Config.DUNK_TRAVEL, function()
		if holder ~= model then
			-- Got knocked out of the air.
			model:SetAttribute("Dunking", nil)
			return
		end
		release()
		noPickup[model] = os.clock() + 1
		ball.CFrame = CFrame.new(rim + Vector3.new(0, 1.6, 0))
		ball.AssemblyLinearVelocity = Vector3.new(0, -40, 0)
		lastPos = ball.Position
		shot = { team = team, points = 2, shooter = model, hoop = hoop, kind = "dunk" }

		-- The slam knocks back everyone under the rim. Posterized.
		local posterized: Model? = nil
		for _, victim in Characters.enemiesNear(team, rim, Config.DUNK_SHOCKWAVE) do
			local vroot = Characters.root(victim)
			if vroot then
				local dir = (vroot.Position - rim) * FLAT
				dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(1, 0, 0)
				Characters.knockback(victim, dir * 45 + Vector3.new(0, 25, 0), 1.6)
				posterized = posterized or victim
			end
		end
		Remotes.Effect:FireAllClients("slam", rim)
		if posterized then
			Remotes.Announce:FireAllClients(
				Characters.displayName(model) .. " POSTERIZED " .. Characters.displayName(posterized) .. "!",
				Config.TEAMS[team].color,
				true
			)
		end
		task.delay(Config.DUNK_HANG, function()
			model:SetAttribute("Dunking", nil)
		end)
	end)
end

-- charge: how full the shot meter was on release (sweet spot = Config.SWEET_SPOT).
function BallService.shoot(model: Model, charge: number)
	if not canAct(model) then
		return
	end
	local hoop, rim = hoopFor(model)
	local root = Characters.root(model)
	if not hoop or not rim or not root then
		return
	end
	local team = Characters.teamOf(model) :: string
	local flat = (rim - root.Position) * FLAT
	local dist = flat.Magnitude
	if dist <= BallService.dunkRange(model) then
		dunk(model, hoop, rim)
		return
	end

	-- What kind of shot is this? Decided from position, motion and the last move.
	local toward = flat.Unit
	local moving = root.AssemblyLinearVelocity * FLAT
	local move = lastMove[model]
	local recent = move and os.clock() - move.at < Config.MOVE_SHOT_WINDOW and move.kind or nil
	lastMove[model] = nil
	local behindRim = (root.Position.X - rim.X) * Config.towardCenter(rim).X < 0 -- under / past the basket
	local kind: string
	if dist <= Config.LAYUP_RANGE then
		kind = if behindRim or (moving.Magnitude > 6 and moving.Unit:Dot(toward) < -0.2) then "reverse" else "layup"
	elseif recent == "stepback" then
		kind = "stepback"
	elseif recent == "hesi" or recent == "spin" then
		kind = "pullup"
	elseif moving.Magnitude > 6 and moving.Unit:Dot(toward) < -0.4 then
		kind = "fadeaway"
	else
		kind = "jumper"
	end

	-- Heat Check, Legend Mode and being on fire all make the release automatic.
	local hot = Characters.active(model, "HeatUntil") or Characters.active(model, "LegendUntil")
	if hot then
		charge = Config.SWEET_SPOT
	end
	charge = math.clamp(charge, 0, Config.OVERCHARGE)
	local off = math.abs(charge - Config.SWEET_SPOT)
	local quality = if off <= Config.PERFECT_WINDOW
		then 1
		else math.clamp(1 - (off - Config.PERFECT_WINDOW) / Config.SHOT_WINDOW, 0, 1)
	local contested = #Characters.enemiesNear(team, root.Position, 6)
	if kind == "stepback" or kind == "fadeaway" then
		contested = math.max(0, contested - 1) -- created space
	end

	local err = (1 - quality) * 5 + math.max(0, dist - 20) * 0.06 + contested * 1.0
	err *= 1.3 - 0.6 * Persona.factor(model, "shooting")
	if kind == "layup" or kind == "reverse" then
		err *= 0.55
	end
	if hot then
		err *= 0.25
	elseif model:GetAttribute("OnFire") then
		err *= 0.45
	end
	local angle = math.random() * math.pi * 2
	local radius = err * math.sqrt(math.random())
	local target = rim + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)

	local start = root.Position
		+ Vector3.new(0, if kind == "layup" or kind == "reverse" then 4 else 3, 0)
		+ toward * 1.5
	local t = math.clamp(0.45 + dist * 0.012, 0.55, 1.15)
	-- Bots jump into their shots (players jump on their own client).
	if not Characters.playerOf(model) then
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.Jump = true
		end
	end

	release()
	noPickup[model] = os.clock() + 0.8
	ball.CFrame = CFrame.new(start)
	ball.AssemblyLinearVelocity = launchVelocity(start, target, t)
	ball.AssemblyAngularVelocity = toward:Cross(Vector3.yAxis) * 12 -- backspin
	lastPos = start

	local points = if dist >= Config.HEAVE_RADIUS then 4 elseif dist >= Config.THREE_RADIUS then 3 else 2
	shot = { team = team, points = points, shooter = model, hoop = hoop, kind = kind }

	local player = Characters.playerOf(model)
	if player then
		local label = if quality >= 1 then "PERFECT RELEASE" elseif quality >= 0.6 then "GOOD" else "BRICK INCOMING"
		Remotes.Effect:FireClient(player, "release", start, label)
	end
	Remotes.Effect:FireAllClients("shotType", start, kind)
end

-- dir: the direction the passer is looking (flattened). Leads the best teammate in that direction.
function BallService.pass(model: Model, dir: Vector3?)
	if not canAct(model) then
		return
	end
	local root = Characters.root(model)
	local team = Characters.teamOf(model)
	if not root or not team then
		return
	end
	local look = (dir or root.CFrame.LookVector) * FLAT
	look = if look.Magnitude > 0.01 then look.Unit else root.CFrame.LookVector

	local best: BasePart? = nil
	local bestScore = -math.huge
	for _, mate in Characters.list() do
		local mroot = Characters.root(mate)
		if mate ~= model and mroot and Characters.teamOf(mate) == team then
			local offset = (mroot.Position - root.Position) * FLAT
			local d = offset.Magnitude
			if d > 4 and d < 90 then
				local dot = offset.Unit:Dot(look)
				local score = dot - d / 200
				if dot > 0.3 and score > bestScore then
					best, bestScore = mroot, score
				end
			end
		end
	end

	local start = root.Position + Vector3.new(0, 1.5, 0) + look * 2
	release()
	noPickup[model] = os.clock() + 0.5
	ball.CFrame = CFrame.new(start)
	if best then
		local d = ((best.Position - start) * FLAT).Magnitude
		local t = math.clamp(d / 70, 0.3, 0.9)
		local lead = best.AssemblyLinearVelocity * FLAT * t
		ball.AssemblyLinearVelocity = launchVelocity(start, best.Position + lead + Vector3.new(0, 0.5, 0), t)
	else
		ball.AssemblyLinearVelocity = look * 45 + Vector3.new(0, 12, 0)
	end
	lastPos = start
end

local function scored(hoop: string, rim: Vector3)
	frozen = true
	local team = if Config.ATTACKS.Red == hoop then "Red" else "Blue"
	local s = shot
	shot = nil
	local points = if s and s.hoop == hoop then s.points else 2
	local kind = if s and s.hoop == hoop then s.kind else "scramble"
	local shooter = if s and s.team == team then s.shooter else nil
	if BallService.onScored then
		BallService.onScored(team, points, shooter, kind, rim)
	end
end

local function step()
	if holder then
		local root = Characters.root(holder)
		if not Characters.alive(holder) or not root or not weld or weld.Part0 ~= root then
			release()
		else
			-- Dribble: bounce the ball off the ground beside the carrier.
			local bounce = math.abs(math.sin(os.clock() * 7)) * 1.8
			if holder:GetAttribute("Dunking") then
				weld.C0 = CFrame.new(0, 2.6, -1.2)
			else
				weld.C0 = CFrame.new(1.3, -2.1 + bounce, -1.1)
			end
		end
		lastPos = ball.Position
		return
	end

	local p = ball.Position
	local rel = p - Config.ORIGIN
	if
		rel.Y < -30
		or math.abs(rel.X) > Config.COURT_LENGTH / 2 + 20
		or math.abs(rel.Z) > Config.COURT_WIDTH / 2 + 20
	then
		BallService.resetToCenter()
		return
	end

	-- Bucket: ball center passed down through the rim plane inside the ring.
	if not frozen then
		for hoop, rim in Config.HOOPS do
			if lastPos.Y > rim.Y and p.Y <= rim.Y then
				local a = (lastPos.Y - rim.Y) / (lastPos.Y - p.Y)
				local cross = lastPos:Lerp(p, a)
				local off = (cross - rim) * FLAT
				if off.Magnitude < Config.RIM_RADIUS - 0.25 then
					scored(hoop, rim)
					break
				end
			end
		end
	end
	lastPos = p

	if frozen then
		return
	end

	-- Loose ball: nearest athlete in reach grabs it.
	local now = os.clock()
	local best: Model? = nil
	local bestDist = Config.PICKUP_RANGE
	for _, model in Characters.list() do
		local root = Characters.root(model)
		if
			root
			and not Characters.isStunned(model)
			and not model:GetAttribute("Dunking")
			and (noPickup[model] or 0) < now
		then
			local d = (root.Position - p).Magnitude
			-- Only balls below chest height can be grabbed, so shots can't be plucked out of the air.
			if d < bestDist and p.Y - root.Position.Y < 1.5 then
				best, bestDist = model, d
			end
		end
	end
	if best then
		attach(best)
	end
end

function BallService.init()
	ball = Instance.new("Part")
	ball.Name = "Ball"
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.one * Config.BALL_SIZE
	ball.Color = Color3.fromRGB(226, 104, 30)
	ball.Material = Enum.Material.Fabric
	ball.CustomPhysicalProperties = PhysicalProperties.new(0.35, 0.6, 0.72, 1, 1)
	ball.CollisionGroup = "IllegalHoopsBall"
	ball.TopSurface = Enum.SurfaceType.Smooth
	ball.BottomSurface = Enum.SurfaceType.Smooth
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 150, 60)
	glow.Range = 8
	glow.Brightness = 1.2
	glow.Parent = ball
	ball.CFrame = CFrame.new(Config.ORIGIN + Vector3.new(0, 16, 0))
	ball.Name = "IllegalHoopsBall"
	ball.Parent = workspace
	claimPhysics()
	lastPos = ball.Position

	-- A knocked-down carrier fumbles.
	Characters.onKnocked = function(model: Model, velocity: Vector3)
		if holder == model then
			release()
			noPickup[model] = os.clock() + 1.5
			ball.AssemblyLinearVelocity = velocity * 0.3 + Vector3.new(0, 22, 0)
			Remotes.Effect:FireAllClients("fumble", ball.Position)
		end
	end

	RunService.Heartbeat:Connect(step)
end

return BallService
