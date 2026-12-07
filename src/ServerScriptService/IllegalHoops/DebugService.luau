-- Studio-only test hooks. From the Server command bar:
--   workspace:SetAttribute("IllegalHoopsDebug", "bots:0")     -- bots per team
--   workspace:SetAttribute("IllegalHoopsDebug", "give")       -- hand the ball to the first player
--   workspace:SetAttribute("IllegalHoopsDebug", "shottest")   -- perfect shots from several ranges
--   workspace:SetAttribute("IllegalHoopsDebug", "dunktest")   -- a bot dunk
--   workspace:SetAttribute("IllegalHoopsDebug", "p1dunk")     -- player 1 dunks (or "p1three": a perfect three)
--   workspace:SetAttribute("IllegalHoopsDebug", "join")       -- player 1 joins the court
--   workspace:SetAttribute("IllegalHoopsDebug", "lineup")     -- give player 1 a sample Best Team
--   workspace:SetAttribute("IllegalHoopsDebug", "wheelhof")   -- player 1 re-spins and lands a Hall of Famer
--   workspace:SetAttribute("IllegalHoopsDebug", "wheel")      -- player 1 re-spins the wheel
--   workspace:SetAttribute("IllegalHoopsDebug", "meter")      -- fill player 1's ability meter
--   workspace:SetAttribute("IllegalHoopsDebug", "item:Freeze") -- give player 1 an item
--   workspace:SetAttribute("IllegalHoopsDebug", "box")        -- spawn mystery boxes now
--   workspace:SetAttribute("IllegalHoopsDebug", "touch")      -- toggle the phone touch pad on desktop
--   workspace:SetAttribute("IllegalHoopsDebug", "end")        -- end the current game now
--   workspace:SetAttribute("IllegalHoopsDebug", "wheelstats") -- roll 20000 wheels and print the odds
--   workspace:SetAttribute("IllegalHoopsDebug", "queue:OneA") -- walk player 1 onto a queue pad of that court
--   workspace:SetAttribute("IllegalHoopsDebug", "fxall")      -- player 1 owns every score effect (not saved)
--   workspace:SetAttribute("IllegalHoopsDebug", "fx:Galaxy")  -- equip a score effect on player 1
--   workspace:SetAttribute("IllegalHoopsDebug", "fxshow:Galaxy") -- replay a score effect at player 1's rim
--   workspace:SetAttribute("IllegalHoopsDebug", "inboundtest") -- inbound taker, shove-the-inbounder and a 1/2/3 pass
--   workspace:SetAttribute("IllegalHoopsDebug", "leave")      -- player 1 leaves their court
--   workspace:SetAttribute("IllegalHoopsDebug", "defensetest") -- scripted steals + blocks vs a bot, prints the rates
--   workspace:SetAttribute("IllegalHoopsDebug", "steal")      -- player 1 tries a steal / "block" a block
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("IllegalHoops")
local Config = require(Shared.Config)
local Courts = require(Shared.Courts)
local BallService = require(script.Parent.BallService)
local BotService = require(script.Parent.BotService)
local WheelService = require(script.Parent.WheelService)
local AbilityService = require(script.Parent.AbilityService)
local FxService = require(script.Parent.FxService)

local DebugService = {}

