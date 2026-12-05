-- Who is on the court, the score, the clock and the
-- waiting -> shootaround -> game -> results loop.
-- Players opt in from the lobby (Action "Join") and leave with "Leave";
-- their team lives in the player attribute "HoopsTeam" (no Roblox Teams, so
-- the College Hoops lobby, spawns and player list are untouched).
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)
local Characters = require(script.Parent.Characters)
local BallService = require(script.Parent.BallService)
local BotService = require(script.Parent.BotService)
local Persona = require(script.Parent.Persona)
local WheelService = require(script.Parent.WheelService)
local AbilityService = require(script.Parent.AbilityService)
local ItemService = require(script.Parent.ItemService)

local MatchService = {}

local state = { phase = "Waiting", Red = 0, Blue = 0, timeLeft = 0 }
local gameState: Folder
local returnTo: { [Player]: CFrame } = {}

local function sync()
	gameState:SetAttribute("Phase", state.phase)
	gameState:SetAttribute("RedScore", state.Red)
	gameState:SetAttribute("BlueScore", state.Blue)
	gameState:SetAttribute("TimeLeft", state.timeLeft)
end

local function announce(text: string, color: Color3?, small: boolean?)
	Remotes.Announce:FireAllClients(text, color, small)
end

function MatchService.phase(): string
	return state.phase
end

local function playersOn(team: string?): { Player }
	local out = {}
	for _, p in Players:GetPlayers() do
		local t = p:GetAttribute("HoopsTeam")
		if t and (team == nil or t == team) then
			table.insert(out, p)
		end
	end
	return out
end

-- A team's bots are the saved Best Team of its first human (College Hoops
-- publishes it as the JSON attribute "BestTeamLineup").
local function lineupFor(team: string): { any }?
	for _, p in playersOn(team) do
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

