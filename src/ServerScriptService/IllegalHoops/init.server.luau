-- Illegal Hoops: a street-basketball side mode with shoves, tackles and dunks.
-- Players enter from the lobby button; the court sits far from the lobby.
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

CourtBuilder.build()
BallService.init()
AbilityService.init()
ItemService.init()
MatchService.init()
DebugService.spawnBoxes = function()
	for _ = 1, 4 do
		ItemService.spawnBox()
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
	end
	if not player:GetAttribute("HoopsTeam") then
		return
	end
	if action == "Shoot" then
		BallService.shoot(model, if typeof(arg) == "number" and arg == arg then arg else 0)
	elseif action == "Pass" then
		BallService.pass(model, if typeof(arg) == "Vector3" then arg else nil)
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
