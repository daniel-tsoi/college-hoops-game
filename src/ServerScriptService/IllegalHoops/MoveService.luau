-- Dribble moves for the ball carrier: hesi (Z), step-back (X), spin (C).
-- A good move can break a defender's ankles; the shot right after a move
-- becomes a pull-up or step-back jumper (see BallService).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Motion = require(Shared.Motion)
local Characters = require(script.Parent.Characters)
local Persona = require(script.Parent.Persona)
local BallService = require(script.Parent.BallService)

local MoveService = {}

local FLAT = Vector3.new(1, 0, 1)
local cooldowns: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local MOVES = {
	hesi = { cooldown = Config.HESI_COOLDOWN, speed = 30, back = false, time = 0.3, turns = 0, label = "HESI" },
	stepback = {
		cooldown = Config.STEPBACK_COOLDOWN,
		speed = 30,
		back = true,
		time = 0.28,
		turns = 0,
		label = "STEP-BACK",
	},
	spin = { cooldown = Config.SPIN_COOLDOWN, speed = 26, back = false, time = 0.45, turns = 1, label = "SPIN MOVE" },
}

-- Sends the motion: players move their own character on their client.
local function burst(model: Model, velocity: Vector3, time: number, turns: number)
	local player = Characters.playerOf(model)
	if player then
		Remotes.Burst:FireClient(player, velocity, time, turns)
	else
		Motion.burst(model, velocity, time, turns)
	end
end

function MoveService.cooldownLeft(model: Model): number
	return math.max(0, (cooldowns[model] or 0) - os.clock())
end

function MoveService.perform(model: Model, kind: string, dirHint: Vector3?): boolean
	local move = MOVES[kind]
	if not move or not BallService.has(model) or model:GetAttribute("Inbounding") then
		return false
	end
	if Characters.isStunned(model) or model:GetAttribute("Dunking") or MoveService.cooldownLeft(model) > 0 then
		return false
	end
	local root = Characters.root(model)
	if not root then
		return false
	end
	-- Better handles, shorter cooldowns.
	cooldowns[model] = os.clock() + move.cooldown * (1 - 0.35 * Persona.factor(model, "dribbling"))

	local dir = if dirHint and (dirHint * FLAT).Magnitude > 0.01
		then (dirHint * FLAT).Unit
		else root.CFrame.LookVector * FLAT
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(1, 0, 0)
	burst(model, dir * (if move.back then -move.speed else move.speed), move.time, move.turns)
	if kind == "spin" then
		Characters.setFor(model, "SpinUntil", move.time + 0.15)
	end
	BallService.noteMove(model, kind)
	Remotes.Effect:FireAllClients("move", root.Position, move.label)

	-- Ankle breaker: defenders in front may stumble. Handles vs their defense.
	local team = Characters.teamOf(model)
	for _, enemy in Characters.enemiesNear(team, root.Position, 9, Characters.courtOf(model)) do
		local eroot = Characters.root(enemy)
		if eroot and not Characters.isStunned(enemy) then
			local offset = (eroot.Position - root.Position) * FLAT
			local inFront = offset.Magnitude < 2.5 or offset.Unit:Dot(dir) > 0.1
			local chance = math.clamp(
				0.3
					+ (Persona.factor(model, "dribbling") - Persona.factor(enemy, "defense")) * 0.5
					+ (if kind == "hesi" then 0.1 else 0),
				0.12,
				0.75
			)
			if inFront and math.random() < chance then
				local side = dir:Cross(Vector3.yAxis)
				side = if side:Dot(offset) < 0 then -side else side
				if Characters.knockback(enemy, side * 14 + Vector3.new(0, 8, 0), 1.3) then
					Characters.hit(model, enemy, "ankles")
					Characters.addStat(model, "Ankles", 1)
					Remotes.Effect:FireAllClients("ankles", eroot.Position)
					Characters.announce(
						Characters.courtOf(model),
						Characters.displayName(model) .. " BROKE " .. Characters.displayName(enemy) .. "'S ANKLES",
						Color3.fromRGB(120, 220, 255),
						true
					)
					Characters.feed(
						Characters.displayName(model) .. " broke " .. Characters.displayName(enemy) .. "'s ankles",
						Color3.fromRGB(120, 220, 255)
					)
				end
				break
			end
		end
	end
	return true
end

return MoveService