local function rebalanceBots()
	local anyone = #playersOn(nil) > 0
	for team in Config.TEAMS do
		local want = if BotService.override
			then BotService.override
			elseif Config.BOTS_ENABLED and anyone then math.max(0, Config.TEAM_SIZE - #playersOn(team))
			else 0
		BotService.setLineup(team, lineupFor(team))
		BotService.setCount(team, want)
	end
end

local function spawnPoint(team: string): CFrame
	local pos = Config.SPAWNS[team] + Vector3.new(math.random(-3, 3), 3.5, math.random(-6, 6))
	local rim = Config.HOOPS[Config.ATTACKS[team]]
	return CFrame.lookAt(pos, Vector3.new(rim.X, pos.Y, rim.Z))
end

local function placeOnCourt(player: Player)
	local team = player:GetAttribute("HoopsTeam")
	local char = player.Character
	if team and char and char.Parent then
		Characters.decorate(char, team)
		char:PivotTo(spawnPoint(team))
	end
end

local function join(player: Player)
	if player:GetAttribute("HoopsTeam") then
		return
	end
	local red, blue = #playersOn("Red"), #playersOn("Blue")
	local team = if red < blue then "Red" elseif blue < red then "Blue" elseif math.random() < 0.5 then "Red" else "Blue"
	local char = player.Character
	if char and char.Parent then
		returnTo[player] = char:GetPivot()
	end
	player:SetAttribute("HoopsPoints", 0)
	player:SetAttribute("HoopsShoves", 0)
	player:SetAttribute("HoopsAnkles", 0)
	AbilityService.reset(player)
	ItemService.clear(player)
	player:SetAttribute("HoopsTeam", team)
	placeOnCourt(player)
	-- A human takes a bot's spot on their team.
	rebalanceBots()
	-- Spin for who you play as.
	WheelService.spin(player)
end

local function leave(player: Player)
	if not player:GetAttribute("HoopsTeam") then
		return
	end
	player:SetAttribute("HoopsTeam", nil)
	Persona.clear(player)
	ItemService.clear(player)
	AbilityService.reset(player)
	local char = player.Character
	if char and char.Parent then
		char:SetAttribute("OnFire", nil)
		local flames = char:FindFirstChild("OnFireFlames", true)
		if flames then
			flames:Destroy()
		end
		if BallService.getHolder() == char then
			BallService.resetToCenter()
		end
		Characters.undecorate(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
		local back = returnTo[player]
		if back then
			char:PivotTo(back + Vector3.new(0, 3, 0))
		else
			task.spawn(function()
				pcall(player.LoadCharacter, player)
			end)
		end
	end
	returnTo[player] = nil
	rebalanceBots()
end

MatchService.join = join

-- Studio debug: run the clock out.
function MatchService.debugEnd()
	state.timeLeft = 0
end
MatchService.leave = leave

local function finish(winner: string?)
	if state.phase == "Ended" then
		return
	end
	state.phase = "Ended"
	sync()
	BallService.freeze()
	if winner then
		announce(string.upper(winner) .. " RUNS THE COURT", Config.TEAMS[winner].color)
	else
		announce("DRAW. NOBODY WINS. EVERYBODY'S BRUISED.")
	end

	-- Box score, MVP, and cash paid into Build a College Basketball Squad.
	local lines = {}
	local mvp, mvpScore = nil, -1
	for _, model in Characters.list() do
		local pts = Characters.getStat(model, "Points")
		local hits = Characters.getStat(model, "Shoves")
		local ankles = Characters.getStat(model, "Ankles")
		local player = Characters.playerOf(model)
		local line = {
			name = Characters.displayName(model),
			team = Characters.teamOf(model),
			pts = pts,
			hits = hits,
			ankles = ankles,
			card = Persona.of(model).name,
			hof = Persona.of(model).hof,
			userId = if player then player.UserId else 0,
		}
		table.insert(lines, line)
		local score = pts * 10 + hits * 3 + ankles * 4
		if score > mvpScore then
			mvp, mvpScore = line, score
		end
	end
	table.sort(lines, function(a, b)
		return a.pts > b.pts
	end)
	for _, player in playersOn(nil) do
		local cash = Config.CASH_PLAYED + (player:GetAttribute("HoopsPoints") or 0) * Config.CASH_PER_POINT
		if winner and player:GetAttribute("HoopsTeam") == winner then
			cash += Config.CASH_WIN
		end
		if mvp and mvp.userId == player.UserId then
			cash += Config.CASH_MVP
		end
		WheelService.payCash(player, cash)
		Remotes.Results:FireClient(player, {
			winner = winner,
			red = state.Red,
			blue = state.Blue,
			mvp = mvp and mvp.name,
			lines = lines,
			cash = cash,
		})
	end
end

-- Hot streaks: three buckets in a row and you're on fire until the other team scores.
local streaks: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function streakOwner(model: Model): any
	return Players:GetPlayerFromCharacter(model) or model
end

local function extinguish(team: string)
	for _, model in Characters.list() do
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

local function ignite(model: Model)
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
	announce(Characters.displayName(model) .. " IS ON FIRE!", Color3.fromRGB(255, 120, 30))
	Characters.feed(Characters.displayName(model) .. " is on fire", Color3.fromRGB(255, 120, 30))
end

local SHOT_NAMES = {
	dunk = "SLAM",
	layup = "LAYUP",
	reverse = "REVERSE LAYUP",
	stepback = "STEP-BACK",
	pullup = "PULL-UP",
	fadeaway = "FADEAWAY",
}

local function onScored(team: string, points: number, shooter: Model?, kind: string, rim: Vector3)
	local counts = state.phase == "Playing" or state.phase == "Overtime"
	local who = if shooter then Characters.displayName(shooter) else string.upper(team)
	local name = SHOT_NAMES[kind]
	local label = if points == 4
		then "HALF-COURT HEAVE! "
		elseif name and points == 3 then name .. " THREE! "
		elseif name then name .. "! "
		elseif points == 3 then "FROM DOWNTOWN! "
		else "BUCKET! "
	if kind == "dunk" and shooter and Characters.active(shooter, "LegendUntil") then
		label = "LEGENDARY SLAM! "
	end
	announce(label .. who .. "  +" .. points, Config.TEAMS[team].color)
	Remotes.Effect:FireAllClients("score", rim, team)
	Characters.feed(
		who .. " · " .. string.lower(name or (if points >= 3 then "three" else "jumper")) .. " +" .. points,
		Config.TEAMS[team].color
	)

	if counts then
		state[team] += points
		sync()
		extinguish(Config.otherTeam(team))
		if shooter then
			Characters.addStat(shooter, "Points", points)
			AbilityService.add(shooter, points * Config.ABILITY_PER_POINT)
			local owner = streakOwner(shooter)
			streaks[owner] = (streaks[owner] or 0) + 1
			if streaks[owner] >= Config.ON_FIRE_STREAK then
				ignite(shooter)
			end
		end
		if state.phase == "Overtime" or state[team] >= Config.WIN_SCORE then
			finish(team)
			return
		end
	end
	task.delay(2.2, function()
		if state.phase ~= "Ended" then
			BallService.resetToCenter()
		end
	end)
end

local function resetEveryone()
	for _, p in playersOn(nil) do
		local char = p.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if char then
			char:SetAttribute("StunnedUntil", nil)
			char:SetAttribute("Dunking", nil)
		end
		if hum and hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			placeOnCourt(p)
		end
	end
	BotService.resetPositions()
end

local function anyoneOn(): boolean
	return #playersOn(nil) > 0
end

local function gameLoop()
	while true do
		-- Nobody on the court: sleep until someone joins.
		if not anyoneOn() then
			state.phase = "Waiting"
			state.Red, state.Blue, state.timeLeft = 0, 0, 0
			sync()
			rebalanceBots()
			repeat
				task.wait(1)
			until anyoneOn()
		end

		-- Shootaround: buckets don't count.
		state.phase = "Intermission"
		state.Red, state.Blue = 0, 0
		state.timeLeft = Config.INTERMISSION
		sync()
		rebalanceBots()
		BallService.resetToCenter()
		while state.timeLeft > 0 and anyoneOn() do
			task.wait(1)
			state.timeLeft -= 1
			sync()
		end
		if not anyoneOn() then
			continue
		end

		-- Tip off: fresh box score, empty meters, no boxes.
		for _, model in Characters.list() do
			local holder: Instance = Players:GetPlayerFromCharacter(model) or model
			for _, stat in { "HoopsPoints", "HoopsShoves", "HoopsAnkles" } do
				holder:SetAttribute(stat, 0)
			end
			AbilityService.reset(holder)
			ItemService.clear(holder)
		end
		extinguish("Red")
		extinguish("Blue")
		ItemService.clearBoxes()
		resetEveryone()
		BallService.resetToCenter()
		state.phase = "Playing"
		state.timeLeft = Config.MATCH_TIME
		sync()
		announce("TIP OFF! NO REFS. NO FOULS. NO MERCY.")

		while state.phase == "Playing" and state.timeLeft > 0 and anyoneOn() do
			task.wait(1)
			state.timeLeft -= 1
			sync()
		end

		if state.phase == "Playing" and anyoneOn() then
			if state.Red == state.Blue then
				state.phase = "Overtime"
				state.timeLeft = Config.OVERTIME_LIMIT
				sync()
				announce("SUDDEN DEATH! NEXT BUCKET WINS", Color3.fromRGB(255, 220, 80))
				while state.phase == "Overtime" and state.timeLeft > 0 and anyoneOn() do
					task.wait(1)
					state.timeLeft -= 1
					sync()
				end
				if state.phase == "Overtime" and anyoneOn() then
					finish(nil)
				end
			else
				finish(if state.Red > state.Blue then "Red" else "Blue")
			end
		end

		if state.phase == "Ended" then
			state.timeLeft = Config.END_TIME
			sync()
			task.wait(Config.END_TIME)
		end
	end
end

function MatchService.init()
	gameState = Instance.new("Folder")
	gameState.Name = "IllegalHoopsState"
	gameState.Parent = ReplicatedStorage
	sync()

	BallService.onScored = onScored
	BotService.getPhase = MatchService.phase
	AbilityService.getPhase = MatchService.phase
	ItemService.getPhase = MatchService.phase
	ItemService.getScore = function(team: string): number
		return state[team] or 0
	end

	local function watch(player: Player)
		-- Respawning (reset, fall) while on the court puts you back on your side.
		player.CharacterAdded:Connect(function()
			if player:GetAttribute("HoopsTeam") then
				task.wait(0.2)
				placeOnCourt(player)
			end
		end)
		-- A new Best Team updates your bots.
		for _, name in { "BestTeamLineup", "IllegalHoopsTestLineup" } do
			player:GetAttributeChangedSignal(name):Connect(function()
				if player:GetAttribute("HoopsTeam") then
					rebalanceBots()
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
		if player:GetAttribute("HoopsTeam") then
			player:SetAttribute("HoopsTeam", nil)
			task.defer(rebalanceBots)
		end
	end)

	task.spawn(gameLoop)
end

return MatchService
