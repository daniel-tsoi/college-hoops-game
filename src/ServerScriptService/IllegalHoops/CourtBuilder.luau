-- Builds the Illegal Hoops park in front of the College Hoops lobby spawn:
-- every court in Courts.LIST gets an oak-plank floor fenced with stacked oak
-- logs, its hoop(s), lanterns, a status sign and queue / join pads. Each court
-- is built around (0, 0, 0) and then moved to its origin.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Courts = require(Shared.Courts)

local CourtBuilder = {}

local LINE_Y = Config.FLOOR_Y + 0.02
local WHITE = Color3.fromRGB(245, 240, 228)
local OAK = Color3.fromRGB(196, 146, 92)
local OAK_DARK = Color3.fromRGB(120, 82, 48)
local BARK = Color3.fromRGB(86, 60, 38)

local folder: Model
local court: Courts.Court
local signs: { [string]: { title: TextLabel, status: TextLabel } } = {}
local padLabels: { [string]: { [number]: { part: BasePart, label: TextLabel, team: string, slot: number } } } = {}

local function part(props: { [string]: any }, parent: Instance?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent or folder
	return p
end

local function decor(p: Part): Part
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	return p
end

-- Painted line on the floor between two flat points.
local function line(a: Vector3, b: Vector3, color: Color3?, width: number?)
	local w = width or 0.4
	local pa = Vector3.new(a.X, LINE_Y, a.Z)
	local pb = Vector3.new(b.X, LINE_Y, b.Z)
	local len = (pb - pa).Magnitude
	decor(part({
		Name = "Line",
		Size = Vector3.new(w, 0.04, len + w),
		CFrame = CFrame.lookAt((pa + pb) / 2, pb),
		Color = color or WHITE,
		Material = Enum.Material.SmoothPlastic,
	}))
end

local function arc(center: Vector3, radius: number, from: number, to: number, segments: number, color: Color3?)
	local prev: Vector3? = nil
	for i = 0, segments do
		local a = from + (to - from) * i / segments
		local p = center + Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
		if prev then
			line(prev, p, color)
		end
		prev = p
	end
end

-- Thin 3D rod between two points.
local function rod(a: Vector3, b: Vector3, thickness: number, props: { [string]: any }): Part
	local p = part(props)
	p.Size = Vector3.new(thickness, thickness, (b - a).Magnitude)
	p.CFrame = CFrame.lookAt((a + b) / 2, b)
	return p
end

-- A round oak log lying between two points.
local function log(a: Vector3, b: Vector3, radius: number): Part
	local len = (b - a).Magnitude
	local p = part({
		Name = "OakLog",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(len, radius * 2, radius * 2),
		-- Cylinders run along X, so turn the look direction into the X axis.
		CFrame = CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.rad(90), 0),
		Color = BARK,
		Material = Enum.Material.Wood,
	})
	-- Pale end rings so the logs read as cut timber.
	for _, endPoint in { a, b } do
		local cap = decor(part({
			Name = "LogEnd",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.12, radius * 1.85, radius * 1.85),
			CFrame = CFrame.lookAt(endPoint, endPoint + (b - a).Unit) * CFrame.Angles(0, math.rad(90), 0),
			Color = Color3.fromRGB(222, 184, 128),
			Material = Enum.Material.Wood,
		}))
		cap.Parent = p
	end
	return p
end

local function hoopX(): number
	return court.length / 2 - Courts.HOOP_IN
end

