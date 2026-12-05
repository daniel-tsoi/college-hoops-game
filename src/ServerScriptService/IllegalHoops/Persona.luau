-- Who each athlete is playing as: the card the join wheel landed on (players)
-- or the Best Team card a bot was built from. Stats are 0-99 like the card game.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Database = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("PlayerDatabase"))

local Persona = {}
Persona.STAT_CAP = 92

export type Stats = { shooting: number, dribbling: number, defense: number, speed: number, stamina: number }
export type Persona = {
	id: string?,
	name: string,
	position: string,
	overall: number,
	hof: boolean,
	nonCollege: boolean?,
	school: string?,
	stats: Stats,
}

-- Keyed by Player (survives respawns) or by bot Model.
local personas: { [any]: Persona } = setmetatable({}, { __mode = "k" }) :: any

local STREET: Persona = {
	name = "Street Baller",
	position = "SF",
	overall = 70,
	hof = false,
	stats = { shooting = 66, dribbling = 66, defense = 66, speed = 66, stamina = 66 },
}

-- Card stats with the rarity multiplier applied once, as PlayerDatabase asks.
function Persona.fromCard(card: any): Persona
	local base = card and card.id and Database.ById[card.id] or card
	if not base or not base.attributes then
		return {
			id = card and card.id,
			name = (card and card.name) or STREET.name,
			position = (card and card.position) or STREET.position,
			overall = (card and card.overall) or STREET.overall,
			hof = false,
			stats = table.clone(STREET.stats),
		}
	end
	local mult = base.statMultiplier or 1
	-- Street balance: nobody's stat goes past STAT_CAP, so a Hall of Famer from
	-- the wheel is the best on the court but still stoppable.
	local function stat(v: number): number
		return math.clamp(math.round(v * mult), 1, Persona.STAT_CAP)
	end
	local a = base.attributes
	return {
		id = base.id,
		name = base.name,
		position = base.position or "SF",
		overall = base.overall or 70,
		hof = base.rarity == "HOF",
		nonCollege = base.sourceType == "NON_COLLEGE",
		school = base.school,
		stats = {
			shooting = stat(a.shooting),
			dribbling = stat(a.dribbling),
			defense = stat(a.defense),
			speed = stat(a.speed),
			stamina = stat(a.stamina),
		},
	}
end

local function ownerOf(model: Model): any
	return Players:GetPlayerFromCharacter(model) or model
end

function Persona.set(owner: any, persona: Persona)
	personas[owner] = persona
	if typeof(owner) == "Instance" and owner:IsA("Player") then
		owner:SetAttribute("HoopsPersona", HttpService:JSONEncode(persona))
		-- Read by the client every frame for sprint speed and stamina drain.
		owner:SetAttribute("HoopsSpeedStat", persona.stats.speed)
		owner:SetAttribute("HoopsStaminaStat", persona.stats.stamina)
	elseif typeof(owner) == "Instance" and owner:IsA("Model") then
		owner:SetAttribute("Position", persona.position)
		owner:SetAttribute("HOF", persona.hof or nil)
		owner:SetAttribute("NonCollege", persona.nonCollege or nil)
	end
end

function Persona.clear(owner: any)
	personas[owner] = nil
	if typeof(owner) == "Instance" and owner:IsA("Player") then
		owner:SetAttribute("HoopsPersona", nil)
		owner:SetAttribute("HoopsSpeedStat", nil)
		owner:SetAttribute("HoopsStaminaStat", nil)
	end
end

function Persona.of(model: Model?): Persona
	if not model then
		return STREET
	end
	return personas[ownerOf(model)] or STREET
end

-- 0 at 50, 1 at 99.
function Persona.factor(model: Model?, stat: string): number
	local value = (Persona.of(model).stats :: any)[stat] or 66
	return math.clamp((value - 50) / 49, 0, 1)
end

return Persona
