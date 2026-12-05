-- Illegal Hoops remotes: created by the server, waited on by clients.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local NAMES = {
	-- client -> server: Join | Leave | Queue(courtId) | Shoot(charge) | Pass(dir) | Steal | Block
	-- | Guard(on) | Shove | Tackle(dir) | Ability | Item | Move(kind, dir) | FxEquip(fxId)
	"Action",
	"Knockback", -- server -> client: (velocity, stun)
	"Dunk", -- server -> client: (rimPos, travel, hang)
	"Announce", -- server -> players on / watching one court: (text, color?, small?)
	"Effect", -- server -> clients: (kind, position, extra?, who?) — clients skip far-away ones
	"Wheel", -- server -> client: (slots, winIndex, spinTime)
	"Feed", -- server -> clients: (text, color?) one line in the event feed
	"Burst", -- server -> client: (velocity) a short shove of my own character (moves, items)
	"Results", -- server -> clients: (summary table) end-of-game screen
}

local Remotes = {}

if RunService:IsServer() then
	local folder = ReplicatedStorage:FindFirstChild("IllegalHoopsRemotes") or Instance.new("Folder")
	folder.Name = "IllegalHoopsRemotes"
	folder.Parent = ReplicatedStorage
	for _, name in NAMES do
		local remote = folder:FindFirstChild(name) or Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		Remotes[name] = remote
	end
else
	local folder = ReplicatedStorage:WaitForChild("IllegalHoopsRemotes")
	for _, name in NAMES do
		Remotes[name] = folder:WaitForChild(name)
	end
end

return Remotes