local function buildFloor()
	local L, W = court.length, court.width
	local half = court.kind == "half"
	-- Oak plank floor, in strips so the grain alternates like a real gym floor.
	local strips = math.max(6, math.floor(W / 7))
	local stripW = (W + 8) / strips
	for i = 0, strips - 1 do
		part({
			Name = "OakFloor",
			Size = Vector3.new(L + 8, 0.2, stripW),
			Position = Vector3.new(0, Config.FLOOR_Y - 0.1, -(W + 8) / 2 + stripW * (i + 0.5)),
			Color = if i % 2 == 0 then OAK else Color3.fromRGB(186, 136, 84),
			Material = Enum.Material.WoodPlanks,
		})
	end
	-- Fill between the floor and the fence.
	part({
		Name = "Apron",
		Size = Vector3.new(L + Courts.FENCE * 2 + 2, 0.2, W + Courts.FENCE * 2 + 2),
		Position = Vector3.new(0, Config.FLOOR_Y - 0.12, 0),
		Color = Color3.fromRGB(70, 62, 56),
		Material = Enum.Material.Asphalt,
	})

	local hx, hz = L / 2, W / 2
	line(Vector3.new(-hx, 0, -hz), Vector3.new(hx, 0, -hz))
	line(Vector3.new(-hx, 0, hz), Vector3.new(hx, 0, hz))
	line(Vector3.new(-hx, 0, -hz), Vector3.new(-hx, 0, hz), if half then Color3.fromRGB(255, 200, 60) else nil)
	line(Vector3.new(hx, 0, -hz), Vector3.new(hx, 0, hz))
	if not half then
		line(Vector3.new(0, 0, -hz), Vector3.new(0, 0, hz))
		arc(Vector3.zero, 8, 0, math.pi * 2, 28)
		decor(part({
			Name = "CenterDisc",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.03, 15, 15),
			CFrame = CFrame.new(0, LINE_Y - 0.004, 0) * CFrame.Angles(0, 0, math.rad(90)),
			Color = Color3.fromRGB(150, 40, 34),
			Material = Enum.Material.SmoothPlastic,
		}))
	else
		-- Half court: the check spot at the top of the arc.
		local check = Courts.checkSpot(court) - court.origin
		arc(Vector3.new(check.X, 0, 0), 2.5, 0, math.pi * 2, 16, Color3.fromRGB(255, 200, 60))
	end

	for _, s in (if half then { 1 } else { -1, 1 }) do
		local rimX = s * hoopX()
		local center = Vector3.new(rimX, 0, 0)
		local keyLen, keyW = 22, 16
		decor(part({
			Name = "Key",
			Size = Vector3.new(keyLen, 0.03, keyW),
			Position = Vector3.new(s * (hx - keyLen / 2), LINE_Y - 0.005, 0),
			Color = Config.TEAMS[if s > 0 then "Blue" else "Red"].color:Lerp(OAK_DARK, 0.35),
			Material = Enum.Material.WoodPlanks,
		}))
		local ftX = s * (hx - keyLen)
		line(Vector3.new(ftX, 0, -keyW / 2), Vector3.new(ftX, 0, keyW / 2))
		line(Vector3.new(s * hx, 0, -keyW / 2), Vector3.new(ftX, 0, -keyW / 2))
		line(Vector3.new(s * hx, 0, keyW / 2), Vector3.new(ftX, 0, keyW / 2))
		if s > 0 then
			arc(Vector3.new(ftX, 0, 0), keyW / 2, math.pi / 2, math.pi * 1.5, 14)
			arc(center, 5, math.pi / 2, math.pi * 1.5, 10)
		else
			arc(Vector3.new(ftX, 0, 0), keyW / 2, -math.pi / 2, math.pi / 2, 14)
			arc(center, 5, -math.pi / 2, math.pi / 2, 10)
		end
		-- Three point line: arc toward mid court, straight to the baseline
		local r = Config.THREE_RADIUS
		local edge = math.asin(math.min(1, (hz - 3) / r))
		if s > 0 then
			arc(center, r, math.pi - edge, math.pi + edge, 36)
		else
			arc(center, r, -edge, edge, 36)
		end
		local zEdge = math.sin(edge) * r
		local xEdge = rimX - s * math.cos(edge) * r
		line(Vector3.new(xEdge, 0, zEdge), Vector3.new(s * hx, 0, zEdge))
		line(Vector3.new(xEdge, 0, -zEdge), Vector3.new(s * hx, 0, -zEdge))
	end
end

