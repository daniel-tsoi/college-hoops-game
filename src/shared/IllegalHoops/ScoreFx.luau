-- Score effects: cosmetic bursts that play when you score, Common to Mythical.
-- You earn them from the drop at the end of every Illegal Hoops game (the MVP
-- rolls twice) and equip one from the Tab panel. The client draws them.
local ScoreFx = {}

export type Rarity = { id: string, color: Color3, weight: number, rank: number }
export type Fx = { id: string, name: string, rarity: string, blurb: string }

ScoreFx.RARITIES = {
	Common = { id = "Common", color = Color3.fromRGB(190, 196, 206), weight = 55, rank = 1 },
	Rare = { id = "Rare", color = Color3.fromRGB(70, 160, 255), weight = 28, rank = 2 },
	Epic = { id = "Epic", color = Color3.fromRGB(180, 90, 255), weight = 12, rank = 3 },
	Legendary = { id = "Legendary", color = Color3.fromRGB(255, 190, 40), weight = 4.5, rank = 4 },
	Mythical = { id = "Mythical", color = Color3.fromRGB(255, 70, 120), weight = 0.5, rank = 5 },
} :: { [string]: Rarity }

ScoreFx.ORDER = { "Common", "Rare", "Epic", "Legendary", "Mythical" }

ScoreFx.LIST = {
	{ id = "Spark", name = "Spark", rarity = "Common", blurb = "A pop of sparks off the rim" },
	{ id = "Swish", name = "Swish Ring", rarity = "Common", blurb = "A white ring drops through the net" },
	{ id = "Confetti", name = "Confetti", rarity = "Rare", blurb = "Team-colour confetti cannon" },
	{ id = "Splash", name = "Splash", rarity = "Rare", blurb = "A wave of water off the backboard" },
	{ id = "NeonRing", name = "Neon Shockwave", rarity = "Epic", blurb = "A neon ring rolls across the court" },
	{ id = "Lightning", name = "Lightning", rarity = "Epic", blurb = "A bolt strikes the rim" },
	{ id = "Inferno", name = "Inferno", rarity = "Legendary", blurb = "The rim bursts into flames" },
	{ id = "Fireworks", name = "Fireworks", rarity = "Legendary", blurb = "Fireworks over the court" },
	{ id = "Crown", name = "Crown", rarity = "Mythical", blurb = "A golden crown over the scorer" },
	{ id = "Galaxy", name = "Galaxy", rarity = "Mythical", blurb = "The hoop opens up into the stars" },
} :: { Fx }

ScoreFx.BY_ID = {} :: { [string]: Fx }
for _, fx in ScoreFx.LIST do
	ScoreFx.BY_ID[fx.id] = fx
end

function ScoreFx.get(id: string?): Fx?
	return if id then ScoreFx.BY_ID[id] else nil
end

function ScoreFx.color(id: string?): Color3
	local fx = ScoreFx.get(id)
	return if fx then ScoreFx.RARITIES[fx.rarity].color else Color3.new(1, 1, 1)
end

-- One drop: pick a rarity by weight, then an effect of that rarity.
function ScoreFx.roll(rng: Random): Fx
	local total = 0
	for _, r in ScoreFx.RARITIES do
		total += r.weight
	end
	local pick = rng:NextNumber() * total
	local rarity = "Common"
	for _, id in ScoreFx.ORDER do
		pick -= ScoreFx.RARITIES[id].weight
		if pick <= 0 then
			rarity = id
			break
		end
	end
	local pool = {}
	for _, fx in ScoreFx.LIST do
		if fx.rarity == rarity then
			table.insert(pool, fx)
		end
	end
	return pool[rng:NextInteger(1, #pool)]
end

return ScoreFx
