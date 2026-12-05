-- Mystery box items. Pure data so the server, bots and HUD agree.
local Items = {}

export type Item = { id: string, name: string, color: Color3, weight: number, comeback: number, blurb: string }

Items.LIST = {
	{
		id = "Rocket",
		name = "Rocket Sneakers",
		color = Color3.fromRGB(255, 120, 40),
		weight = 18,
		comeback = 1,
		blurb = "Huge speed for 5s",
	},
	{
		id = "Freeze",
		name = "Freeze Ray",
		color = Color3.fromRGB(120, 220, 255),
		weight = 16,
		comeback = 1.2,
		blurb = "Freezes the nearest enemy you face",
	},
	{
		id = "Banana",
		name = "Banana Peel",
		color = Color3.fromRGB(255, 230, 60),
		weight = 18,
		comeback = 0.8,
		blurb = "Drop a peel. They slip, they fumble",
	},
	{
		id = "Magnet",
		name = "Ball Magnet",
		color = Color3.fromRGB(230, 60, 90),
		weight = 10,
		comeback = 2,
		blurb = "Yank the ball to you",
	},
	{
		id = "Bubble",
		name = "Bubble Shield",
		color = Color3.fromRGB(140, 120, 255),
		weight = 16,
		comeback = 0.8,
		blurb = "Can't be shoved for 6s",
	},
	{
		id = "Thunder",
		name = "Thunder Clap",
		color = Color3.fromRGB(255, 255, 140),
		weight = 8,
		comeback = 1.8,
		blurb = "Blast everyone around you",
	},
	{
		id = "Giant",
		name = "Giant Mode",
		color = Color3.fromRGB(80, 230, 120),
		weight = 6,
		comeback = 2,
		blurb = "Grow huge for 8s",
	},
} :: { Item }

Items.BY_ID = {} :: { [string]: Item }
for _, item in Items.LIST do
	Items.BY_ID[item.id] = item
end

-- deficit: how many points the picker's team is behind (negative = ahead).
-- Losing teams roll the comeback items more often.
function Items.roll(deficit: number, rng: Random?): Item
	local r = rng or Random.new()
	local boost = math.clamp(deficit / 8, -0.5, 1.5)
	local total = 0
	local weights = {}
	for i, item in Items.LIST do
		local w = item.weight * math.max(0.2, 1 + (item.comeback - 1) * boost)
		weights[i] = w
		total += w
	end
	local pick = r:NextNumber() * total
	for i, item in Items.LIST do
		pick -= weights[i]
		if pick <= 0 then
			return item
		end
	end
	return Items.LIST[1]
end

return Items