local function buildHoop(s: number)
	local HX = hoopX()
	local rim = Vector3.new(s * HX, Config.RIM_HEIGHT, 0)
	local R = Config.RIM_RADIUS
	local metal = { Color = Color3.fromRGB(48, 50, 56), Material = Enum.Material.Metal }

	-- Pole (a squared oak post) and steel arm behind the baseline
	local poleX = s * (court.length / 2 + 3)
	part({
		Name = "Pole",
		Size = Vector3.new(1.6, 16, 1.6),
		Position = Vector3.new(poleX, 8, 0),
		Color = OAK_DARK,
		Material = Enum.Material.Wood,
	})
	part({
		Name = "Pad",
		Size = Vector3.new(2.4, 5, 2.4),
		Position = Vector3.new(poleX, 2.5, 0),
		Color = Config.TEAMS[if s > 0 then "Blue" else "Red"].color,
		Material = Enum.Material.Fabric,
	})
	local boardX = s * (HX + R + 1.0)
	rod(
		Vector3.new(poleX, 14.5, 0),
		Vector3.new(boardX, 13.5, 0),
		0.8,
		{ Name = "Arm", Color = metal.Color, Material = metal.Material }
	)

	part({
		Name = "Backboard",
		Size = Vector3.new(0.4, 6, 10),
		Position = Vector3.new(boardX, Config.RIM_HEIGHT + 1.6, 0),
		Color = Color3.fromRGB(240, 240, 245),
		Material = Enum.Material.Glass,
		Transparency = 0.25,
	})
	local faceX = boardX - s * 0.22
	local sq = { y0 = Config.RIM_HEIGHT + 0.2, y1 = Config.RIM_HEIGHT + 2.6, z = 1.6 }
	local red = { Name = "Square", Color = Color3.fromRGB(220, 40, 40), Material = Enum.Material.SmoothPlastic }
	decor(rod(Vector3.new(faceX, sq.y0, -sq.z), Vector3.new(faceX, sq.y0, sq.z), 0.15, red))
	decor(rod(Vector3.new(faceX, sq.y1, -sq.z), Vector3.new(faceX, sq.y1, sq.z), 0.15, red))
	decor(rod(Vector3.new(faceX, sq.y0, -sq.z), Vector3.new(faceX, sq.y1, -sq.z), 0.15, red))
	decor(rod(Vector3.new(faceX, sq.y0, sq.z), Vector3.new(faceX, sq.y1, sq.z), 0.15, red))

	rod(
		Vector3.new(boardX - s * 0.2, Config.RIM_HEIGHT, 0),
		rim + Vector3.new(s * R, 0, 0),
		0.3,
		{ Name = "Bracket", Color = Color3.fromRGB(230, 90, 20), Material = Enum.Material.Metal }
	)

	-- Rim: a ring of short collidable segments
	local N = 16
	for i = 0, N - 1 do
		local a0 = i / N * math.pi * 2
		local a1 = (i + 1) / N * math.pi * 2
		local p0 = rim + Vector3.new(math.cos(a0) * R, 0, math.sin(a0) * R)
		local p1 = rim + Vector3.new(math.cos(a1) * R, 0, math.sin(a1) * R)
		local seg =
			rod(p0, p1, 0.22, { Name = "Rim", Color = Color3.fromRGB(240, 95, 20), Material = Enum.Material.Metal })
		seg.Size += Vector3.new(0, 0, 0.1)
	end

	-- Net (decorative)
	local strands = 12
	for i = 0, strands - 1 do
		local a = i / strands * math.pi * 2
		local top = rim + Vector3.new(math.cos(a) * R, 0, math.sin(a) * R)
		local b = a + 0.35
		local bottom = rim + Vector3.new(math.cos(b) * 1.4, -2.4, math.sin(b) * 1.4)
		decor(
			rod(
				top,
				bottom,
				0.07,
				{ Name = "Net", Color = Color3.fromRGB(235, 235, 235), Material = Enum.Material.Fabric }
			)
		)
	end
end

