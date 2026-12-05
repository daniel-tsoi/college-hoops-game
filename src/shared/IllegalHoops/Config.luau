-- Every tunable number for Illegal Hoops lives here. The street court is built
-- far from the College Hoops lobby, centred on ORIGIN.

local Config = {
	-- Court (studs), relative to ORIGIN. Court surface top sits at y = 0.2.
	ORIGIN = Vector3.new(3000, 0, 0),
	COURT_LENGTH = 130,
	COURT_WIDTH = 74,
	FLOOR_Y = 0.2,
	HOOP_X = 59.5,
	RIM_HEIGHT = 11,
	RIM_RADIUS = 2.3,
	THREE_RADIUS = 27, -- shots from this far are worth 3
	HEAVE_RADIUS = 60, -- shots from behind half court are worth 4 (street rules)
	DUNK_RANGE = 10, -- tap shoot this close to the rim to dunk

	-- Ball
	BALL_SIZE = 1.8,
	PICKUP_RANGE = 4.5,

	-- Shooting meter: hold shoot, release near the sweet spot
	SHOT_FILL_TIME = 0.9, -- seconds for the meter to reach 1.0
	SWEET_SPOT = 0.85,
	PERFECT_WINDOW = 0.07,
	SHOT_WINDOW = 0.5, -- quality falls to 0 this far outside the perfect window
	OVERCHARGE = 1.35, -- meter auto-releases here

	-- Dunk
	DUNK_TRAVEL = 0.5,
	DUNK_HANG = 0.35,
	DUNK_SHOCKWAVE = 10,

	-- Illegal moves
	SHOVE_RANGE = 7,
	SHOVE_COOLDOWN = 2.5,
	SHOVE_STUN = 1.3,
	SHOVE_FORCE = 60,
	TACKLE_RANGE = 4.5,
	TACKLE_COOLDOWN = 6,
	TACKLE_STUN = 2.2,
	TACKLE_SELF_STUN = 1.0,

	-- Movement (applied on the client)
	WALK_SPEED = 18,
	SPRINT_SPEED = 27,
	CARRY_PENALTY = 2,
	STAMINA_DRAIN = 24,
	STAMINA_REGEN = 14,

	-- Match
	MATCH_TIME = 300,
	WIN_SCORE = 21,
	OVERTIME_LIMIT = 120,
	INTERMISSION = 12,
	END_TIME = 8,
	TEAM_SIZE = 4, -- bots fill each team up to this many
	BOTS_ENABLED = true,

	-- Join wheel: 8 slices, usually one Hall of Fame slice at 2.5% each.
	WHEEL_SLOTS = 8,
	WHEEL_HOF_CHANCE = 0.025, -- per HOF slice
	WHEEL_HOF_COUNT = { { count = 0, weight = 5 }, { count = 1, weight = 80 }, { count = 2, weight = 15 } },
	WHEEL_SPIN_TIME = 4.2,
	WHEEL_LUCKY_EVERY = 5, -- every 5th spin in a session adds a Hall of Fame slice

	-- Signature ability meter (0-100). Press G when full.
	ABILITY_PASSIVE = 1.2, -- per second while a game is on
	ABILITY_PER_POINT = 9,
	ABILITY_PER_HIT = 7, -- landing a shove or tackle
	ABILITY_PER_STEAL = 10,
	ABILITY_TIME = 8, -- position signatures
	LEGEND_TIME = 18, -- Hall of Fame Legend Mode

	-- Dribble moves (ball carrier)
	HESI_COOLDOWN = 3,
	STEPBACK_COOLDOWN = 3.5,
	SPIN_COOLDOWN = 4,
	MOVE_SHOT_WINDOW = 1.3, -- a shot this soon after a move counts as a pull-up / step-back
	LAYUP_RANGE = 17,

	-- Mystery boxes
	BOX_MAX = 4,
	BOX_RESPAWN = 7,
	ON_FIRE_STREAK = 3, -- buckets in a row

	-- Cash paid into Build a College Basketball Squad
	CASH_PER_POINT = 400,
	CASH_WIN = 8000,
	CASH_MVP = 4000,
	CASH_PLAYED = 1500,

	TEAMS = {
		Red = { brick = BrickColor.new("Really red"), color = Color3.fromRGB(235, 64, 52) },
		Blue = { brick = BrickColor.new("Really blue"), color = Color3.fromRGB(52, 120, 235) },
	},
}

local O = Config.ORIGIN
Config.HOOPS = {
	East = O + Vector3.new(Config.HOOP_X, Config.RIM_HEIGHT, 0),
	West = O + Vector3.new(-Config.HOOP_X, Config.RIM_HEIGHT, 0),
}

-- Which hoop each team shoots at. Red starts on the west side and attacks east.
Config.ATTACKS = { Red = "East", Blue = "West" }
Config.SPAWNS = {
	Red = O + Vector3.new(-20, Config.FLOOR_Y, 0),
	Blue = O + Vector3.new(20, Config.FLOOR_Y, 0),
}

-- Unit vector from a hoop toward mid court.
function Config.towardCenter(rim: Vector3): Vector3
	return Vector3.new(if rim.X > O.X then -1 else 1, 0, 0)
end

function Config.otherTeam(team: string): string
	return if team == "Red" then "Blue" else "Red"
end

return Config
