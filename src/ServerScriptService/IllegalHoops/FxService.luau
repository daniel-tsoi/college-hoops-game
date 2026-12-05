-- Score effects a player owns and has equipped. Saved in the College Hoops
-- profile through the IllegalHoopsRewards BindableFunction (kinds Fx, FxEquip,
-- FxGet). Players see their collection in attributes:
--   HoopsFx       the equipped effect id
--   HoopsFxOwned  JSON { [fxId] = count }
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ScoreFx = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops").ScoreFx)

local FxService = {}

local rng = Random.new()
local owned: { [Player]: { [string]: number } } = {}
local loaded: { [Player]: boolean } = {}

local function rewards(): BindableFunction?
	return ServerScriptService:FindFirstChild("IllegalHoopsRewards") :: BindableFunction?
end

local function publish(player: Player)
	player:SetAttribute("HoopsFxOwned", HttpService:JSONEncode(owned[player] or {}))
end

-- Loads the collection once per session (in the background).
function FxService.load(player: Player)
	if loaded[player] then
		return
	end
	loaded[player] = true
	owned[player] = owned[player] or {}
	task.spawn(function()
		local fn = rewards()
		if not fn then
			publish(player)
			return
		end
		local ok, data = pcall(fn.Invoke, fn, player, "FxGet")
		if ok and typeof(data) == "table" then
			for id, count in data.owned or {} do
				if ScoreFx.get(id) and typeof(count) == "number" then
					owned[player][id] = count
				end
			end
			if typeof(data.equip) == "string" and ScoreFx.get(data.equip) then
				player:SetAttribute("HoopsFx", data.equip)
			end
		else
			loaded[player] = nil -- try again next game
		end
		publish(player)
	end)
end

function FxService.equipped(player: Player?): string?
	return if player then player:GetAttribute("HoopsFx") else nil
end

function FxService.equip(player: Player, id: string)
	if id ~= "" and not (owned[player] or {})[id] then
		return
	end
	player:SetAttribute("HoopsFx", if id == "" then nil else id)
	local fn = rewards()
	if fn then
		task.spawn(pcall, fn.Invoke, fn, player, "FxEquip", id)
	end
end

-- End-of-game drop. Returns the effect won.
function FxService.drop(player: Player): ScoreFx.Fx
	local fx = ScoreFx.roll(rng)
	owned[player] = owned[player] or {}
	owned[player][fx.id] = (owned[player][fx.id] or 0) + 1
	publish(player)
	-- First effect you ever get is equipped for you.
	if not player:GetAttribute("HoopsFx") then
		player:SetAttribute("HoopsFx", fx.id)
	end
	local fn = rewards()
	if fn then
		task.spawn(function()
			pcall(fn.Invoke, fn, player, "Fx", fx.id)
			if player:GetAttribute("HoopsFx") == fx.id then
				pcall(fn.Invoke, fn, player, "FxEquip", fx.id)
			end
		end)
	end
	return fx
end

-- Studio debug: own every effect (not saved).
function FxService.debugGrantAll(player: Player)
	owned[player] = owned[player] or {}
	for _, fx in ScoreFx.LIST do
		owned[player][fx.id] = math.max(owned[player][fx.id] or 0, 1)
	end
	publish(player)
end

Players.PlayerRemoving:Connect(function(player)
	owned[player] = nil
	loaded[player] = nil
end)

return FxService