-- Stacked oak-log walls around the court keep the ball (and the players) in.
local function buildLogFence()
	local fx, fz = court.length / 2 + Courts.FENCE, court.width / 2 + Courts.FENCE
	local radius = 0.9
	local layers = 3
	for layer = 0, layers - 1 do
		local y = radius + layer * radius * 1.8
		for _, s in { -1, 1 } do
			log(Vector3.new(-fx - 1, y, s * fz), Vector3.new(fx + 1, y, s * fz), radius)
			log(Vector3.new(s * fx, y, -fz - 1), Vector3.new(s * fx, y, fz + 1), radius)
		end
	end
	-- Invisible upper wall so lobbed balls don't fly out over the logs.
	for _, s in { -1, 1 } do
		local wallX = part({
			Name = "BallWall",
			Size = Vector3.new(0.5, 30, fz * 2),
			Position = Vector3.new(s * fx, 15, 0),
			Transparency = 1,
		})
		local wallZ = part({
			Name = "BallWall",
			Size = Vector3.new(fx * 2, 30, 0.5),
			Position = Vector3.new(0, 15, s * fz),
			Transparency = 1,
		})
		wallX.CanQuery, wallZ.CanQuery = false, false
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			part({
				Name = "CornerPost",
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(8, 2.4, 2.4),
				CFrame = CFrame.new(sx * fx, 4, sz * fz) * CFrame.Angles(0, 0, math.rad(90)),
				Color = OAK_DARK,
				Material = Enum.Material.Wood,
			})
			-- Lantern on every corner post.
			local head = part({
				Name = "Lantern",
				Size = Vector3.new(2.2, 1.5, 2.2),
				CFrame = CFrame.lookAt(Vector3.new(sx * fx, 18, sz * fz), Vector3.new(0, 0, 0)),
				Color = Color3.fromRGB(255, 214, 150),
				Material = Enum.Material.Neon,
			})
			part({
				Name = "LampPost",
				Size = Vector3.new(0.8, 10, 0.8),
				Position = Vector3.new(sx * fx, 12.5, sz * fz),
				Color = OAK_DARK,
				Material = Enum.Material.Wood,
			})
			local light = Instance.new("SpotLight")
			light.Face = Enum.NormalId.Front
			light.Angle = 80
			light.Range = 70
			light.Brightness = 2.4
			light.Color = Color3.fromRGB(255, 222, 176)
			light.Shadows = true
			light.Parent = head
		end
	end
end

-- Log bleachers along the far sideline (the near side has the pads).
local function buildBleachers()
	if court.kind == "half" then
		return
	end
	local fz = court.width / 2 + Courts.FENCE
	local s = if court.padSide.Z > 0 then -1 else 1
	local len = court.length * 0.3
	for row = 0, 2 do
		local z = s * (fz + 3 + row * 2.6)
		local y = 1 + row * 1.6
		log(Vector3.new(-len, y, z), Vector3.new(len, y, z), 1)
	end
end

