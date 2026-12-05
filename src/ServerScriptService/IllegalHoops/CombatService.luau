-- The illegal part of Illegal Hoops: shoves and flying tackles.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)
local Characters = require(script.Parent.Characters)
local Persona = require(script.Parent.Persona)

local CombatService = {}

local FLAT = Vector3.new(1, 0, 1)
local cooldowns: { [Model]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any

local function ready(model: Model, move: string, cooldown: number): boolean
	local now = os.clock()
	local cds = cooldowns[model]
	if not cds then
		cds = {}
		cooldowns[model] = cds
	end
	if (cds[move] or 0) > now then
		return false
	end
	cds[move] = now + cooldown
	return true
end

local function flatLook(root: BasePart): Vector3
	local look = root.CFrame.LookVector * FLAT
	return if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
end

local function canAct(model: Model): boolean
	return Characters.alive(model) and not Characters.isStunned(model) and not model:GetAttribute("Dunking")
end

function CombatService.shove(model: Model): boolean
	if not canAct(model) then
		return false
	end
	local root = Characters.root(model)
	if not root or not ready(model, "Shove", Config.SHOVE_COOLDOWN) then
		return false
	end
	local team = Characters.teamOf(model)
	local look = flatLook(root)

	local giant = Characters.active(model, "GiantUntil")
	local range = Config.SHOVE_RANGE * (if giant then 1.6 else 1) + Persona.factor(model, "defense") * 1.5
	local victim: Model? = nil
	for _, enemy in Characters.enemiesNear(team, root.Position, range, Characters.courtOf(model)) do
		local eroot = Characters.root(enemy)
		if eroot then
			local offset = (eroot.Position - root.Position) * FLAT
			if offset.Magnitude < 3 or offset.Unit:Dot(look) > 0.35 then
				victim = enemy
				break
			end
		end
	end

	Remotes.Effect:FireAllClients("shove", root.Position + look * 2.5)
	if victim then
		local vroot = Characters.root(victim) :: BasePart
		local dir = (vroot.Position - root.Position) * FLAT
		dir = if dir.Magnitude > 0.1 then dir.Unit else look
		local hadBall = victim:GetAttribute("HasBall")
		local force = Config.SHOVE_FORCE * (0.85 + 0.3 * Persona.factor(model, "defense")) * (if giant then 1.8 else 1)
		if not Characters.knockback(victim, dir * force + Vector3.new(0, 22, 0), Config.SHOVE_STUN) then
			return true
		end
		Characters.addStat(model, "Shoves", 1)
		Characters.hit(model, victim, if hadBall then "steal" else "shove")
		if hadBall then
			Characters.announce(
				Characters.courtOf(model),
				Characters.displayName(model) .. " SHOVED " .. Characters.displayName(victim) .. "!",
				Color3.fromRGB(255, 220, 80),
				true
			)
		end
	end
	return true
end

-- Players dive on their own client first (so it feels instant); bots dive here.
function CombatService.tackle(model: Model, dirOverride: Vector3?): boolean
	if not canAct(model) or model:GetAttribute("HasBall") then
		return false
	end
	local root = Characters.root(model)
	if not root or not ready(model, "Tackle", Config.TACKLE_COOLDOWN) then
		return false
	end
	local team = Characters.teamOf(model)
	local dir = if dirOverride and (dirOverride * FLAT).Magnitude > 0.01
		then (dirOverride * FLAT).Unit
		else flatLook(root)

	Characters.stun(model, Config.TACKLE_SELF_STUN)
	if not Characters.playerOf(model) then
		Motion.dive(model, dir, Config.TACKLE_SELF_STUN)
	end
	Remotes.Effect:FireAllClients("tackle", root.Position)

	-- Anyone the diver hits in the next half second goes flying.
	task.spawn(function()
		local hit: { [Model]: boolean } = {}
		local t0 = os.clock()
		while os.clock() - t0 < 0.5 and root.Parent do
			for _, enemy in Characters.enemiesNear(team, root.Position, Config.TACKLE_RANGE, Characters.courtOf(model)) do
				if not hit[enemy] then
					hit[enemy] = true
					local hadBall = enemy:GetAttribute("HasBall")
					if not Characters.knockback(enemy, dir * 40 + Vector3.new(0, 28, 0), Config.TACKLE_STUN) then
						continue
					end
					Characters.addStat(model, "Shoves", 1)
					Characters.hit(model, enemy, if hadBall then "steal" else "tackle")
					Remotes.Effect:FireAllClients("tackleHit", (Characters.root(enemy) or root).Position)
					if hadBall then
						Characters.announce(
							Characters.courtOf(model),
							"FLYING TACKLE! "
								.. Characters.displayName(model)
								.. " flattened "
								.. Characters.displayName(enemy),
							Color3.fromRGB(255, 120, 60),
							true
						)
					end
				end
			end
			task.wait()
		end
	end)
	return true
end

-- Seconds until a move is ready again (used by bots).
function CombatService.cooldownLeft(model: Model, move: string): number
	local cds = cooldowns[model]
	return if cds and cds[move] then math.max(0, cds[move] - os.clock()) else 0
end

return CombatService