-- Court of player 1 (Main when they're not on one).
local function p1Court(): string
	local p = Players:GetPlayers()[1]
	return (p and p:GetAttribute("HoopsCourt")) or "Main"
end

local function testBot(): Model?
	local c = p1Court()
	BotService.setCount(c, "Blue", 0)
	BotService.setCount(c, "Red", 1)
	local bot = BotService.list(c, "Red")[1]
	if bot then
		bot:SetAttribute("DebugFrozen", true)
	end
	return bot
end

local function placeAndShoot(bot: Model, dist: number, charge: number): boolean
	local player = Players:GetPlayerFromCharacter(bot)
	local owner: Instance = player or bot
	local court = Courts.get(owner:GetAttribute(if player then "HoopsCourt" else "Court")) :: Courts.Court
	local rim = Courts.rimFor(court, owner:GetAttribute(if player then "HoopsTeam" else "Team") or "Red")
	local root = bot:FindFirstChild("HumanoidRootPart") :: BasePart
	local hum = bot:FindFirstChildOfClass("Humanoid") :: Humanoid
	local pos = Vector3.new(rim.X, Courts.floorY(court) + 3, rim.Z) + Courts.towardCenter(court, rim) * dist
	bot:PivotTo(CFrame.lookAt(pos, Vector3.new(rim.X, pos.Y, rim.Z)))
	hum:MoveTo(pos)
	root.Anchored = true
	BallService.debugGive(bot)
	task.wait(0.2)
	local scored = false
	local prev = BallService.onScored
	BallService.onScored = function(...)
		scored = true
		if prev then
			prev(...)
		end
	end
	root.Anchored = false
	BallService.shoot(bot, charge)
	root.Anchored = true
	local t0 = os.clock()
	while os.clock() - t0 < 2.5 and not scored do
		task.wait(0.05)
	end
	BallService.onScored = prev
	root.Anchored = false
	return scored
end

local function run(cmd: string)
	print("[IllegalHoops] " .. cmd)
	local bots = string.match(cmd, "^bots:(%d+)$")
	if bots then
		BotService.override = tonumber(bots)
		BotService.setCount(p1Court(), "Red", tonumber(bots) :: number)
		BotService.setCount(p1Court(), "Blue", tonumber(bots) :: number)
	elseif cmd == "setup" then
		-- Player 1 at the top of the key facing their hoop, with the ball.
		local p = Players:GetPlayers()[1]
		local team = p and p:GetAttribute("HoopsTeam")
		if p and p.Character and team then
			local court = Courts.get(p1Court()) :: Courts.Court
			local rim = Courts.rimFor(court, team)
			local pos = Vector3.new(rim.X, Courts.floorY(court) + 3.2, rim.Z) + Courts.towardCenter(court, rim) * 20
			p.Character:PivotTo(CFrame.lookAt(pos, Vector3.new(rim.X, pos.Y, rim.Z)))
			task.wait(0.3)
			BallService.debugGive(p.Character)
		end
	elseif cmd == "join" then
		local p = Players:GetPlayers()[1]
		if p then
			require(script.Parent.MatchService).join(p)
		end
	elseif cmd == "lineup" then
		local p = Players:GetPlayers()[1]
		if p then
			p:SetAttribute(
				"IllegalHoopsTestLineup",
				game:GetService("HttpService"):JSONEncode({
					{ id = "t1", name = "Test Guard", position = "PG", overall = 99 },
					{ id = "t2", name = "Test Wing", position = "SF", overall = 88 },
					{ id = "t3", name = "Test Big", position = "C", overall = 75 },
				})
			)
		end
	elseif cmd == "give" then
		local p = Players:GetPlayers()[1]
		if p and p.Character then
			BallService.debugGive(p.Character)
		end
	elseif cmd == "shottest" then
		local bot = testBot()
		if not bot then
			warn("[IllegalHoops] no test bot")
			return
		end
		local made, total = 0, 0
		for _, dist in { 12, 16, 20, 25, 30, 38 } do
			for _ = 1, 3 do
				local ok = placeAndShoot(bot, dist, Config.SWEET_SPOT)
				total += 1
				made += if ok then 1 else 0
				print(
					string.format(
						"[IllegalHoops] perfect shot from %d studs: %s",
						dist,
						if ok then "MADE" else "missed"
					)
				)
			end
		end
		print(string.format("[IllegalHoops] shottest %d/%d perfect shots made", made, total))
		local bad = 0
		for _ = 1, 6 do
			bad += if placeAndShoot(bot, 20, 0.2) then 1 else 0
		end
		print(string.format("[IllegalHoops] badly timed shots made: %d/6", bad))
	elseif cmd == "p1dunk" or cmd == "p1three" then
		local p = Players:GetPlayers()[1]
		if p and p.Character then
			local ok = placeAndShoot(p.Character, if cmd == "p1dunk" then 6 else 25, Config.SWEET_SPOT)
			print("[IllegalHoops] " .. cmd .. ": " .. (if ok then "SCORED" else "missed"))
		end
	elseif string.sub(cmd, 1, 7) == "fxshow:" then
		-- Play a score effect on player 1's rim every 3 seconds, 4 times (no points).
		local p = Players:GetPlayers()[1]
		local court = p and Courts.get(p:GetAttribute("HoopsCourt"))
		if court and p.Character then
			local Remotes = require(Shared.Remotes)
			local rim = Courts.rimFor(court, p:GetAttribute("HoopsTeam") or "Red")
			for _ = 1, 4 do
				Remotes.Effect:FireAllClients(
					"score",
					rim,
					{ team = p:GetAttribute("HoopsTeam"), fx = string.sub(cmd, 8), kind = "dunk", points = 2 },
					p.Character
				)
				task.wait(3)
			end
		end
	elseif cmd == "dunktest" then
		local bot = testBot()
		if bot then
			print("[IllegalHoops] dunk: " .. (if placeAndShoot(bot, 6, Config.SWEET_SPOT) then "SCORED" else "failed"))
		end
	elseif cmd == "wheel" or cmd == "wheelhof" then
		local p = Players:GetPlayers()[1]
		if p and p:GetAttribute("HoopsTeam") then
			WheelService.forceHof = cmd == "wheelhof"
			WheelService.spin(p)
		end
	elseif cmd == "meter" then
		local p = Players:GetPlayers()[1]
		if p and p.Character then
			AbilityService.add(p.Character, 100)
		end
	elseif string.sub(cmd, 1, 5) == "item:" then
		local p = Players:GetPlayers()[1]
		if p then
			p:SetAttribute("HoopsItem", string.sub(cmd, 6))
		end
	elseif cmd == "touch" then
		-- Show the phone touch pad on desktop (toggle).
		workspace:SetAttribute("IllegalHoopsForceTouch", not workspace:GetAttribute("IllegalHoopsForceTouch"))
	elseif string.sub(cmd, 1, 6) == "queue:" then
		local p = Players:GetPlayers()[1]
		if p then
			require(script.Parent.MatchService).queue(p, string.sub(cmd, 7))
		end
	elseif cmd == "leave" then
		local p = Players:GetPlayers()[1]
		if p then
			require(script.Parent.MatchService).leave(p)
		end
	elseif cmd == "inboundtest" then
		-- Player 1's team inbounds: who takes it, can an opponent shove them, does a 1/2/3 pass land.
		local p = Players:GetPlayers()[1]
		local char = p and p.Character
		local team = p and p:GetAttribute("HoopsTeam")
		if not (char and team) then
			return
		end
		local court = p1Court()
		BallService.inbound(court, team)
		task.wait(0.6)
		local holder = BallService.getHolder(court)
		print(
			"[IllegalHoops] inbound taker:",
			holder and holder.Name,
			"inbounding:",
			holder and holder:GetAttribute("Inbounding")
		)
		local Characters = require(script.Parent.Characters)
		local CombatService = require(script.Parent.CombatService)
		local mate, foe
		for _, m in Characters.list(court) do
			if m ~= char then
				if Characters.teamOf(m) == team then
					mate = mate or m
				else
					foe = foe or m
				end
			end
		end
		local root = Characters.root(char)
		if foe and root then
			local at = root.Position + root.CFrame.LookVector * 3
			foe:PivotTo(CFrame.lookAt(at, root.Position))
			task.wait(0.2)
			print("[IllegalHoops] shove inbounder:", CombatService.shove(foe), "still holding:", BallService.has(char))
		end
		if foe then
			-- Out of the passing lane, so the pass test is clean.
			foe:PivotTo(CFrame.new(Courts.get(court).origin + Vector3.new(0, 4, 30)))
		end
		if mate then
			print(
				"[IllegalHoops] foe",
				foe and foe.Name,
				foe and Characters.teamOf(foe),
				"mate",
				mate.Name,
				Characters.teamOf(mate)
			)
			BallService.pass(char, nil, mate)
			for i = 1, 8 do
				task.wait(0.3)
				local h = BallService.getHolder(court)
				print(
					"[IllegalHoops] pass to",
					mate.Name,
					i,
					"-> holder:",
					h and h.Name,
					"ball",
					BallService.position(court)
				)
				if h then
					break
				end
			end
		end
	elseif cmd == "fxall" then
		local p = Players:GetPlayers()[1]
		if p then
			FxService.debugGrantAll(p)
		end
	elseif string.sub(cmd, 1, 3) == "fx:" then
		local p = Players:GetPlayers()[1]
		if p then
			FxService.debugGrantAll(p)
			FxService.equip(p, string.sub(cmd, 4))
		end
	elseif cmd == "steal" or cmd == "block" then
		local p = Players:GetPlayers()[1]
		if p and p.Character then
			print("[IllegalHoops] " .. cmd .. ": " .. tostring(BallService[cmd](p.Character)))
		end
	elseif cmd == "defensetest" then
		-- Player 1 vs one frozen opposing bot: 10 steals from behind, 10 blocks timed on the release.
		local p = Players:GetPlayers()[1]
		local char = p and p.Character
		local myTeam = p and p:GetAttribute("HoopsTeam")
		local court = Courts.get(p1Court())
		if not (char and myTeam and court) then
			return
		end
		local foe = Config.otherTeam(myTeam)
		BotService.setCount(court.id, myTeam, 0)
		BotService.setCount(court.id, foe, 1)
		task.wait(1)
		local bot = BotService.list(court.id, foe)[1]
		if not bot then
			warn("[IllegalHoops] defensetest: no bot")
			return
		end
		bot:SetAttribute("DebugFrozen", true)
		local rim = Courts.rimFor(court, foe)
		local toward = Courts.towardCenter(court, rim)
		local floor = Courts.floorY(court) + 3
		local function at(dist: number): Vector3
			return Vector3.new(rim.X, floor, rim.Z) + toward * dist
		end
		local steals, blocks = 0, 0
		for _ = 1, 10 do
			BallService.debugGive(bot)
			bot:PivotTo(CFrame.lookAt(at(18), at(0)))
			char:PivotTo(CFrame.lookAt(at(20.5), at(18)))
			task.wait(0.2)
			if BallService.steal(char) then
				steals += 1
			end
			task.wait(1.3)
		end
		for _ = 1, 10 do
			local before = p:GetAttribute("HoopsBlocks") or 0
			bot:PivotTo(CFrame.lookAt(at(18), at(0)))
			char:PivotTo(CFrame.lookAt(at(15), at(18)))
			BallService.debugGive(bot)
			task.wait(0.3)
			BallService.block(char)
			task.wait(0.08)
			BallService.shoot(bot, Config.SWEET_SPOT)
			task.wait(1.6)
			if (p:GetAttribute("HoopsBlocks") or 0) > before then
				blocks += 1
			end
		end
		bot:SetAttribute("DebugFrozen", nil)
		print(string.format("[IllegalHoops] defensetest: steals %d/10 from behind, blocks %d/10 timed", steals, blocks))
	elseif cmd == "box" then
		DebugService.spawnBoxes(p1Court())
	elseif cmd == "end" then
		DebugService.endGame(p1Court())
	elseif cmd == "wheelstats" then
		local hofWins, hofSlots, zero, two = 0, 0, 0, 0
		local n = 20000
		for _ = 1, n do
			local slots, win = WheelService.roll()
			local count = 0
			for _, card in slots do
				if WheelService.isSpecial(card) then
					count += 1
				end
			end
			hofSlots += count
			zero += if count == 0 then 1 else 0
			two += if count == 2 then 1 else 0
			hofWins += if WheelService.isSpecial(slots[win]) then 1 else 0
		end
		print(
			string.format(
				"[IllegalHoops] wheelstats: HOF won %.2f%%, avg HOF slices %.2f, 0 slices %.1f%%, 2 slices %.1f%%",
				hofWins / n * 100,
				hofSlots / n,
				zero / n * 100,
				two / n * 100
			)
		)
	end
end

-- Filled in by init.server (avoids requiring MatchService / ItemService here).
DebugService.spawnBoxes = function(_court: string) end
DebugService.endGame = function(_court: string) end

-- Studio: if a DebugAutoplay module exists, run its commands once someone joins the court.
local function autoplay()
	local module = script.Parent:FindFirstChild("DebugAutoplay")
	if not module then
		return
	end
	local ok, steps = pcall(require, module)
	if not ok or typeof(steps) ~= "table" then
		return
	end
	task.spawn(function()
		repeat
			task.wait(1)
			local p = Players:GetPlayers()[1]
		until p and p:GetAttribute("HoopsTeam")
		for _, step in steps do
			task.wait(step.after or 1)
			run(step.cmd)
		end
	end)
end

function DebugService.init()
	if RunService:IsStudio() then
		autoplay()
	end
	if not RunService:IsStudio() then
		return
	end
	workspace:SetAttribute("IllegalHoopsDebug", "")
	workspace:GetAttributeChangedSignal("IllegalHoopsDebug"):Connect(function()
		local cmd = workspace:GetAttribute("IllegalHoopsDebug")
		if typeof(cmd) == "string" and cmd ~= "" then
			task.spawn(run, cmd)
		end
	end)
end

return DebugService
