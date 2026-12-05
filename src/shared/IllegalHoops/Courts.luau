-- The Illegal Hoops park, built right in front of the College Hoops lobby spawn
-- so you can see the games from the lobby and walk onto them.
--
--   Main     full court, drop-in (walk onto a JOIN pad or press the lobby button),
--            bots fill each team up to 4.
--   3v3      full court, queue: stand on the pads; winners stay on.
--   2v2/1v1  half courts, queue, make-it-take-it, clear the ball past the arc
--            after a change of possession; winners stay on.
--
-- Every court is a table of plain numbers and positions; the server and client
-- both read this module, so geometry is never duplicated.
local Config = require(script.Parent.Config)

export type Court = {
	id: string,
	label: string, -- shown on signs and the HUD
	kind: string, -- "full" | "half"
	teamSize: number,
	queue: boolean, -- true: pads + winner stays; false: drop-in with bots
	origin: Vector3,
	length: number, -- along X (a half court's X runs from the half-court line to the baseline)
	width: number, -- along Z
	hoops: { [string]: Vector3 }, -- rim centres
	attacks: { [string]: string }, -- team -> hoop key
	spawns: { [string]: Vector3 },
	winScore: number,
	matchTime: number,
	botFill: boolean, -- bots may fill empty spots
	boxes: number, -- max mystery boxes at once
	padSide: Vector3, -- unit vector from the court centre to the side its queue pads sit on
}

local Courts = {}
Courts.LIST = {} :: { Court }
Courts.BY_ID = {} :: { [string]: Court }

local HOOP_IN = 5.5 -- rim centre this far in from the baseline
local FENCE = 12 -- fence this far outside the lines

local function add(def: any): Court
	local o: Vector3 = def.origin
	local halfL = def.length / 2
	local court: any = def
	court.hoops = {}
	court.spawns = {}
	if def.kind == "full" then
		court.hoops.East = o + Vector3.new(halfL - HOOP_IN, Config.RIM_HEIGHT, 0)
		court.hoops.West = o + Vector3.new(-(halfL - HOOP_IN), Config.RIM_HEIGHT, 0)
		court.attacks = { Red = "East", Blue = "West" }
		court.spawns.Red = o + Vector3.new(-18, Config.FLOOR_Y, 0)
		court.spawns.Blue = o + Vector3.new(18, Config.FLOOR_Y, 0)
	else
		court.hoops.Main = o + Vector3.new(halfL - HOOP_IN, Config.RIM_HEIGHT, 0)
		court.attacks = { Red = "Main", Blue = "Main" }
		court.spawns.Red = o + Vector3.new(-halfL + 10, Config.FLOOR_Y, -8)
		court.spawns.Blue = o + Vector3.new(-halfL + 10, Config.FLOOR_Y, 8)
	end
	table.insert(Courts.LIST, court)
	Courts.BY_ID[court.id] = court
	return court
end

-- The lobby spawn is at (0, 0, 0); the park sits in front of it (negative Z).
add({
	id = "Main",
	label = "MAIN COURT",
	kind = "full",
	teamSize = 4,
	queue = false,
	origin = Vector3.new(0, 0, -150),
	length = 150,
	width = 84,
	winScore = 21,
	matchTime = 300,
	botFill = true,
	boxes = 4,
	padSide = Vector3.new(0, 0, 1),
})
add({
	id = "Run3",
	label = "3V3 RUN",
	kind = "full",
	teamSize = 3,
	queue = true,
	origin = Vector3.new(-205, 0, -150),
	length = 124,
	width = 70,
	winScore = 21,
	matchTime = 300,
	botFill = true,
	boxes = 3,
	padSide = Vector3.new(0, 0, 1),
})
add({
	id = "Half2",
	label = "2V2 HALF",
	kind = "half",
	teamSize = 2,
	queue = true,
	origin = Vector3.new(180, 0, -105),
	length = 60,
	width = 66,
	winScore = 15,
	matchTime = 240,
	botFill = true,
	boxes = 2,
	padSide = Vector3.new(-1, 0, 0),
})
add({
	id = "OneA",
	label = "1V1 COURT A",
	kind = "half",
	teamSize = 1,
	queue = true,
	origin = Vector3.new(180, 0, -205),
	length = 60,
	width = 66,
	winScore = 11,
	matchTime = 180,
	botFill = true,
	boxes = 1,
	padSide = Vector3.new(-1, 0, 0),
})
add({
	id = "OneB",
	label = "1V1 COURT B",
	kind = "half",
	teamSize = 1,
	queue = true,
	origin = Vector3.new(295, 0, -105),
	length = 60,
	width = 66,
	winScore = 11,
	matchTime = 180,
	botFill = true,
	boxes = 1,
	padSide = Vector3.new(-1, 0, 0),
})

Courts.FENCE = FENCE
Courts.HOOP_IN = HOOP_IN

function Courts.get(id: string?): Court?
	return if id then Courts.BY_ID[id] else nil
end

-- Unit vector from a hoop back toward the court (the way a shooter faces away from).
function Courts.towardCenter(court: Court, rim: Vector3): Vector3
	if court.kind == "half" then
		return Vector3.new(-1, 0, 0)
	end
	return Vector3.new(if rim.X > court.origin.X then -1 else 1, 0, 0)
end

-- Rim a team shoots at.
function Courts.rimFor(court: Court, team: string): Vector3
	return court.hoops[court.attacks[team]]
end

-- Rim a team defends (full courts: the other end; half courts: the only one).
function Courts.defendRim(court: Court, team: string): Vector3
	return court.hoops[court.attacks[Config.otherTeam(team)]]
end

function Courts.floorY(court: Court): number
	return court.origin.Y + Config.FLOOR_Y
end

-- Inside the painted lines (plus `margin`)?
function Courts.inBounds(court: Court, pos: Vector3, margin: number?): boolean
	local rel = pos - court.origin
	local m = margin or 0
	return math.abs(rel.X) <= court.length / 2 + m and math.abs(rel.Z) <= court.width / 2 + m
end

-- Court whose fenced area contains `pos`.
function Courts.at(pos: Vector3): Court?
	for _, court in Courts.LIST do
		if Courts.inBounds(court, pos, FENCE) then
			return court
		end
	end
	return nil
end

-- Half courts: the "check" spot at the top of the arc, facing the hoop.
function Courts.checkSpot(court: Court): Vector3
	local rim = court.hoops.Main or court.hoops.East
	return Vector3.new(rim.X - Config.THREE_RADIUS - 5, Courts.floorY(court), court.origin.Z)
end

-- Queue / join pad positions: `teamSize` per team, outside the fence on padSide.
function Courts.pads(court: Court): { { team: string, slot: number, pos: Vector3 } }
	local out = {}
	local side = court.padSide
	local along = Vector3.new(-side.Z, 0, side.X) -- runs parallel to that fence
	local depth = if side.X ~= 0 then court.length / 2 else court.width / 2
	local base = court.origin + side * (depth + FENCE + 7) + Vector3.new(0, 0.2, 0)
	local count = if court.queue then court.teamSize else 1
	for t, team in { "Red", "Blue" } do
		local sign = if t == 1 then -1 else 1
		for i = 1, count do
			local offset = sign * (6 + (i - 1) * 7)
			table.insert(out, { team = team, slot = i, pos = base + along * offset })
		end
	end
	return out
end

return Courts
