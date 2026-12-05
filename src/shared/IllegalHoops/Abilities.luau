-- Signature abilities: one per position, plus Legend Mode for Hall of Famers.
local Abilities = {}

export type Ability = { id: string, name: string, blurb: string, color: Color3 }

Abilities.BY_POSITION = {
	PG = {
		id = "Ankles",
		name = "Ankle Breaker",
		blurb = "Everyone guarding you hits the floor",
		color = Color3.fromRGB(80, 200, 255),
	},
	SG = {
		id = "Heat",
		name = "Heat Check",
		blurb = "Every shot is a perfect release for 8s",
		color = Color3.fromRGB(255, 110, 40),
	},
	SF = {
		id = "Turbo",
		name = "Turbo",
		blurb = "Max speed, endless stamina for 8s",
		color = Color3.fromRGB(120, 255, 140),
	},
	PF = {
		id = "Bulldozer",
		name = "Bulldozer",
		blurb = "Can't be stopped; run people over for 8s",
		color = Color3.fromRGB(255, 200, 60),
	},
	C = {
		id = "Quake",
		name = "Earthquake",
		blurb = "Slam the floor and launch the paint",
		color = Color3.fromRGB(200, 140, 80),
	},
} :: { [string]: Ability }

-- Hall of Fame legends: 18s of unstoppable. Each legend has their own name for it.
Abilities.LEGEND = {
	id = "Legend",
	name = "Legend Mode",
	blurb = "Unstoppable: no shoves, no tackles, dunk from anywhere close",
	color = Color3.fromRGB(255, 215, 60),
} :: Ability
Abilities.LEGEND_NAMES = {
	["Shaquille O'Neal"] = "DIESEL MODE",
	["Michael Jordan"] = "AIR TAKEOVER",
	["Magic Johnson"] = "SHOWTIME",
	["Oscar Robertson"] = "BIG O",
	["Pete Maravich"] = "PISTOL MODE",
	["Jayson Tatum"] = "DEADEYE",
	["Derrick Rose"] = "ROSE BLOOM",
	["Kyrie Irving"] = "HANDLES MODE",
} :: { [string]: string }

function Abilities.forPersona(position: string?, hof: boolean?): Ability
	if hof then
		return Abilities.LEGEND
	end
	return Abilities.BY_POSITION[position or "SF"] or Abilities.BY_POSITION.SF
end

function Abilities.legendName(name: string?): string
	return (name and Abilities.LEGEND_NAMES[name]) or "LEGEND MODE"
end

return Abilities
