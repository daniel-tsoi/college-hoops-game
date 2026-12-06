-- Every court in the park runs its own game loop.
--
--   Main (drop-in): walk onto a JOIN pad or press the lobby button; bots fill
--     each team; waiting -> shootaround -> game -> results, forever.
--   Queue courts (3v3, 2v2, 1v1s): stand on a pad outside the fence. When the
--     pads fill (or after a short countdown, with bots filling) the game starts.
--     Winners stay on; losers walk off; whoever is on the pads challenges next.
--
-- Players carry their court and team in the attributes "HoopsCourt" and
-- "HoopsTeam" (no Roblox Teams, so the College Hoops lobby is untouched).
-- Each court's live state is mirrored in ReplicatedStorage.IllegalHoopsState.<id>.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Courts = require(Shared.Courts)
local Remotes = require(Shared.Remotes)
local Characters = require(script.Parent.Characters)
local BallService = require(script.Parent.BallService)
local BotService = require(script.Parent.BotService)
local Persona = require(script.Parent.Persona)
local WheelService = require(script.Parent.WheelService)
local AbilityService = require(script.Parent.AbilityService)
local ItemService = require(script.Parent.ItemService)
local CourtBuilder = require(script.Parent.CourtBuilder)
local FxService = require(script.Parent.FxService)

local MatchService = {}

type Match = {
	court: Courts.Court,
	phase: string, -- Waiting | Queue | Intermission | Playing | Overtime | Ended
	Red: number,
	Blue: number,
	timeLeft: number,
	folder: Folder,
	king: string?, -- team holding the court (queue courts)
	kingStreak: number,
	queueTimer: number,
	padOccupants: { [number]: Player },
}

local matches: { [string]: Match } = {}
local returnTo: { [Player]: CFrame } = {}
local stateRoot: Folder

local FLAT = Vector3.new(1, 0, 1)

local function sync(m: Match)
	local f = m.folder
	f:SetAttribute("Phase", m.phase)
	f:SetAttribute("RedScore", m.Red)
	f:SetAttribute("BlueScore", m.Blue)
	f:SetAttribute("TimeLeft", m.timeLeft)
	f:SetAttribute("King", m.king)
	f:SetAttribute("KingStreak", m.kingStreak)
end

local function announce(m: Match, text: string, color: Color3?, small: boolean?)
	Characters.announce(m.court.id, text, color, small)
end

function MatchService.phase(court: string?): string
	local m = court and matches[court]
	return if m then m.phase else "Waiting"
end

local function playersOn(courtId: string, team: string?): { Player }
	local out = {}
	for _, p in Players:GetPlayers() do
		local t = p:GetAttribute("HoopsTeam")
		if t and p:GetAttribute("HoopsCourt") == courtId and (team == nil or t == team) then
			table.insert(out, p)
		end
	end
	return out
end

local function anyoneOn(m: Match): boolean
	return #playersOn(m.court.id) > 0
end

-- A team's bots are the saved Best Team of its first human (College Hoops
-- publishes it as the JSON attribute "BestTeamLineup").
local function lineupFor(courtId: string, team: string): { any }?
	for _, p in playersOn(courtId, team) do
		-- IllegalHoopsTestLineup is a Studio-only override (DebugService "lineup").
		local raw = p:GetAttribute("IllegalHoopsTestLineup") or p:GetAttribute("BestTeamLineup")
		if typeof(raw) == "string" and raw ~= "" then
			local ok, cards = pcall(HttpService.JSONDecode, HttpService, raw)
			if ok and typeof(cards) == "table" and #cards > 0 then
				return cards
			end
		end
	end
	return nil
end

local function rebalanceBots(m: Match)
	local c = m.court
	local anyone = anyoneOn(m)
	-- Queue courts only use bots during a game.
	local inGame = not c.queue or m.phase == "Intermission" or m.phase == "Playing" or m.phase == "Overtime"
	for team in Config.TEAMS do
		local want = if BotService.override
			then BotService.override
			elseif Config.BOTS_ENABLED and c.botFill and anyone and inGame then math.max(
				0,
				c.teamSize - #playersOn(c.id, team)
			)
			else 0
		BotService.setLineup(c.id, team, lineupFor(c.id, team))
		BotService.setCount(c.id, team, want)
	end
end

