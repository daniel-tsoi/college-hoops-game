-- Illegal Hoops: a street-basketball side mode with shoves, tackles and dunks.
-- The park (several courts) sits in front of the lobby spawn; players walk onto
-- pads or use the lobby button / court picker.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops").Remotes)
local CourtBuilder = require(script.CourtBuilder)
local BallService = require(script.BallService)
local CombatService = require(script.CombatService)
local MatchService = require(script.MatchService)
local DebugService = require(script.DebugService)
local AbilityService = require(script.AbilityService)
local ItemService = require(script.ItemService)
local MoveService = require(script.MoveService)
local FxService = require(script.FxService)

CourtBuilder.build()
BallService.init()
AbilityService.init()
ItemService.init()
MatchService.init()
DebugService.spawnBoxes = function(court: string)
	for _ = 1, 4 do
		ItemService.spawnBox(court)
	end
end
DebugService.endGame = MatchService.debugEnd
DebugService.init()

Remotes.Action.OnServerEvent:Connect(function(player: Player, action: unknown, arg: unknown, arg2: unknown)
	local model = player.Character
	if not model or typeof(action) ~= "string" then
		return
	end
	if action == "Join" then
		MatchService.join(player)
		return
	elseif action == "Leave" then
		MatchService.leave(player)
		return
	elseif action == "Queue" and typeof(arg) == "string" then
		MatchService.queue(player, arg)
		return
	elseif action == "FxEquip" and typeof(arg) == "string" then
		FxService.equip(player, arg)
		return
	end
	if not player:GetAttribute("HoopsTeam") then
		return
	end
	if action == "Shoot" then
		BallService.shoot(model, if typeof(arg) == "number" and arg == arg then arg else 0)
	elseif action == "Pass" then
		BallService.pass(model, if typeof(arg) == "Vector3" then arg else nil)
	elseif action == "PassTo" then
		-- 1/2/3: pass to that teammate (the server checks they're on your team).
		if typeof(arg) == "Instance" and arg:IsA("Model") then
			BallService.pass(model, nil, arg)
		end
	elseif action == "Steal" then
		BallService.steal(model)
	elseif action == "Block" then
		BallService.block(model)
	elseif action == "Guard" then
		model:SetAttribute("Guarding", if arg == true and not BallService.has(model) then true else nil)
	elseif action == "Shove" then
		CombatService.shove(model)
	elseif action == "Tackle" then
		CombatService.tackle(model, if typeof(arg) == "Vector3" then arg else nil)
	elseif action == "Ability" then
		AbilityService.activate(model)
	elseif action == "Item" then
		ItemService.use(model)
	elseif action == "Move" and typeof(arg) == "string" then
		MoveService.perform(model, arg, if typeof(arg2) == "Vector3" then arg2 else nil)
	end
end)
