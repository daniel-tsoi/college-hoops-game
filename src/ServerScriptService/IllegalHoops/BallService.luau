-- One ball per court: possession, dribbling, shooting, passing, dunks, scoring,
-- inbounds (full courts), checks and the clear rule (half courts), out of bounds,
-- steals, blocks and assists.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Courts = require(Shared.Courts)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)
local Characters = require(script.Parent.Characters)
local Persona = require(script.Parent.Persona)

local BallService = {}

export type ScoreInfo = {
	court: string,
	team: string,
	points: number,
	shooter: Model?,
	kind: string,
	rim: Vector3,
	assist: Model?,
	counted: boolean, -- false: the clear rule wiped it out
}

-- Set by MatchService.
BallService.onScored = nil :: ((ScoreInfo) -> ())?
BallService.onTurnover = nil :: ((string, string, string) -> ())? -- (court, newTeam, reason)
-- Set by BotService: a shot just went up (bots try to block it).
BallService.onShot = nil :: ((string, Model, string) -> ())?
BallService.isLive = function(_court: string): boolean
	return true
end

type Shot = {
	team: string,
	points: number,
	shooter: Model,
	hoop: string,
	kind: string,
	at: number,
	blocked: boolean?,
}

type State = {
	court: Courts.Court,
	part: Part,
	holder: Model?,
	weld: Weld?,
	shot: Shot?,
	frozen: boolean,
	lastPos: Vector3,
	possession: string?, -- team that last had control
	lastTouch: string?, -- team that last touched it (out of bounds goes to the other one)
	needsClear: string?, -- half courts: this team must take it past the arc first
	pass: { from: Model, team: string, at: number, inbound: boolean?, to: Model?, eta: number? }?,
	catch: { model: Model, from: Model, at: number }?,
	inbounder: Model?,
	inboundToken: number,
}