local function placeOnCourt(player: Player)
	local team = player:GetAttribute("HoopsTeam")
	local court = Courts.get(player:GetAttribute("HoopsCourt"))
	local char = player.Character
	if team and court and char and char.Parent then
		Characters.decorate(char, team)
		char:PivotTo(BotService.spawnPoint(court, team))
	end
end

-- Puts `player` on `courtId` / `team` and spins the wheel.
local function enter(player: Player, courtId: string, team: string)
	if player:GetAttribute("HoopsTeam") then
		return
	end
	local m = matches[courtId]
	if not m then
		return
	end
	local char = player.Character
	if char and char.Parent and not returnTo[player] then
		returnTo[player] = char:GetPivot()
	end
	for _, stat in { "HoopsPoints", "HoopsShoves", "HoopsAnkles", "HoopsAssists", "HoopsSteals", "HoopsBlocks" } do
		player:SetAttribute(stat, 0)
	end
	AbilityService.newGame(player)
	ItemService.clear(player)
	FxService.load(player)
	player:SetAttribute("HoopsCourt", courtId)
	player:SetAttribute("HoopsTeam", team)
	placeOnCourt(player)
	rebalanceBots(m)
	WheelService.spin(player)
end

-- Main court: join the side with fewer humans.
local function joinMain(player: Player, team: string?)
	local c = "Main"
	local red, blue = #playersOn(c, "Red"), #playersOn(c, "Blue")
	local pick = team
	if pick == nil or (pick == "Red" and red > blue) or (pick == "Blue" and blue > red) then
		pick = if red < blue then "Red" elseif blue < red then "Blue" elseif math.random() < 0.5 then "Red" else "Blue"
	end
	enter(player, c, pick :: string)
end

-- The College Hoops lobby spawn pad.
local function lobbySpawn(): CFrame?
	local spawn = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	if spawn and not spawn:IsDescendantOf(workspace:FindFirstChild("IllegalHoopsPark") or game) then
		return spawn.CFrame + Vector3.new(0, spawn.Size.Y / 2 + 1, 0)
	end
	return nil
end

