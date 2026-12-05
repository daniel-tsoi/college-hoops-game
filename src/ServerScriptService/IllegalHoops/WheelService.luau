-- The join wheel: every time you step on the court you spin for who you play as.
-- Eight slices of college players; usually one is a Hall of Famer (2.5% each).
-- Land on a Hall of Famer and the card is yours in Build a College Basketball Squad.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.IllegalHoops.Config)
local Remotes = require(Shared.IllegalHoops.Remotes)
local Database = require(Shared:WaitForChild("PlayerDatabase"))
local Persona = require(script.Parent.Persona)

local WheelService = {}

local rng = Random.new()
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
	local hofCount = math.min(pickHofCount() + (if lucky then 1 else 0), #Database.HOFPlayers)
	if WheelService.forceHof then
		hofCount = math.max(hofCount, 1)
	end
	local taken = {}
	local hofs = sample(Database.HOFPlayers, hofCount, taken)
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
			if card.rarity == "HOF" then
				winner = i
				break
			end
		end
	else
		local roll = rng:NextNumber()
		for i, card in slots do
			roll -= if card.rarity == "HOF" then hofWeight else otherWeight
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
			hof = p.hof,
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
		if won.hof then
			Remotes.Announce:FireAllClients(
				player.DisplayName .. " PULLED " .. string.upper(won.name) .. "!",
				Color3.fromRGB(255, 215, 60)
			)
			Remotes.Feed:FireAllClients(
				player.DisplayName .. " unlocked Hall of Famer " .. won.name,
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