local FLAT = Vector3.new(1, 0, 1)
local states: { [string]: State } = {}
local noPickup: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local lastMove: { [Model]: { kind: string, at: number } } = setmetatable({}, { __mode = "k" }) :: any
local cooldowns: { [Model]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any

local function now(): number
	return os.clock()
end

local function stateOf(model: Model?): State?
	local id = Characters.courtOf(model)
	return if id then states[id] else nil
end

local function announce(s: State, text: string, color: Color3?, small: boolean?)
	Characters.announce(s.court.id, text, color, small)
end

local function effect(kind: string, pos: Vector3, extra: any?, who: Model?)
	Remotes.Effect:FireAllClients(kind, pos, extra, who)
end

local function ready(model: Model, name: string, cooldown: number): boolean
	local list = cooldowns[model]
	if not list then
		list = {}
		cooldowns[model] = list
	end
	if (list[name] or 0) > now() then
		return false
	end
	list[name] = now() + cooldown
	model:SetAttribute(name .. "ReadyAt", workspace:GetServerTimeNow() + cooldown)
	return true
end

-- Last dribble move per athlete, so the next shot can be a pull-up / step-back.
function BallService.noteMove(model: Model, kind: string)
	lastMove[model] = { kind = kind, at = now() }
end

-- Dunk range grows in Legend Mode.
function BallService.dunkRange(model: Model): number
	return if Characters.active(model, "LegendUntil") then Config.DUNK_RANGE * 2.6 else Config.DUNK_RANGE
end

local function claimPhysics(s: State)
	pcall(function()
		s.part:SetNetworkOwner(nil)
	end)
end

-- Velocity that carries the ball from `from` to `to` in `t` seconds.
local function launchVelocity(from: Vector3, to: Vector3, t: number): Vector3
	return (to - from) / t + Vector3.new(0, 0.5 * workspace.Gravity * t, 0)
end

local function syncAttributes(s: State)
	local ball = s.part
	local model = s.holder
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
	ball:SetAttribute("Possession", s.possession)
	ball:SetAttribute("NeedsClear", s.needsClear)
	ball:SetAttribute("Inbound", if s.inbounder then Characters.teamOf(s.inbounder) else nil)
end

local function endInbound(s: State)
	local m = s.inbounder
	if m then
		m:SetAttribute("Inbounding", nil)
		s.inbounder = nil
	end
end

local function release(s: State): Model?
	local prev = s.holder
	if s.weld then
		s.weld:Destroy()
		s.weld = nil
	end
	s.holder = nil
	s.part.Massless = false
	s.part.CanCollide = true
	if prev then
		prev:SetAttribute("HasBall", nil)
		noPickup[prev] = now() + 0.6
		s.lastTouch = Characters.teamOf(prev) or s.lastTouch
	end
	endInbound(s)
	syncAttributes(s)
	claimPhysics(s)
	return prev
end

-- quiet: a check / inbound hand-off (no change-of-possession rules).
local function attach(s: State, model: Model, quiet: boolean?)
	local root = Characters.root(model)
	if not root then
		return
	end
	release(s)
	local team = Characters.teamOf(model)
	-- Assist bookkeeping: a pass caught by a teammate.
	local p = s.pass
	if p and p.from ~= model and p.team == team and now() - p.at < 3 then
		s.catch = { model = model, from = p.from, at = now() }
	elseif not (s.catch and s.catch.model == model) then
		s.catch = nil
	end
	s.pass = nil
	if not quiet and team and s.possession and s.possession ~= team then
		-- Change of possession on a live ball.
		if s.court.kind == "half" then
			s.needsClear = team
		end
		if BallService.onTurnover then
			BallService.onTurnover(s.court.id, team, "loose")
		end
	end
	if quiet then
		s.needsClear = nil
	end
	s.possession = team
	s.lastTouch = team
	s.holder = model
	s.shot = nil
	local ball = s.part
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
	s.weld = w
	model:SetAttribute("HasBall", true)
	syncAttributes(s)
end

-- Public lookups -------------------------------------------------------------

function BallService.getHolder(court: string?): Model?
	local s = court and states[court]
	return s and s.holder
end

function BallService.has(model: Model): boolean
	local s = stateOf(model)
	return s ~= nil and s.holder == model
end

function BallService.position(court: string?): Vector3
	local s = court and states[court]
	return if s then s.part.Position else Vector3.zero
end

function BallService.getBall(court: string?): Part?
	local s = court and states[court]
	return s and s.part
end

function BallService.isFrozen(court: string?): boolean
	local s = court and states[court]
	return s == nil or s.frozen
end

function BallService.needsClear(court: string?): string?
	local s = court and states[court]
	return s and s.needsClear
end

function BallService.isInbounding(model: Model): boolean
	return model:GetAttribute("Inbounding") == true
end

-- Ball Magnet: hands the ball straight to `model`.
function BallService.giveTo(model: Model)
	local s = stateOf(model)
	if s and not s.frozen and not (s.holder and s.holder:GetAttribute("Inbounding")) then
		attach(s, model)
	end
end

function BallService.debugGive(model: Model)
	local s = stateOf(model)
	if s then
		s.frozen = false
		attach(s, model, true)
	end
end

-- Knocks the ball loose from its carrier without knocking them over (Freeze Ray).
function BallService.strip(model: Model)
	local s = stateOf(model)
	if s and s.holder == model then
		release(s)
		noPickup[model] = now() + 1.5
		s.part.AssemblyLinearVelocity = Vector3.new(math.random(-8, 8), 18, math.random(-8, 8))
		effect("fumble", s.part.Position)
	end
end

function BallService.freeze(court: string)
	local s = states[court]
	if s then
		s.frozen = true
	end
end

-- Restarts a dead ball: an inbound on full courts, a free ball at the top of the key on half courts.
function BallService.drop(court: string)
	local s = states[court]
	if not s then
		return
	end
	local c0 = s.court
	if c0.kind == "full" then
		-- Full courts never spawn the ball at centre court: the team that didn't
		-- touch it last (or the side with a human on it, for warmups) inbounds it
		-- from under their own basket, like a real restart.
		local team = if s.lastTouch then Config.otherTeam(s.lastTouch) else nil
		if not team then
			for _, m in Characters.list(court) do
				if Characters.playerOf(m) then
					team = Characters.teamOf(m)
					break
				end
			end
		end
		BallService.inbound(court, team or "Red")
		return
	end
	release(s)
	s.shot, s.pass, s.catch = nil, nil, nil
	s.frozen = false
	s.possession, s.lastTouch, s.needsClear = nil, nil, nil
	local c = s.court
	local spot = if c.kind == "half" then Courts.checkSpot(c) else c.origin
	s.part.CFrame = CFrame.new(spot + Vector3.new(0, 12, 0))
	s.part.AssemblyLinearVelocity = Vector3.new(0, 8, 0)
	s.part.AssemblyAngularVelocity = Vector3.zero
	s.lastPos = s.part.Position
	syncAttributes(s)
	effect("tipoff", s.part.Position)
end

local function teamOn(court: string, team: string): { Model }
	local out = {}
	for _, m in Characters.list(court) do
		if Characters.teamOf(m) == team and not Characters.isStunned(m) then
			table.insert(out, m)
		end
	end
	return out
end

local function nearestTo(list: { Model }, pos: Vector3): Model?
	local best, bestD = nil, math.huge
	for _, m in list do
		local r = Characters.root(m)
		if r then
			local d = ((r.Position - pos) * FLAT).Magnitude
			if d < bestD then
				best, bestD = m, d
			end
		end
	end
	return best
end

-- Who takes a restart: a real player on that team gets the ball first (nearest
-- one), bots only when there's no human.
local function takerFor(list: { Model }, pos: Vector3): Model?
	local humans = {}
	for _, m in list do
		if Characters.playerOf(m) then
			table.insert(humans, m)
		end
	end
	return nearestTo(humans, pos) or nearestTo(list, pos)
end

local function face(model: Model, pos: Vector3, lookAt: Vector3)
	local p = pos + Vector3.new(0, 3, 0)
	model:PivotTo(CFrame.lookAt(p, Vector3.new(lookAt.X, p.Y, lookAt.Z)))
	local root = Characters.root(model)
	if root then
		root.AssemblyLinearVelocity = Vector3.zero
	end
end

-- Full courts: `team` inbounds from behind the baseline under the hoop it defends
-- (or from the sideline spot `at` after an out-of-bounds).
function BallService.inbound(court: string, team: string, at: Vector3?)
	local s = states[court]
	if not s then
		return
	end
	local c = s.court
	if c.kind == "half" then
		BallService.check(court, team)
		return
	end
	release(s)
	s.shot, s.pass, s.catch = nil, nil, nil
	s.needsClear = nil
	s.possession = team
	s.lastTouch = team
	local spot: Vector3
	if at then
		spot = at
	else
		local rim = Courts.defendRim(c, team)
		local sign = if rim.X > c.origin.X then 1 else -1
		spot = Vector3.new(c.origin.X + sign * (c.length / 2 + 2.5), Courts.floorY(c), c.origin.Z + 7)
	end
	-- Just inside the line, for a ball nobody can pass in.
	local inward = (c.origin - spot) * FLAT
	local inside = spot + (if inward.Magnitude > 0.01 then inward.Unit else Vector3.xAxis) * 5
	local mates = teamOn(court, team)
	local who = takerFor(mates, spot)
	if not who then
		-- Nobody to inbound: the ball waits, dead still, just inside the baseline.
		s.frozen = false
		s.part.CFrame = CFrame.new(inside + Vector3.new(0, 2, 0))
		s.part.AssemblyLinearVelocity = Vector3.zero
		s.part.AssemblyAngularVelocity = Vector3.zero
		s.lastPos = s.part.Position
		syncAttributes(s)
		return
	end
	s.frozen = false
	-- Alone on the team (no teammates to pass to): take it from just inside the line.
	if #mates <= 1 then
		face(who, inside, c.origin)
		attach(s, who, true)
		syncAttributes(s)
		effect("inbound", inside, team, who)
		return
	end
	face(who, spot, c.origin)
	attach(s, who, true)
	s.inbounder = who
	who:SetAttribute("Inbounding", true)
	s.inboundToken += 1
	local token = s.inboundToken
	syncAttributes(s)
	effect("inbound", spot, team, who)
	task.delay(Config.INBOUND_TIME, function()
		-- Five seconds: the pass goes in to the nearest teammate automatically.
		if s.inboundToken == token and s.inbounder == who and s.holder == who then
			local target: Model? = nil
			local best = math.huge
			local wroot = Characters.root(who)
			for _, m in teamOn(court, team) do
				local r = Characters.root(m)
				if m ~= who and r and wroot then
					local d = (r.Position - wroot.Position).Magnitude
					if d < best then
						target, best = m, d
					end
				end
			end
			BallService.pass(who, nil, target)
		end
	end)
end

-- Half courts: `team` checks the ball at the top of the arc.
function BallService.check(court: string, team: string)
	local s = states[court]
	if not s then
		return
	end
	local c = s.court
	release(s)
	s.shot, s.pass, s.catch = nil, nil, nil
	s.needsClear = nil
	local spot = Courts.checkSpot(c)
	local rim = c.hoops.Main or c.hoops.East
	local who = takerFor(teamOn(court, team), spot)
	s.possession = team
	s.lastTouch = team
	if not who then
		s.frozen = false
		s.part.CFrame = CFrame.new(spot + Vector3.new(0, 4, 0))
		s.lastPos = s.part.Position
		syncAttributes(s)
		return
	end
	face(who, spot, rim)
	-- Defenders line up between the check and the rim.
	local toward = ((rim - spot) * FLAT).Unit
	local i = 0
	for _, d in teamOn(court, Config.otherTeam(team)) do
		i += 1
		local side = Vector3.new(-toward.Z, 0, toward.X) * ((i - 1) * 5 - 2.5 * (i > 1 and 1 or 0))
		face(d, spot + toward * 7 + side, spot)
	end
	s.frozen = false
	attach(s, who, true)
	Characters.setFor(who, "CheckUntil", 1.2) -- can't be picked right off the check
	effect("check", spot, team, who)
end

-- Shooting ------------------------------------------------------------------

local function hoopFor(s: State, model: Model): (string?, Vector3?)
	local team = Characters.teamOf(model)
	if not team then
		return nil, nil
	end
	local hoop = s.court.attacks[team]
	return hoop, s.court.hoops[hoop]
end

local function canAct(s: State?, model: Model): boolean
	return s ~= nil
		and s.holder == model
		and not s.frozen
		and not Characters.isStunned(model)
		and not model:GetAttribute("Dunking")
end

-- Block chance for `blocker` against `shooter`'s shot.
local function blockChance(blocker: Model, shooter: Model, kind: string, perfect: boolean): number
	if Characters.active(shooter, "LegendUntil") or Characters.active(shooter, "HeatUntil") then
		return 0
	end
	local chance = 0.45 + 0.35 * Persona.factor(blocker, "defense") - 0.2 * Persona.factor(shooter, "shooting")
	if perfect then
		chance += 0.3
	end
	if Characters.active(blocker, "GiantUntil") then
		chance += 0.3
	end
	if kind == "dunk" then
		chance *= 0.45
	elseif kind == "stepback" or kind == "fadeaway" then
		chance *= 0.7
	end
	return math.clamp(chance, 0, 0.92)
end

local function swat(s: State, blocker: Model, shooter: Model, rim: Vector3)
	local ball = s.part
	release(s)
	if s.shot then
		s.shot.blocked = true
	end
	s.shot = nil
	s.lastTouch = Characters.teamOf(blocker)
	local broot = Characters.root(blocker)
	local away = ((ball.Position - rim) * FLAT)
	away = if away.Magnitude > 0.1 then away.Unit else Vector3.new(1, 0, 0)
	ball.AssemblyLinearVelocity = away * 38 + Vector3.new(math.random(-10, 10), 14, math.random(-10, 10))
	s.lastPos = ball.Position
	noPickup[shooter] = now() + 0.8
	Characters.addStat(blocker, "Blocks", 1)
	Characters.hit(blocker, shooter, "block")
	effect("block", if broot then broot.Position else ball.Position, nil, blocker)
	local team = Characters.teamOf(blocker) or "Red"
	announce(s, "REJECTED! " .. Characters.displayName(blocker), Config.TEAMS[team].color, true)
	Characters.feed(
		Characters.displayName(blocker) .. " blocked " .. Characters.displayName(shooter),
		Config.TEAMS[team].color
	)
end

-- Anyone with a live block (pressed in the last BLOCK_WINDOW) near the shot gets a try.
local function tryBlocks(s: State, shooter: Model, from: Vector3, rim: Vector3, kind: string): boolean
	local team = Characters.teamOf(shooter)
	local t = workspace:GetServerTimeNow()
	for _, d in Characters.enemiesNear(team, from, Config.BLOCK_RANGE, s.court.id) do
		local pressed = d:GetAttribute("BlockAt")
		if pressed and t - pressed <= Config.BLOCK_WINDOW and not Characters.isStunned(d) then
			d:SetAttribute("BlockAt", nil)
			local perfect = t - pressed <= 0.18
			if math.random() < blockChance(d, shooter, kind, perfect) then
				swat(s, d, shooter, rim)
				return true
			end
			effect("blockMiss", from, nil, d)
		end
	end
	return false
end

local function dunk(s: State, model: Model, hoop: string, rim: Vector3)
	local team = Characters.teamOf(model) :: string
	model:SetAttribute("Dunking", true)
	local player = Characters.playerOf(model)
	effect("pose", rim, "dunk", model)
	if BallService.onShot then
		BallService.onShot(s.court.id, model, "dunk")
	end
	if player then
		Remotes.Dunk:FireClient(player, rim, Config.DUNK_TRAVEL, Config.DUNK_HANG)
	else
		Motion.dunk(model, rim, Config.DUNK_TRAVEL, Config.DUNK_HANG)
	end

	task.delay(Config.DUNK_TRAVEL, function()
		if s.holder ~= model then
			-- Got knocked out of the air.
			model:SetAttribute("Dunking", nil)
			return
		end
		-- Rim protector with the timing?
		if tryBlocks(s, model, rim - Vector3.new(0, Config.RIM_HEIGHT - 3, 0), rim, "dunk") then
			model:SetAttribute("Dunking", nil)
			return
		end
		release(s)
		noPickup[model] = now() + 1
		s.part.CFrame = CFrame.new(rim + Vector3.new(0, 1.6, 0))
		s.part.AssemblyLinearVelocity = Vector3.new(0, -40, 0)
		s.lastPos = s.part.Position
		s.shot = { team = team, points = 2, shooter = model, hoop = hoop, kind = "dunk", at = now() }

		-- The slam knocks back everyone under the rim. Posterized.
		local posterized: Model? = nil
		for _, victim in Characters.enemiesNear(team, rim, Config.DUNK_SHOCKWAVE, s.court.id) do
			local vroot = Characters.root(victim)
			if vroot then
				local dir = (vroot.Position - rim) * FLAT
				dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(1, 0, 0)
				Characters.knockback(victim, dir * 45 + Vector3.new(0, 25, 0), 1.6)
				posterized = posterized or victim
			end
		end
		effect("slam", rim, nil, model)
		if posterized then
			announce(
				s,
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
	local s = stateOf(model)
	if not s or not canAct(s, model) or model:GetAttribute("Inbounding") then
		return
	end
	local hoop, rim = hoopFor(s, model)
	local root = Characters.root(model)
	if not hoop or not rim or not root then
		return
	end
	local team = Characters.teamOf(model) :: string
	local flat = (rim - root.Position) * FLAT
	local dist = flat.Magnitude
	if dist <= BallService.dunkRange(model) then
		dunk(s, model, hoop, rim)
		return
	end

	-- What kind of shot is this? Decided from position, motion and the last move.
	local toward = flat.Unit
	local moving = root.AssemblyLinearVelocity * FLAT
	local move = lastMove[model]
	local recent = move and now() - move.at < Config.MOVE_SHOT_WINDOW and move.kind or nil
	lastMove[model] = nil
	local behindRim = (root.Position.X - rim.X) * Courts.towardCenter(s.court, rim).X < 0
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

	-- Contest: anyone close; a defender in guard stance counts double.
	-- Contest: a hand up nearby throws the shot off a little; a defender in
	-- guard stance between you and the rim throws it off a bit more.
	local contested = 0
	for _, d in Characters.enemiesNear(team, root.Position, 6, s.court.id) do
		local droot = Characters.root(d)
		local inFront = droot ~= nil and ((droot.Position - root.Position) * FLAT).Unit:Dot(toward) > 0.3
		contested += if d:GetAttribute("Guarding") and inFront then 1.1 elseif inFront then 0.6 else 0.3
	end
	if kind == "stepback" or kind == "fadeaway" then
		contested = math.max(0, contested - 0.6) -- created space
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
	effect("pose", start, kind, model)

	release(s)
	noPickup[model] = now() + 0.8
	s.part.CFrame = CFrame.new(start)
	s.part.AssemblyLinearVelocity = launchVelocity(start, target, t)
	s.part.AssemblyAngularVelocity = toward:Cross(Vector3.yAxis) * 12 -- backspin
	s.lastPos = start

	local points = if dist >= Config.HEAVE_RADIUS then 4 elseif dist >= Config.THREE_RADIUS then 3 else 2
	if s.court.kind == "half" then
		points = math.min(points, 3) -- no heaves on a half court
	end
	s.shot = { team = team, points = points, shooter = model, hoop = hoop, kind = kind, at = now() }

	local player = Characters.playerOf(model)
	if player then
		local label = if quality >= 1 then "PERFECT RELEASE" elseif quality >= 0.6 then "GOOD" else "BRICK INCOMING"
		Remotes.Effect:FireClient(player, "release", start, label)
	end
	effect("shotType", start, kind, model)

	-- Defenders who already pressed block get their try at the release.
	tryBlocks(s, model, root.Position, rim, kind)
	if BallService.onShot then
		BallService.onShot(s.court.id, model, kind)
	end
end

-- dir: the direction the passer is looking (flattened). Leads the best teammate in that direction.
-- to: pass straight to this teammate (the 1/2/3 keys), wherever they are.
function BallService.pass(model: Model, dir: Vector3?, to: Model?)
	local s = stateOf(model)
	if not s or not canAct(s, model) then
		return
	end
	local root = Characters.root(model)
	local team = Characters.teamOf(model)
	if not root or not team then
		return
	end
	local best: BasePart? = nil
	local target: Model? = nil
	if to and to ~= model and Characters.teamOf(to) == team and Characters.courtOf(to) == s.court.id then
		best = Characters.root(to)
		target = if best then to else nil
		if best then
			dir = best.Position - root.Position
		end
	end
	local look = (dir or root.CFrame.LookVector) * FLAT
	look = if look.Magnitude > 0.01 then look.Unit else root.CFrame.LookVector

	local bestScore = if best then math.huge else -math.huge
	for _, mate in (if best then {} else Characters.list(s.court.id)) do
		local mroot = Characters.root(mate)
		if mate ~= model and mroot and Characters.teamOf(mate) == team then
			local offset = (mroot.Position - root.Position) * FLAT
			local d = offset.Magnitude
			if d > 4 and d < 110 then
				local dot = offset.Unit:Dot(look)
				local score = dot - d / 200
				if dot > 0.3 and score > bestScore then
					best, bestScore = mroot, score
				end
			end
		end
	end

	local start = root.Position + Vector3.new(0, 1.5, 0) + look * 2
	local inbounding = model:GetAttribute("Inbounding") == true
	release(s)
	noPickup[model] = now() + 0.5
	s.pass = { from = model, team = team, at = now(), inbound = inbounding, to = target }
	s.part.CFrame = CFrame.new(start)
	if best then
		local d = ((best.Position - start) * FLAT).Magnitude
		local t = math.clamp(d / 75, 0.28, 0.9)
		if s.pass then
			s.pass.eta = now() + t
		end
		local lead = best.AssemblyLinearVelocity * FLAT * t
		s.part.AssemblyLinearVelocity = launchVelocity(start, best.Position + lead + Vector3.new(0, 0.5, 0), t)
	else
		s.part.AssemblyLinearVelocity = look * 45 + Vector3.new(0, 12, 0)
	end
	s.lastPos = start
	effect("pose", start, "pass", model)
end

-- Defense ---------------------------------------------------------------------

-- Reach for the ball. Better defenders and guard stance steal more; a miss
-- leaves you reaching (slowed) for a beat.
function BallService.steal(model: Model): boolean
	local s = stateOf(model)
	if not s or s.frozen or s.holder == model or Characters.isStunned(model) then
		return false
	end
	if not ready(model, "Steal", Config.STEAL_COOLDOWN) then
		return false
	end
	local root = Characters.root(model)
	local holder = s.holder
	local hroot = holder and Characters.root(holder)
	effect("pose", if root then root.Position else Vector3.zero, "steal", model)
	if not root or not holder or not hroot or Characters.teamOf(holder) == Characters.teamOf(model) then
		return false
	end
	local offset = (hroot.Position - root.Position) * FLAT
	if offset.Magnitude > Config.STEAL_RANGE then
		return false
	end
	-- Untouchable: mid-spin, inbounding, checking, Legend/Bulldozer, dunking.
	if
		Characters.active(holder, "SpinUntil")
		or Characters.active(holder, "CheckUntil")
		or Characters.active(holder, "UnstoppableUntil")
		or holder:GetAttribute("Inbounding")
		or holder:GetAttribute("Dunking")
	then
		effect("stealMiss", hroot.Position, nil, model)
		return false
	end
	local chance = 0.26 + 0.3 * Persona.factor(model, "defense") - 0.22 * Persona.factor(holder, "dribbling")
	if model:GetAttribute("Guarding") then
		chance += 0.12
	end
	-- Reaching from behind is easier (they can't protect it).
	if offset.Unit:Dot(hroot.CFrame.LookVector) > 0.3 then
		chance += 0.15
	end
	if math.random() < math.clamp(chance, 0.08, 0.7) then
		Characters.addStat(model, "Steals", 1)
		Characters.hit(model, holder, "steal")
		local team = Characters.teamOf(model) or "Red"
		if math.random() < 0.6 then
			attach(s, model)
		else
			-- Poked loose.
			release(s)
			noPickup[holder] = now() + 1
			s.part.AssemblyLinearVelocity = -offset.Unit * 14 + Vector3.new(0, 10, 0)
			s.lastTouch = team
		end
		effect("steal", hroot.Position, nil, model)
		announce(s, "PICKED! " .. Characters.displayName(model), Config.TEAMS[team].color, true)
		Characters.feed(
			Characters.displayName(model) .. " stole it from " .. Characters.displayName(holder),
			Config.TEAMS[team].color
		)
		return true
	end
	Characters.setFor(model, "ReachUntil", Config.STEAL_REACH_SLOW)
	effect("stealMiss", hroot.Position, nil, model)
	return false
end

-- Jump to block. The block is live for BLOCK_WINDOW; a shot released in that
-- window (or up to BLOCK_LATE before the press) can be swatted.
function BallService.block(model: Model): boolean
	local s = stateOf(model)
	if not s or s.holder == model or Characters.isStunned(model) then
		return false
	end
	if not ready(model, "Block", Config.BLOCK_COOLDOWN) then
		return false
	end
	model:SetAttribute("BlockAt", workspace:GetServerTimeNow())
	local root = Characters.root(model)
	effect("pose", if root then root.Position else Vector3.zero, "block", model)
	if not Characters.playerOf(model) then
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.Jump = true
		end
	end
	-- Late block on a shot that just left the shooter's hand.
	local shot = s.shot
	if root and shot and not shot.blocked and shot.kind ~= "dunk" and now() - shot.at <= Config.BLOCK_LATE then
		if
			Characters.teamOf(shot.shooter) ~= Characters.teamOf(model)
			and (s.part.Position - root.Position).Magnitude <= Config.BLOCK_RANGE + 3
		then
			model:SetAttribute("BlockAt", nil)
			if math.random() < blockChance(model, shot.shooter, shot.kind, false) * 0.8 then
				swat(s, model, shot.shooter, s.court.hoops[shot.hoop])
				return true
			end
		end
	end
	return false
end

-- Scoring and the per-frame step ---------------------------------------------

local function scored(s: State, hoop: string, rim: Vector3)
	s.frozen = true
	local c = s.court
	local shot = s.shot
	s.shot = nil
	local team: string
	if c.kind == "half" then
		team = if shot then shot.team else (s.lastTouch or "Red")
	else
		team = if c.attacks.Red == hoop then "Red" else "Blue"
	end
	local points = if shot and shot.hoop == hoop and shot.team == team then shot.points else 2
	local kind = if shot and shot.hoop == hoop and shot.team == team then shot.kind else "scramble"
	local shooter = if shot and shot.team == team then shot.shooter else nil
	local assist: Model? = nil
	local catch = s.catch
	if
		shooter
		and catch
		and catch.model == shooter
		and now() - catch.at <= Config.ASSIST_WINDOW
		and catch.from ~= shooter
		and Characters.teamOf(catch.from) == team
	then
		assist = catch.from
		if kind == "dunk" and now() - catch.at <= 1.6 then
			kind = "alleyoop"
		end
	end
	s.catch = nil
	local counted = not (c.kind == "half" and s.needsClear == team)
	s.needsClear = nil
	if BallService.onScored then
		BallService.onScored({
			court = c.id,
			team = team,
			points = points,
			shooter = shooter,
			kind = kind,
			rim = rim,
			assist = assist,
			counted = counted,
		})
	end
end

local function turnover(s: State, newTeam: string, at: Vector3, reason: string)
	s.frozen = true
	local c = s.court
	release(s)
	s.part.AssemblyLinearVelocity = Vector3.zero
	announce(s, if reason == "out" then "OUT OF BOUNDS" else string.upper(reason), Config.TEAMS[newTeam].color, true)
	if BallService.onTurnover then
		BallService.onTurnover(c.id, newTeam, reason)
	end
	task.delay(0.8, function()
		if not s.frozen or not BallService.isLive(c.id) then
			return
		end
		if c.kind == "half" then
			BallService.check(c.id, newTeam)
		else
			-- Inbound from the sideline / baseline where it went out.
			local rel = at - c.origin
			local hx, hz = c.length / 2, c.width / 2
			local spot = if math.abs(rel.X) / hx > math.abs(rel.Z) / hz
				then Vector3.new(math.sign(rel.X) * (hx + 2.5), 0, math.clamp(rel.Z, -hz + 6, hz - 6))
				else Vector3.new(math.clamp(rel.X, -hx + 8, hx - 8), 0, math.sign(rel.Z) * (hz + 2.5))
			BallService.inbound(c.id, newTeam, c.origin + spot + Vector3.new(0, Config.FLOOR_Y, 0))
		end
	end)
end

local function stepCourt(s: State)
	local c = s.court
	local ball = s.part
	local live = BallService.isLive(c.id)
	if s.holder then
		local holder = s.holder :: Model
		local root = Characters.root(holder)
		if not Characters.alive(holder) or not root or not s.weld or s.weld.Part0 ~= root then
			release(s)
		elseif Characters.courtOf(holder) ~= c.id then
			release(s)
			BallService.drop(c.id)
			return
		else
			-- Dribble: bounce the ball off the ground beside the carrier.
			local bounce = math.abs(math.sin(os.clock() * 7)) * 1.8
			if holder:GetAttribute("Dunking") then
				s.weld.C0 = CFrame.new(0, 2.6, -1.2)
			elseif holder:GetAttribute("Inbounding") then
				s.weld.C0 = CFrame.new(0, 1.2, -1.6)
			else
				s.weld.C0 = CFrame.new(1.3, -2.1 + bounce, -1.1)
			end
			-- Clear rule: past the arc clears it.
			if s.needsClear and Characters.teamOf(holder) == s.needsClear then
				local rim = c.hoops.Main or c.hoops.East
				if ((root.Position - rim) * FLAT).Magnitude >= Config.THREE_RADIUS then
					s.needsClear = nil
					syncAttributes(s)
					effect("cleared", root.Position, nil, holder)
				end
			end
			-- Carrier stepped out of bounds.
			if
				live
				and not s.frozen
				and not holder:GetAttribute("Inbounding")
				and not holder:GetAttribute("Dunking")
				and not Courts.inBounds(c, root.Position, 1.5)
			then
				turnover(s, Config.otherTeam(Characters.teamOf(holder) or "Red"), root.Position, "out")
				return
			end
		end
		s.lastPos = ball.Position
		return
	end

	local p = ball.Position
	local rel = p - c.origin
	if rel.Y < -30 or not Courts.inBounds(c, p, Courts.FENCE + 25) then
		if live and s.lastTouch then
			turnover(s, Config.otherTeam(s.lastTouch), p, "out")
		else
			BallService.drop(c.id)
		end
		return
	end

	-- Bucket: ball center passed down through the rim plane inside the ring.
	if not s.frozen then
		for hoop, rim in c.hoops do
			if s.lastPos.Y > rim.Y and p.Y <= rim.Y then
				local a = (s.lastPos.Y - rim.Y) / (s.lastPos.Y - p.Y)
				local cross = s.lastPos:Lerp(p, a)
				local off = (cross - rim) * FLAT
				if off.Magnitude < Config.RIM_RADIUS - 0.25 then
					scored(s, hoop, rim)
					break
				end
			end
		end
	end
	s.lastPos = p

	if s.frozen then
		return
	end

	-- A 1/2/3 pass bends toward its receiver (who may have changed direction) and they catch it.
	local pass = s.pass
	local receiver = pass and pass.to
	if pass and receiver and pass.eta and now() - pass.at < 2 then
		local rroot = Characters.root(receiver)
		if rroot and Characters.alive(receiver) and not Characters.isStunned(receiver) then
			local goal = rroot.Position + Vector3.new(0, 0.5, 0)
			if (goal - p).Magnitude < Config.PICKUP_RANGE + 2 then
				attach(s, receiver)
				return
			end
			local left = math.max(pass.eta - now(), 0.15)
			ball.AssemblyLinearVelocity = ball.AssemblyLinearVelocity:Lerp(launchVelocity(p, goal, left), 0.25)
		end
	end

	-- Loose ball out of bounds (rolled past the lines, low to the ground).
	-- (An inbound pass starts behind the line, so it gets a moment to come in.)
	local inboundPass = s.pass and s.pass.inbound and now() - s.pass.at < 1.5
	if live and s.lastTouch and not inboundPass and not Courts.inBounds(c, p, 1) and p.Y - c.origin.Y < 8 then
		turnover(s, Config.otherTeam(s.lastTouch), p, "out")
		return
	end

	-- Loose ball: nearest athlete in reach grabs it.
	local t = now()
	local best: Model? = nil
	local bestDist = Config.PICKUP_RANGE
	-- A defender hugging the inbounder can't pick the pass off as it leaves the hands.
	local shielded = if s.pass and s.pass.inbound and t - s.pass.at < 0.5 then s.pass.team else nil
	for _, model in Characters.list(c.id) do
		local root = Characters.root(model)
		if
			root
			and not (shielded and Characters.teamOf(model) ~= shielded)
			and not Characters.isStunned(model)
			and not model:GetAttribute("Dunking")
			and (noPickup[model] or 0) < t
		then
			local d = (root.Position - p).Magnitude
			-- Only balls below chest height can be grabbed, so shots can't be plucked out of the air.
			if d < bestDist and p.Y - root.Position.Y < 1.5 then
				best, bestDist = model, d
			end
		end
	end
	if best then
		local mine = s.pass and Characters.teamOf(best) ~= s.pass.team
		attach(s, best)
		if mine then
			-- Picked off a pass.
			Characters.addStat(best, "Steals", 1)
			Characters.hit(best, best, "steal")
			effect("steal", p, nil, best)
			announce(s, "INTERCEPTED! " .. Characters.displayName(best), nil, true)
		end
	end
end

function BallService.init()
	local folder = Instance.new("Folder")
	folder.Name = "IllegalHoopsBalls"
	folder.Parent = workspace
	for _, court in Courts.LIST do
		local ball = Instance.new("Part")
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
		-- Resting spot before anyone plays: under the east basket, never centre court.
		local spot = if court.kind == "half"
			then Courts.checkSpot(court)
			else court.origin + Vector3.new(court.length / 2 - 3, Config.FLOOR_Y, 7)
		ball.CFrame = CFrame.new(spot + Vector3.new(0, 3, 0))
		ball.Name = "Ball_" .. court.id
		ball:SetAttribute("Court", court.id)
		ball.Parent = folder
		local s: State = {
			court = court,
			part = ball,
			holder = nil,
			weld = nil,
			shot = nil,
			frozen = false,
			lastPos = ball.Position,
			possession = nil,
			lastTouch = nil,
			needsClear = nil,
			pass = nil,
			catch = nil,
			inbounder = nil,
			inboundToken = 0,
		}
		states[court.id] = s
		claimPhysics(s)
	end

	-- A knocked-down carrier fumbles.
	Characters.onKnocked = function(model: Model, velocity: Vector3)
		local s = stateOf(model)
		if s and s.holder == model then
			release(s)
			noPickup[model] = now() + 1.5
			s.part.AssemblyLinearVelocity = velocity * 0.3 + Vector3.new(0, 22, 0)
			effect("fumble", s.part.Position)
		end
	end

	RunService.Heartbeat:Connect(function()
		for _, s in states do
			local ok, err = pcall(stepCourt, s)
			if not ok then
				warn("[Ball] " .. tostring(err))
			end
		end
	end)
end

return BallService