-- where: CFrame to drop them at (losers walk off to the pads).
local function leave(player: Player, where: CFrame?)
	if not player:GetAttribute("HoopsTeam") then
		return
	end
	local courtId = player:GetAttribute("HoopsCourt")
	player:SetAttribute("HoopsTeam", nil)
	player:SetAttribute("HoopsCourt", nil)
	Persona.clear(player)
	ItemService.clear(player)
	AbilityService.reset(player)
	local char = player.Character
	if char and char.Parent then
		char:SetAttribute("OnFire", nil)
		char:SetAttribute("Inbounding", nil)
		char:SetAttribute("Guarding", nil)
		local flames = char:FindFirstChild("OnFireFlames", true)
		if flames then
			flames:Destroy()
		end
		if courtId and BallService.getHolder(courtId) == char then
			BallService.drop(courtId)
		end
		Characters.undecorate(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
		-- Leaving on purpose puts you back on the lobby spawn; losers rotating off
		-- a queue court get `where` (beside the pads).
		local back = where or lobbySpawn() or returnTo[player]
		if back then
			char:PivotTo(back + Vector3.new(0, 3, 0))
		else
			task.spawn(function()
				pcall(player.LoadCharacter, player)
			end)
		end
	end
	returnTo[player] = nil
	local m = courtId and matches[courtId]
	if m then
		rebalanceBots(m)
	end
end

MatchService.leave = function(player: Player)
	leave(player)
end

-- Lobby button / Action "Join": Main court.
function MatchService.join(player: Player)
	joinMain(player)
end

-- Action "Queue": walk me to a free pad on that court (or join Main).
function MatchService.queue(player: Player, courtId: string)
	local c = Courts.get(courtId)
	if not c or player:GetAttribute("HoopsTeam") then
		return
	end
	if not c.queue then
		joinMain(player)
		return
	end
	local char = player.Character
	if not char then
		return
	end
	local m = matches[courtId]
	for i, pad in CourtBuilder.pads(courtId) do
		if not m.padOccupants[i] then
			char:PivotTo(CFrame.new(pad.part.Position + Vector3.new(0, 3.5, 0)))
			return
		end
	end
	-- Pads full: stand beside them.
	local first = CourtBuilder.pads(courtId)[1]
	if first then
		char:PivotTo(CFrame.new(first.part.Position + c.padSide * 8 + Vector3.new(0, 3.5, 0)))
	end
end

-- Studio debug: run the clock out on a court (default: Main).
function MatchService.debugEnd(court: string?)
	local m = matches[court or "Main"]
	if m then
		m.timeLeft = 0
	end
end

-- Score effects and stats ---------------------------------------------------

local streaks: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function streakOwner(model: Model): any
	return Players:GetPlayerFromCharacter(model) or model
end

local function extinguish(courtId: string, team: string)
	for _, model in Characters.list(courtId) do
		if Characters.teamOf(model) == team then
			streaks[streakOwner(model)] = nil
			if model:GetAttribute("OnFire") then
				model:SetAttribute("OnFire", nil)
				local flames = model:FindFirstChild("OnFireFlames", true)
				if flames then
					flames:Destroy()
				end
			end
		end
	end
end

local function ignite(m: Match, model: Model)
	if model:GetAttribute("OnFire") then
		return
	end
	model:SetAttribute("OnFire", true)
	local root = Characters.root(model)
	if root then
		local fire = Instance.new("Fire")
		fire.Name = "OnFireFlames"
		fire.Heat = 12
		fire.Size = 6
		fire.Color = Color3.fromRGB(255, 120, 30)
		fire.SecondaryColor = Color3.fromRGB(255, 220, 60)
		fire.Parent = root
	end
	announce(m, Characters.displayName(model) .. " IS ON FIRE!", Color3.fromRGB(255, 120, 30))
	Characters.feed(Characters.displayName(model) .. " is on fire", Color3.fromRGB(255, 120, 30))
end

local SHOT_NAMES = {
	dunk = "SLAM",
	alleyoop = "ALLEY-OOP",
	layup = "LAYUP",
	reverse = "REVERSE LAYUP",
	stepback = "STEP-BACK",
	pullup = "PULL-UP",
	fadeaway = "FADEAWAY",
}

local function nextPossession(m: Match, scoringTeam: string)
	task.delay(Config.SCORE_PAUSE, function()
		if m.phase == "Ended" or not anyoneOn(m) then
			return
		end
		local live = m.phase == "Playing" or m.phase == "Overtime"
		if not live then
			BallService.drop(m.court.id)
		elseif m.court.kind == "half" then
			-- Make it, take it.
			BallService.check(m.court.id, scoringTeam)
		else
			BallService.inbound(m.court.id, Config.otherTeam(scoringTeam))
		end
	end)
end

local finish: (Match, string?) -> ()

local function onScored(info: BallService.ScoreInfo)
	local m = matches[info.court]
	if not m then
		return
	end
	local team = info.team
	local shooter = info.shooter
	local counts = m.phase == "Playing" or m.phase == "Overtime"
	if not info.counted then
		announce(m, "NO BUCKET! TAKE IT BACK PAST THE ARC", Color3.fromRGB(255, 200, 60))
		task.delay(Config.SCORE_PAUSE, function()
			if m.phase ~= "Ended" then
				BallService.check(m.court.id, Config.otherTeam(team))
			end
		end)
		return
	end

	local points = info.points
	local who = if shooter then Characters.displayName(shooter) else string.upper(team)
	local name = SHOT_NAMES[info.kind]
	local label = if points == 4
		then "HALF-COURT HEAVE! "
		elseif name and points == 3 then name .. " THREE! "
		elseif name then name .. "! "
		elseif points == 3 then "FROM DOWNTOWN! "
		else "BUCKET! "
	if info.kind == "dunk" and shooter and Characters.active(shooter, "LegendUntil") then
		label = "LEGENDARY SLAM! "
	end
	announce(m, label .. who .. "  +" .. points, Config.TEAMS[team].color)

	-- Score effect: the shooter's equipped cosmetic (bots get a plain one).
	local shooterPlayer = shooter and Characters.playerOf(shooter)
	local fx = FxService.equipped(shooterPlayer)
	Remotes.Effect:FireAllClients(
		"score",
		info.rim,
		{ team = team, fx = fx, kind = info.kind, points = points },
		shooter
	)

	local feedLine = who
		.. " · "
		.. string.lower(name or (if points >= 3 then "three" else "jumper"))
		.. " +"
		.. points
	if info.assist then
		feedLine ..= "  (ast " .. Characters.displayName(info.assist) .. ")"
	end
	Characters.feed(feedLine, Config.TEAMS[team].color)

	if counts then
		m[team] += points
		sync(m)
		extinguish(m.court.id, Config.otherTeam(team))
		if shooter then
			Characters.addStat(shooter, "Points", points)
			AbilityService.add(shooter, points * Config.ABILITY_PER_POINT)
			local owner = streakOwner(shooter)
			streaks[owner] = (streaks[owner] or 0) + 1
			if streaks[owner] >= Config.ON_FIRE_STREAK then
				ignite(m, shooter)
			end
		end
		if info.assist then
			Characters.addStat(info.assist, "Assists", 1)
			AbilityService.add(info.assist, Config.ABILITY_PER_ASSIST)
		end
		if m.phase == "Overtime" or m[team] >= m.court.winScore then
			finish(m, team)
			return
		end
	end
	nextPossession(m, team)
end

-- Results, cash, effect drops, winner-stays ------------------------------------

finish = function(m: Match, winner: string?)
	if m.phase == "Ended" then
		return
	end
	local c = m.court
	m.phase = "Ended"
	sync(m)
	BallService.freeze(c.id)
	if winner then
		announce(m, string.upper(winner) .. " RUNS THE COURT", Config.TEAMS[winner].color)
	else
		announce(m, "DRAW. NOBODY WINS. EVERYBODY'S BRUISED.")
	end

	-- Box score and MVP.
	local lines = {}
	local mvp, mvpScore = nil, -1
	for _, model in Characters.list(c.id) do
		local player = Characters.playerOf(model)
		local line = {
			name = Characters.displayName(model),
			team = Characters.teamOf(model),
			pts = Characters.getStat(model, "Points"),
			ast = Characters.getStat(model, "Assists"),
			stl = Characters.getStat(model, "Steals"),
			blk = Characters.getStat(model, "Blocks"),
			hits = Characters.getStat(model, "Shoves"),
			ankles = Characters.getStat(model, "Ankles"),
			card = Persona.of(model).name,
			hof = Persona.of(model).hof or Persona.of(model).nonCollege,
			userId = if player then player.UserId else 0,
		}
		table.insert(lines, line)
		local score = line.pts * 10 + line.ast * 6 + line.stl * 6 + line.blk * 6 + line.hits * 2 + line.ankles * 4
		if score > mvpScore then
			mvp, mvpScore = line, score
		end
	end
	table.sort(lines, function(a, b)
		return a.pts > b.pts
	end)

	-- Winner stays (queue courts).
	if c.queue and winner then
		if m.king == winner then
			m.kingStreak += 1
		else
			m.king = winner
			m.kingStreak = 1
		end
	end

	for _, player in playersOn(c.id) do
		local cash = Config.CASH_PLAYED + (player:GetAttribute("HoopsPoints") or 0) * Config.CASH_PER_POINT
		if winner and player:GetAttribute("HoopsTeam") == winner then
			cash += Config.CASH_WIN
		end
		local isMvp = mvp and mvp.userId == player.UserId
		if isMvp then
			cash += Config.CASH_MVP
		end
		WheelService.payCash(player, cash)
		-- Score effect drop (the MVP rolls twice and keeps the better one).
		local drop = FxService.drop(player)
		if isMvp then
			local second = FxService.drop(player)
			local Score = require(Shared.ScoreFx)
			if Score.RARITIES[second.rarity].rank > Score.RARITIES[drop.rarity].rank then
				drop = second
			end
		end
		Remotes.Results:FireClient(player, {
			court = c.label,
			winner = winner,
			red = m.Red,
			blue = m.Blue,
			mvp = mvp and mvp.name,
			lines = lines,
			cash = cash,
			fx = { id = drop.id, name = drop.name, rarity = drop.rarity },
			stays = c.queue and winner ~= nil and player:GetAttribute("HoopsTeam") == winner,
			streak = m.kingStreak,
		})
	end
end

-- Losers walk off; winners stay with the king streak.
local function rotate(m: Match, winner: string?)
	local c = m.court
	if not c.queue then
		return
	end
	local pads = CourtBuilder.pads(c.id)
	local exit = if pads[1] then CFrame.new(pads[1].part.Position + c.padSide * 10) else nil
	local challengers = 0
	for _, p in m.padOccupants do
		if p.Parent then
			challengers += 1
		end
	end
	if winner then
		for _, p in playersOn(c.id, Config.otherTeam(winner)) do
			leave(p, exit)
		end
		-- No challengers and nobody on the winning team: court goes cold.
		if challengers == 0 and #playersOn(c.id, winner) == 0 then
			m.king, m.kingStreak = nil, 0
		end
	else
		-- Draw: everyone off if there are challengers waiting.
		if challengers > 0 then
			for _, p in playersOn(c.id) do
				leave(p, exit)
			end
			m.king, m.kingStreak = nil, 0
		end
	end
	-- Challengers take the losing side.
	local side = if winner then Config.otherTeam(winner) else nil
	for i, p in m.padOccupants do
		local team = side or pads[i].team
		if p.Parent and not p:GetAttribute("HoopsTeam") and #playersOn(c.id, team) < c.teamSize then
			enter(p, c.id, team)
		end
	end
	table.clear(m.padOccupants)
end

-- Pads ----------------------------------------------------------------------------

local PAD_RADIUS = 3.4

-- Flat distance from a player to a pad, or nil when they're not standing on it.
local function onPad(p: Player, pad: BasePart): (number?, BasePart?)
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or p:GetAttribute("HoopsTeam") then
		return nil, nil
	end
	local d = ((root.Position - pad.Position) * FLAT).Magnitude
	if d < PAD_RADIUS and math.abs(root.Position.Y - pad.Position.Y) < 7 then
		return d, root
	end
	return nil, root
end

local function scanPads(m: Match)
	local c = m.court
	local pads = CourtBuilder.pads(c.id)
	-- A pad belongs to whoever stepped on it first until they step off.
	local previous = table.clone(m.padOccupants)
	table.clear(m.padOccupants)
	local taken: { [Player]: boolean } = {}
	for i, pad in pads do
		local best: Player? = nil
		local keep = previous[i]
		if keep and keep.Parent and not taken[keep] and onPad(keep, pad.part) then
			best = keep
		else
			for _, p in Players:GetPlayers() do
				if not taken[p] and onPad(p, pad.part) then
					best = p
					break
				end
			end
		end
		if best then
			taken[best] = true
			m.padOccupants[i] = best
			if c.queue then
				-- Anyone else on a taken pad gets nudged off it.
				for _, p in Players:GetPlayers() do
					if p ~= best then
						local d = onPad(p, pad.part)
						local char = p.Character
						if d and char then
							-- Straight out from the row of pads, so they never land on the next pad.
							local spot = pad.part.Position + c.padSide * (PAD_RADIUS + 3) + Vector3.new(0, 3.5, 0)
							char:PivotTo(CFrame.lookAt(spot, spot + c.padSide))
							Remotes.Effect:FireClient(p, "padTaken", spot, best.DisplayName)
						end
					end
				end
			end
		end
		-- Main court: walking onto a JOIN pad joins right away.
		if best and not c.queue then
			m.padOccupants[i] = nil
			joinMain(best, pad.team)
		end
	end
end

local function updateSign(m: Match)
	local c = m.court
	local sign = CourtBuilder.sign(c.id)
	local onCourt = #playersOn(c.id)
	local waiting = 0
	for _ in m.padOccupants do
		waiting += 1
	end
	local text: string
	if m.phase == "Playing" or m.phase == "Overtime" then
		text = string.format("RED %d - %d BLUE  ·  %d:%02d", m.Red, m.Blue, m.timeLeft // 60, m.timeLeft % 60)
		if c.queue then
			text ..= string.format("  ·  NEXT: %d", waiting)
		end
	elseif m.phase == "Queue" then
		text = string.format(
			"STARTING IN %d  ·  %d/%d READY",
			math.max(0, math.ceil(m.queueTimer)),
			waiting,
			c.teamSize * 2
		)
	elseif m.phase == "Intermission" then
		text = "SHOOTAROUND  ·  TIP IN " .. m.timeLeft
	elseif m.phase == "Ended" then
		text = "GAME OVER"
	else
		text = if c.queue then "STAND ON A PAD TO PLAY" else "WALK ON A PAD TO JOIN"
	end
	if c.queue and m.king and m.kingStreak > 0 then
		text ..= string.format("  ·  👑 %s x%d", string.upper(m.king), m.kingStreak)
	end
	if sign then
		sign.status.Text = text
	end
	m.folder:SetAttribute("Status", text)
	m.folder:SetAttribute("Players", onCourt)
	m.folder:SetAttribute("Waiting", waiting)
	for i, pad in CourtBuilder.pads(c.id) do
		local p = m.padOccupants[i]
		if c.queue then
			pad.label.Text = if p then p.DisplayName else (string.upper(pad.team) .. " " .. pad.slot)
		end
		pad.part.Transparency = if p then 0 else 0.15
	end
end

-- Game loop -----------------------------------------------------------------------

local function resetEveryone(m: Match)
	for _, p in playersOn(m.court.id) do
		local char = p.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if char then
			char:SetAttribute("StunnedUntil", nil)
			char:SetAttribute("Dunking", nil)
			char:SetAttribute("Inbounding", nil)
		end
		if hum and hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			placeOnCourt(p)
		end
	end
	BotService.resetPositions(m.court.id)
end

local function tick(m: Match, seconds: number, cond: () -> boolean)
	local left = seconds
	while left > 0 and cond() do
		task.wait(1)
		left -= 1
		m.timeLeft = math.max(0, m.timeLeft - 1)
		sync(m)
	end
end

local function playGame(m: Match)
	local c = m.court
	-- Shootaround: buckets don't count.
	m.phase = "Intermission"
	m.Red, m.Blue = 0, 0
	m.timeLeft = if c.queue then 6 else Config.INTERMISSION
	sync(m)
	rebalanceBots(m)
	BallService.drop(c.id)
	while m.timeLeft > 0 and anyoneOn(m) do
		task.wait(1)
		m.timeLeft -= 1
		sync(m)
	end
	if not anyoneOn(m) then
		return
	end

	-- Tip off: fresh box score, empty meters, no boxes, Legend Mode reloaded.
	for _, model in Characters.list(c.id) do
		local owner: Instance = Players:GetPlayerFromCharacter(model) or model
		for _, stat in { "HoopsPoints", "HoopsShoves", "HoopsAnkles", "HoopsAssists", "HoopsSteals", "HoopsBlocks" } do
			owner:SetAttribute(stat, 0)
		end
		AbilityService.newGame(owner)
		ItemService.clear(owner)
	end
	extinguish(c.id, "Red")
	extinguish(c.id, "Blue")
	ItemService.clearBoxes(c.id)
	resetEveryone(m)
	m.phase = "Playing"
	m.timeLeft = c.matchTime
	sync(m)
	-- The team on the far end gets the ball first: inbound (full) or check (half).
	local first = if m.king then Config.otherTeam(m.king) elseif math.random() < 0.5 then "Red" else "Blue"
	BallService.inbound(c.id, first)
	announce(
		m,
		if c.kind == "half" then "CHECK BALL! FIRST TO " .. c.winScore else "TIP OFF! NO REFS. NO FOULS. NO MERCY."
	)

	while m.phase == "Playing" and m.timeLeft > 0 and anyoneOn(m) do
		task.wait(1)
		m.timeLeft -= 1
		sync(m)
	end

	if m.phase == "Playing" and anyoneOn(m) then
		if m.Red == m.Blue then
			m.phase = "Overtime"
			m.timeLeft = Config.OVERTIME_LIMIT
			sync(m)
			announce(m, "SUDDEN DEATH! NEXT BUCKET WINS", Color3.fromRGB(255, 220, 80))
			while m.phase == "Overtime" and m.timeLeft > 0 and anyoneOn(m) do
				task.wait(1)
				m.timeLeft -= 1
				sync(m)
			end
			if m.phase == "Overtime" and anyoneOn(m) then
				finish(m, nil)
			end
		else
			finish(m, if m.Red > m.Blue then "Red" else "Blue")
		end
	end
end

local function courtLoop(m: Match)
	local c = m.court
	while true do
		if not c.queue then
			-- Drop-in: sleep until someone joins, then play games back to back.
			if not anyoneOn(m) then
				m.phase = "Waiting"
				m.Red, m.Blue, m.timeLeft = 0, 0, 0
				sync(m)
				rebalanceBots(m)
				BallService.drop(c.id)
				repeat
					task.wait(0.5)
				until anyoneOn(m)
			end
			playGame(m)
			if m.phase == "Ended" then
				m.timeLeft = Config.END_TIME
				sync(m)
				task.wait(Config.END_TIME)
			end
		else
			-- Queue court with nobody on it: wait for the pads.
			if not anyoneOn(m) then
				m.phase = "Waiting"
				m.Red, m.Blue, m.timeLeft = 0, 0, 0
				m.king, m.kingStreak = nil, 0
				sync(m)
				rebalanceBots(m)
				repeat
					task.wait(0.25)
				until next(m.padOccupants) ~= nil
				m.phase = "Queue"
				m.queueTimer = 10
				sync(m)
				while true do
					task.wait(0.25)
					local count = 0
					for _ in m.padOccupants do
						count += 1
					end
					if count == 0 then
						break
					end
					if count >= c.teamSize * 2 then
						m.queueTimer = math.min(m.queueTimer, 2)
					end
					m.queueTimer -= 0.25
					m.timeLeft = math.ceil(m.queueTimer)
					sync(m)
					if m.queueTimer <= 0 then
						local pads = CourtBuilder.pads(c.id)
						for i, p in m.padOccupants do
							enter(p, c.id, pads[i].team)
						end
						table.clear(m.padOccupants)
						break
					end
				end
				if not anyoneOn(m) then
					continue
				end
			end
			playGame(m)
			local winner = nil
			if m.phase == "Ended" then
				winner = if m.Red > m.Blue then "Red" elseif m.Blue > m.Red then "Blue" else nil
				m.timeLeft = Config.END_TIME
				sync(m)
				task.wait(Config.END_TIME)
			end
			rotate(m, winner)
		end
	end
end

function MatchService.init()
	stateRoot = Instance.new("Folder")
	stateRoot.Name = "IllegalHoopsState"
	stateRoot.Parent = ReplicatedStorage

	for _, c in Courts.LIST do
		local folder = Instance.new("Folder")
		folder.Name = c.id
		folder:SetAttribute("Label", c.label)
		folder:SetAttribute("Kind", c.kind)
		folder:SetAttribute("TeamSize", c.teamSize)
		folder:SetAttribute("WinScore", c.winScore)
		folder:SetAttribute("Queue", c.queue)
		folder.Parent = stateRoot
		local m: Match = {
			court = c,
			phase = "Waiting",
			Red = 0,
			Blue = 0,
			timeLeft = 0,
			folder = folder,
			king = nil,
			kingStreak = 0,
			queueTimer = 0,
			padOccupants = {},
		}
		matches[c.id] = m
		sync(m)
	end

	BallService.onScored = onScored
	BallService.isLive = function(court: string): boolean
		local p = MatchService.phase(court)
		return p == "Playing" or p == "Overtime"
	end
	BotService.getPhase = MatchService.phase
	AbilityService.getPhase = MatchService.phase
	ItemService.getPhase = MatchService.phase
	ItemService.getScore = function(court: string, team: string): number
		local m = matches[court]
		return if m then m[team] or 0 else 0
	end

	local function watch(player: Player)
		-- Respawning (reset, fall) while on a court puts you back on your side.
		player.CharacterAdded:Connect(function()
			if player:GetAttribute("HoopsTeam") then
				task.wait(0.2)
				placeOnCourt(player)
			end
		end)
		-- A new Best Team updates your bots.
		for _, name in { "BestTeamLineup", "IllegalHoopsTestLineup" } do
			player:GetAttributeChangedSignal(name):Connect(function()
				local m = matches[player:GetAttribute("HoopsCourt") or ""]
				if m and player:GetAttribute("HoopsTeam") then
					rebalanceBots(m)
				end
			end)
		end
	end
	Players.PlayerAdded:Connect(watch)
	for _, p in Players:GetPlayers() do
		watch(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		returnTo[player] = nil
		local m = matches[player:GetAttribute("HoopsCourt") or ""]
		if player:GetAttribute("HoopsTeam") then
			player:SetAttribute("HoopsTeam", nil)
			player:SetAttribute("HoopsCourt", nil)
			if m then
				task.defer(rebalanceBots, m)
			end
		end
	end)

	for _, m in matches do
		task.spawn(courtLoop, m)
	end
	-- Pads + signs, four times a second.
	task.spawn(function()
		while true do
			task.wait(0.25)
			for _, m in matches do
				local ok, err = pcall(function()
					scanPads(m)
					updateSign(m)
				end)
				if not ok then
					warn("[Match] " .. tostring(err))
				end
			end
		end
	end)
end

return MatchService
