-- Client-side body poses for R15 characters: jumpers, fadeaways, layups, dunks,
-- blocks, steal swipes, chest passes and the defensive guard stance. Each pose
-- bends a few Motor6D joints (C0) on top of whatever animation is playing,
-- then eases back. Runs on every client for every athlete it can see.
local TweenService = game:GetService("TweenService")

local Poses = {}

type JointPose = { [string]: { number } } -- joint name -> { x, y, z } degrees

local POSES: { [string]: { joints: JointPose, hold: number } } = {
	jumper = {
		hold = 0.45,
		joints = {
			RightShoulder = { 165, 0, 0 },
			LeftShoulder = { 140, 0, -15 },
			RightElbow = { 25, 0, 0 },
			RightHip = { 8, 0, 0 },
			LeftHip = { 8, 0, 0 },
		},
	},
	pullup = {
		hold = 0.4,
		joints = {
			RightShoulder = { 168, 0, 0 },
			LeftShoulder = { 140, 0, -15 },
			Waist = { 6, 0, 0 },
		},
	},
	stepback = {
		hold = 0.5,
		joints = {
			RightShoulder = { 165, 0, 0 },
			LeftShoulder = { 135, 0, -15 },
			Waist = { -12, 0, 0 },
			RightHip = { 25, 0, 0 },
			RightKnee = { -30, 0, 0 },
		},
	},
	fadeaway = {
		hold = 0.6,
		joints = {
			RightShoulder = { 160, 0, 0 },
			LeftShoulder = { 130, 0, -20 },
			Waist = { -24, 0, 0 },
			Neck = { 8, 0, 0 },
			LeftHip = { 30, 0, 0 },
			LeftKnee = { -40, 0, 0 },
		},
	},
	layup = {
		hold = 0.5,
		joints = {
			RightShoulder = { 172, 0, 0 },
			LeftShoulder = { 45, 0, -10 },
			RightHip = { 70, 0, 0 },
			RightKnee = { -80, 0, 0 },
		},
	},
	reverse = {
		hold = 0.5,
		joints = {
			RightShoulder = { 160, 0, 35 },
			LeftShoulder = { 30, 0, -25 },
			Waist = { 0, 40, 0 },
			LeftHip = { 65, 0, 0 },
			LeftKnee = { -75, 0, 0 },
		},
	},
	dunk = {
		hold = 0.7,
		joints = {
			RightShoulder = { 175, 0, 8 },
			LeftShoulder = { 175, 0, -8 },
			RightHip = { 40, 0, 0 },
			LeftHip = { 40, 0, 0 },
			RightKnee = { -70, 0, 0 },
			LeftKnee = { -70, 0, 0 },
		},
	},
	block = {
		hold = 0.45,
		joints = {
			RightShoulder = { 178, 0, 12 },
			LeftShoulder = { 178, 0, -12 },
			RightElbow = { 0, 0, 0 },
			LeftElbow = { 0, 0, 0 },
			Neck = { -10, 0, 0 },
		},
	},
	steal = {
		hold = 0.22,
		joints = {
			RightShoulder = { 75, 0, -25 },
			Waist = { 28, -20, 0 },
			RightHip = { -10, 0, 0 },
			LeftHip = { 25, 0, 0 },
			LeftKnee = { -25, 0, 0 },
		},
	},
	pass = {
		hold = 0.25,
		joints = {
			RightShoulder = { 88, 0, 10 },
			LeftShoulder = { 88, 0, -10 },
			RightElbow = { -5, 0, 0 },
			LeftElbow = { -5, 0, 0 },
		},
	},
	guard = {
		hold = 0,
		joints = {
			RightShoulder = { 25, 0, 65 },
			LeftShoulder = { 25, 0, -65 },
			RightElbow = { 20, 0, 0 },
			LeftElbow = { 20, 0, 0 },
			Waist = { 18, 0, 0 },
			RightHip = { 28, 0, 8 },
			LeftHip = { 28, 0, -8 },
			RightKnee = { -35, 0, 0 },
			LeftKnee = { -35, 0, 0 },
		},
	},
	inbound = {
		hold = 0,
		joints = {
			RightShoulder = { 165, 0, 10 },
			LeftShoulder = { 165, 0, -10 },
			RightElbow = { 40, 0, 0 },
			LeftElbow = { 40, 0, 0 },
		},
	},
}

-- joint -> original C0 (so every pose eases back to the real rest pose)
local rest: { [Motor6D]: CFrame } = setmetatable({}, { __mode = "k" }) :: any
local tokens: { [Motor6D]: number } = setmetatable({}, { __mode = "k" }) :: any
local held: { [Model]: string } = setmetatable({}, { __mode = "k" }) :: any

local NAMES = {}
for _, pose in POSES do
	for jointName in pose.joints do
		NAMES[jointName] = true
	end
end

local function joints(model: Model): { [string]: Motor6D }
	local out = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") and NAMES[d.Name] then
			out[d.Name] = d
		end
	end
	return out
end

local function target(joint: Motor6D, angles: { number }?): CFrame
	local base = rest[joint]
	if not base then
		base = joint.C0
		rest[joint] = base
	end
	if not angles then
		return base
	end
	return base * CFrame.Angles(math.rad(angles[1]), math.rad(angles[2]), math.rad(angles[3]))
end

local function ease(joint: Motor6D, goal: CFrame, time: number): number
	tokens[joint] = (tokens[joint] or 0) + 1
	TweenService:Create(joint, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { C0 = goal })
		:Play()
	return tokens[joint]
end

-- Plays a one-shot pose (`name` from POSES), then returns to rest or to a held pose.
function Poses.play(model: Model?, name: string)
	local pose = POSES[name]
	if not model or not model.Parent or not pose then
		return
	end
	local list = joints(model)
	local stamp: { [Motor6D]: number } = {}
	for jointName, angles in pose.joints do
		local joint = list[jointName]
		if joint then
			stamp[joint] = ease(joint, target(joint, angles), 0.1)
		end
	end
	task.delay(0.1 + pose.hold, function()
		local holdPose = held[model] and POSES[held[model]]
		for joint, t in stamp do
			if tokens[joint] == t and joint.Parent then
				local back = holdPose and holdPose.joints[joint.Name]
				ease(joint, target(joint, back), 0.25)
			end
		end
	end)
end

-- Holds a pose (guard stance, inbound) until cleared with nil.
function Poses.hold(model: Model, name: string?)
	if held[model] == name then
		return
	end
	local prev = held[model] and POSES[held[model]]
	held[model] = name
	local pose = name and POSES[name]
	local list = joints(model)
	for jointName, joint in list do
		local angles = pose and pose.joints[jointName]
		local was = prev and prev.joints[jointName]
		if angles or was then
			ease(joint, target(joint, angles), 0.18)
		end
	end
end

function Poses.has(name: string): boolean
	return POSES[name] ~= nil
end

return Poses