local function graffitiBoard(position: Vector3, facing: Vector3, text: string, color: Color3, width: number?)
	local board = part({
		Name = "GraffitiBoard",
		Size = Vector3.new(width or 40, 12, 1),
		CFrame = CFrame.lookAt(position, position + facing),
		Color = Color3.fromRGB(70, 48, 32),
		Material = Enum.Material.WoodPlanks,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.PixelsPerStud = 20
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.LightInfluence = 0.3
	gui.Parent = board
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(0.9, 0.7)
	label.Position = UDim2.fromScale(0.05, 0.15)
	label.Text = text
	label.TextScaled = true
	label.Font = Enum.Font.FredokaOne
	label.TextColor3 = color
	label.Rotation = -3
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 6
	stroke.Color = Color3.fromRGB(20, 14, 10)
	stroke.Parent = label
end

-- Big sign on the pad side: court name + live status (MatchService fills it in).
local function buildSign()
	local side = court.padSide
	local depth = if side.X ~= 0 then court.length / 2 else court.width / 2
	local pos = side * (depth + Courts.FENCE + 2) + Vector3.new(0, 13, 0)
	local sign = part({
		Name = "CourtSign",
		Size = Vector3.new(26, 9, 0.8),
		CFrame = CFrame.lookAt(pos, pos + side),
		Color = Color3.fromRGB(28, 22, 18),
		Material = Enum.Material.WoodPlanks,
	})
	decor(sign)
	for _, dx in { -10, 10 } do
		local leg = CFrame.lookAt(pos, pos + side) * CFrame.new(dx, -8, 0)
		part({
			Name = "SignLeg",
			Size = Vector3.new(0.8, 8, 0.8),
			CFrame = leg,
			Color = OAK_DARK,
			Material = Enum.Material.Wood,
		})
	end
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.PixelsPerStud = 24
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.LightInfluence = 0
	gui.Brightness = 1.4
	gui.Parent = sign
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.fromScale(0.94, 0.5)
	title.Position = UDim2.fromScale(0.03, 0.04)
	title.Text = court.label
	title.TextScaled = true
	title.Font = Enum.Font.LuckiestGuy
	title.TextColor3 = Color3.fromRGB(255, 200, 60)
	title.Parent = gui
	local ts = Instance.new("UIStroke")
	ts.Thickness = 5
	ts.Color = Color3.fromRGB(10, 6, 4)
	ts.Parent = title
	local status = Instance.new("TextLabel")
	status.Name = "Status"
	status.BackgroundTransparency = 1
	status.Size = UDim2.fromScale(0.94, 0.36)
	status.Position = UDim2.fromScale(0.03, 0.58)
	status.Text = if court.queue then "STAND ON A PAD TO QUEUE" else "WALK ON A PAD TO JOIN"
	status.TextScaled = true
	status.Font = Enum.Font.FredokaOne
	status.TextColor3 = Color3.new(1, 1, 1)
	status.Parent = gui
	local ss = Instance.new("UIStroke")
	ss.Thickness = 3
	ss.Color = Color3.fromRGB(10, 6, 4)
	ss.Parent = status
	signs[court.id] = { title = title, status = status }
end

-- Queue / join pads outside the fence. Players stand on them to get in.
local function buildPads()
	padLabels[court.id] = {}
	for i, pad in Courts.pads(court) do
		local rel = pad.pos - court.origin
		local color = Config.TEAMS[pad.team].color
		local p = part({
			Name = "QueuePad",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.4, 5.5, 5.5),
			CFrame = CFrame.new(rel.X, 0.25, rel.Z) * CFrame.Angles(0, 0, math.rad(90)),
			Color = color,
			Material = Enum.Material.Neon,
			Transparency = 0.15,
		})
		p.CanCollide = false
		p:SetAttribute("Court", court.id)
		p:SetAttribute("Team", pad.team)
		p:SetAttribute("Slot", pad.slot)
		local ring = decor(part({
			Name = "PadRing",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.3, 6.6, 6.6),
			CFrame = CFrame.new(rel.X, 0.15, rel.Z) * CFrame.Angles(0, 0, math.rad(90)),
			Color = Color3.fromRGB(20, 16, 14),
			Material = Enum.Material.SmoothPlastic,
		}))
		ring.Parent = p
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(120, 40)
		gui.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
		gui.MaxDistance = 90
		gui.LightInfluence = 0
		gui.Parent = p
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.FredokaOne
		label.TextScaled = true
		label.TextColor3 = Color3.new(1, 1, 1)
		label.Text = if court.queue
			then string.upper(pad.team) .. " " .. pad.slot
			else "JOIN " .. string.upper(pad.team)
		label.Parent = gui
		local st = Instance.new("UIStroke")
		st.Thickness = 2.5
		st.Color = Color3.fromRGB(10, 6, 4)
		st.Parent = label
		padLabels[court.id][i] = { part = p, label = label, team = pad.team, slot = pad.slot }
	end
end

local function buildCourt(c: Courts.Court)
	court = c
	folder = Instance.new("Model")
	folder.Name = c.id
	buildFloor()
	if c.kind == "half" then
		buildHoop(1)
	else
		buildHoop(1)
		buildHoop(-1)
	end
	buildLogFence()
	buildBleachers()
	buildSign()
	buildPads()
	if c.id == "Main" then
		local fz = c.width / 2 + Courts.FENCE
		graffitiBoard(
			Vector3.new(-30, 10, -fz - 14),
			Vector3.new(0, 0, 1),
			"ILLEGAL HOOPS",
			Color3.fromRGB(255, 96, 170)
		)
		graffitiBoard(
			Vector3.new(30, 10, -fz - 14),
			Vector3.new(0, 0, 1),
			"NO REFS. NO FOULS.",
			Color3.fromRGB(255, 210, 70)
		)
	end
	folder.WorldPivot = CFrame.new()
	folder:PivotTo(CFrame.new(c.origin))
	return folder
end

