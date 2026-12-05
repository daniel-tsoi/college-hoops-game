-- Character motion shared by server (bots) and client (the local player's own
-- character, which the client owns physically): knockbacks, dives and dunks.
local RunService = game:GetService("RunService")

local Motion = {}

-- Newer motions cancel older ones on the same character.
local tokens: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function parts(model: Model): (Humanoid?, BasePart?)
	return model:FindFirstChildOfClass("Humanoid"), model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function nextToken(model: Model): number
	local token = (tokens[model] or 0) + 1
	tokens[model] = token
	return token
end

local function getUpLater(model: Model, hum: Humanoid, token: number, delay: number)
	task.delay(delay, function()
		if model.Parent and tokens[model] == token and hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end)
end

-- Sends the character flying and tumbling, then stands it back up.
function Motion.knockback(model: Model, velocity: Vector3, stun: number)
	local hum, root = parts(model)
	if not hum or not root then
		return
	end
	local token = nextToken(model)
	hum:ChangeState(Enum.HumanoidStateType.Physics)
	root.AssemblyLinearVelocity = velocity
	root.AssemblyAngularVelocity = Vector3.new(math.random(-9, 9), math.random(-4, 4), math.random(-9, 9))
	getUpLater(model, hum, token, stun)
end

-- Flying tackle forward along dir (flat unit vector).
function Motion.dive(model: Model, dir: Vector3, recover: number)
	local hum, root = parts(model)
	if not hum or not root then
		return
	end
	local token = nextToken(model)
	hum:ChangeState(Enum.HumanoidStateType.Physics)
	root.CFrame = CFrame.lookAt(root.Position, root.Position + dir) * CFrame.Angles(-math.rad(55), 0, 0)
	root.AssemblyLinearVelocity = dir * 50 + Vector3.new(0, 14, 0)
	root.AssemblyAngularVelocity = Vector3.zero
	getUpLater(model, hum, token, recover)
end

-- Flies the character up to the rim, hangs, then drops.
function Motion.dunk(model: Model, rimPos: Vector3, travel: number, hang: number)
	local hum, root = parts(model)
	if not hum or not root then
		return
	end
	local token = nextToken(model)
	hum:ChangeState(Enum.HumanoidStateType.Physics)

	local start = root.Position
	local flat = Vector3.new(start.X - rimPos.X, 0, start.Z - rimPos.Z)
	local away = if flat.Magnitude > 0.1 then flat.Unit else Vector3.new(1, 0, 0)
	local finish = rimPos + away * 1.8 - Vector3.new(0, 2.4, 0)
	local t0 = os.clock()

	local conn: RBXScriptConnection
	conn = RunService.Heartbeat:Connect(function()
		if not root.Parent or tokens[model] ~= token then
			conn:Disconnect()
			return
		end
		local t = os.clock() - t0
		local a = math.min(t / travel, 1)
		local pos = start:Lerp(finish, a) + Vector3.new(0, math.sin(a * math.pi) * 5, 0)
		root.CFrame = CFrame.lookAt(pos, Vector3.new(rimPos.X, pos.Y, rimPos.Z))
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		if t >= travel + hang then
			conn:Disconnect()
			root.AssemblyLinearVelocity = away * 14
			hum:ChangeState(Enum.HumanoidStateType.Freefall)
		end
	end)
end

-- Dribble moves: slides the character along `velocity` (flat) for `duration`
-- seconds while it stays on its feet; `turns` full spins on the way.
function Motion.burst(model: Model, velocity: Vector3, duration: number, turns: number?)
	local hum, root = parts(model)
	if not hum or not root then
		return
	end
	local token = nextToken(model)
	local t0 = os.clock()
	local facing = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	facing = if facing.Magnitude > 0.01 then facing.Unit else Vector3.new(0, 0, -1)
	local spin = turns or 0
	if spin ~= 0 then
		hum.AutoRotate = false
	end
	local conn: RBXScriptConnection
	conn = RunService.Heartbeat:Connect(function()
		local t = os.clock() - t0
		if not root.Parent or tokens[model] ~= token or t >= duration then
			conn:Disconnect()
			hum.AutoRotate = true
			return
		end
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(velocity.X, v.Y, velocity.Z)
		if spin ~= 0 then
			local angle = (t / duration) * spin * math.pi * 2
			root.CFrame = CFrame.lookAt(root.Position, root.Position + facing) * CFrame.Angles(0, -angle, 0)
		end
	end)
end

return Motion
