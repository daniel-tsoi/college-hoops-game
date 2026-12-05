-- The join wheel: every time you step on the court you spin for who you play as.
-- Eight slices of college players; usually one is a legend slice (2.5% each):
-- a Hall of Famer or a non-college pro, drawn from both pools equally.
-- Land on one and the card is yours in Build a College Basketball Squad.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.IllegalHoops.Config)
local Remotes = require(Shared.IllegalHoops.Remotes)
local Database = require(Shared:WaitForChild("PlayerDatabase"))
local Persona = require(script.Parent.Persona)
local Characters = require(script.Parent.Characters)

local WheelService = {}

local rng = Random.new()

-- Hall of Famers and non-college pros share the 2.5% legend slices.
local SPECIAL = {}
for _, card in Database.HOFPlayers do
	table.insert(SPECIAL, card)
end
for _, card in Database.NonCollegePlayers do
	table.insert(SPECIAL, card)
end
local function isSpecial(card: any): boolean
	return card.rarity == "HOF" or card.sourceType == "NON_COLLEGE"
end
WheelService.isSpecial = isSpecial
WheelService.forceHof = false -- Studio debug: next spin lands on a Hall of Famer

local function pickHofCount(): number
	local total = 0
	for _, entry in Config.WHEEL_HOF_COUNT do
		total += entry.weight
	end
	local roll = rng:NextNumber() * total
	for _, entry in Config.WHEEL_HOF_COUNT do
		roll -= entry.weight
		if roll <= 0 then
			return entry.count
		end
	end
	return 1
end

local function sample(pool: { any }, count: number, taken: { [string]: boolean }): { any }
	local out = {}
	local guard = 0
	while #out < count and guard < count * 20 do
		guard += 1
		local card = pool[rng:NextInteger(1, #pool)]
		if not taken[card.id] then
			taken[card.id] = true
			table.insert(out, card)
		end
	end
	return out
end

-- Returns the slices and the winning index.
-- lucky: a Lucky Spin adds one more Hall of Fame slice.
function WheelService.roll(lucky: boolean?): ({ any }, number)
	local hofCount = math.min(pickHofCount() + (if lucky then 1 else 0), #SPECIAL)
	if WheelService.forceHof then
		hofCount = math.max(hofCount, 1)
	end
	local taken = {}
	local hofs = sample(SPECIAL, hofCount, taken)
	-- Mostly regular college cards, with the odd All-Star for spice.
	local others = sample(Database.Players, Config.WHEEL_SLOTS - #hofs - 1, taken)
	for _, card in sample(Database.AllStarPlayers, 1, taken) do
		table.insert(others, card)
	end

	-- Scatter the HOF slices around the wheel.
	local slots = {}
	for _, card in others do
		table.insert(slots, card)
	end
	for _, card in hofs do
		table.insert(slots, rng:NextInteger(1, #slots + 1), card)
	end

	local hofWeight = Config.WHEEL_HOF_CHANCE
	local otherWeight = (1 - hofWeight * #hofs) / math.max(1, #slots - #hofs)
	local winner = 1
	if WheelService.forceHof and #hofs > 0 then
		WheelService.forceHof = false
		for i, card in slots do
			if isSpecial(card) then
				winner = i
				break
			end
		end
	else
		local roll = rng:NextNumber()
		for i, card in slots do
			roll -= if isSpecial(card) then hofWeight else otherWeight
			if roll <= 0 then
				winner = i
				break
			end
			winner = i
		end
	end
	return slots, winner
end

local function rewards(): BindableFunction?
	return ServerScriptService:FindFirstChild("IllegalHoopsRewards") :: BindableFunction?
end

function WheelService.spin(player: Player)
	-- Every few spins in a session is a Lucky Spin with an extra HOF slice.
	local count = (player:GetAttribute("HoopsSpins") or 0) + 1
	player:SetAttribute("HoopsSpins", count)
	local lucky = count % Config.WHEEL_LUCKY_EVERY == 0
	local slots, winner = WheelService.roll(lucky)
	local view = {}
	for _, card in slots do
		local p = Persona.fromCard(card)
		table.insert(view, {
			name = p.name,
			position = p.position,
			overall = p.overall,
			hof = p.hof or p.nonCollege, -- the client draws both as legend slices
			nonCollege = p.nonCollege,
			school = p.school,
			stats = p.stats,
		})
	end
	Remotes.Wheel:FireClient(player, view, winner, Config.WHEEL_SPIN_TIME, {
		lucky = lucky,
		untilLucky = Config.WHEEL_LUCKY_EVERY - count % Config.WHEEL_LUCKY_EVERY,
	})

	local won = Persona.fromCard(slots[winner])
	player:SetAttribute("HoopsWheelSpinning", true)
	task.delay(Config.WHEEL_SPIN_TIME, function()
		player:SetAttribute("HoopsWheelSpinning", nil)
		if player.Parent == nil or not player:GetAttribute("HoopsTeam") then
			return
		end
		Persona.set(player, won)
		if won.hof or won.nonCollege then
			local what = if won.hof then "Hall of Famer " else "non-college legend "
			Characters.announce(
				player:GetAttribute("HoopsCourt"),
				player.DisplayName .. " PULLED " .. string.upper(won.name) .. "!",
				Color3.fromRGB(255, 215, 60)
			)
			Remotes.Feed:FireAllClients(
				player.DisplayName .. " unlocked " .. what .. won.name,
				Color3.fromRGB(255, 215, 60)
			)
			local fn = rewards()
			if fn and won.id then
				task.spawn(function()
					local ok, code = pcall(fn.Invoke, fn, player, "HOF", won.id)
					if not ok or code ~= "HOF_GRANTED" then
						warn("[IllegalHoops] HOF grant failed: " .. tostring(code))
					end
				end)
			end
		end
	end)
end

function WheelService.payCash(player: Player, amount: number)
	local fn = rewards()
	if fn and amount > 0 then
		task.spawn(function()
			pcall(fn.Invoke, fn, player, "Cash", amount)
		end)
	end
end

return WheelService