-- Grass under the whole park and pine trees around its edge.
local function buildPark(parent: Instance)
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, c in Courts.LIST do
		local hx, hz = c.length / 2 + 40, c.width / 2 + 40
		minX, maxX = math.min(minX, c.origin.X - hx), math.max(maxX, c.origin.X + hx)
		minZ, maxZ = math.min(minZ, c.origin.Z - hz), math.max(maxZ, c.origin.Z + hz)
	end
	folder = Instance.new("Model")
	folder.Name = "Park"
	folder.Parent = parent
	part({
		Name = "Ground",
		Size = Vector3.new(maxX - minX, 2, maxZ - minZ),
		Position = Vector3.new((minX + maxX) / 2, -1.08, (minZ + maxZ) / 2),
		Color = Color3.fromRGB(58, 82, 46),
		Material = Enum.Material.Grass,
	})
	-- Path from the lobby spawn to the park.
	part({
		Name = "Path",
		Size = Vector3.new(16, 0.2, 60),
		Position = Vector3.new(0, 0.02, -60),
		Color = Color3.fromRGB(150, 120, 90),
		Material = Enum.Material.Cobblestone,
	})
	local arch = Vector3.new(0, 0, -40)
	for _, dx in { -10, 10 } do
		part({
			Name = "ArchPost",
			Size = Vector3.new(2, 18, 2),
			Position = arch + Vector3.new(dx, 9, 0),
			Color = OAK_DARK,
			Material = Enum.Material.Wood,
		})
	end
	local beam = part({
		Name = "ArchSign",
		Size = Vector3.new(26, 5, 1),
		CFrame = CFrame.lookAt(arch + Vector3.new(0, 18, 0), arch + Vector3.new(0, 18, 1)),
		Color = Color3.fromRGB(28, 22, 18),
		Material = Enum.Material.WoodPlanks,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0
	gui.Brightness = 1.5
	gui.Parent = beam
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Text = "ILLEGAL HOOPS PARK"
	label.TextScaled = true
	label.Font = Enum.Font.LuckiestGuy
	label.TextColor3 = Color3.fromRGB(255, 96, 170)
	label.Parent = gui
	local st = Instance.new("UIStroke")
	st.Thickness = 4
	st.Parent = label

	local rng = Random.new(42)
	local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
	local rx, rz = (maxX - minX) / 2, (maxZ - minZ) / 2
	for i = 1, 48 do
		local angle = i / 48 * math.pi * 2
		local x = cx + math.cos(angle) * rx * rng:NextNumber(0.95, 1.05)
		local z = cz + math.sin(angle) * rz * rng:NextNumber(0.95, 1.05)
		if z > -30 and math.abs(x) < 140 then
			continue -- keep the lobby side open so the park is visible from spawn
		end
		local h = rng:NextNumber(18, 30)
		part({
			Name = "Trunk",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(h * 0.45, 1.8, 1.8),
			CFrame = CFrame.new(x, h * 0.22, z) * CFrame.Angles(0, 0, math.rad(90)),
			Color = BARK,
			Material = Enum.Material.Wood,
		})
		for tier = 0, 2 do
			local size = (3 - tier) * h * 0.12
			part({
				Name = "Needles",
				Size = Vector3.new(size, h * 0.22, size),
				CFrame = CFrame.new(x, h * (0.38 + tier * 0.18), z) * CFrame.Angles(0, rng:NextNumber(0, 3), 0),
				Color = Color3.fromRGB(38, 84, 52),
				Material = Enum.Material.Grass,
			})
		end
	end
end

function CourtBuilder.build()
	local root = Instance.new("Folder")
	root.Name = "IllegalHoopsPark"
	buildPark(root)
	for _, c in Courts.LIST do
		buildCourt(c).Parent = root
	end
	root.Parent = workspace
end

-- Court sign labels (MatchService writes the live status).
function CourtBuilder.sign(courtId: string): { title: TextLabel, status: TextLabel }?
	return signs[courtId]
end

-- Pad parts + labels for a court, in Courts.pads order.
function CourtBuilder.pads(courtId: string): { { part: BasePart, label: TextLabel, team: string, slot: number } }
	return padLabels[courtId] or {}
end

return CourtBuilder
