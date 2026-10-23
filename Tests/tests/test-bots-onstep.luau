-- bot.onStep: called once per planner step, with the step's time and the last one's.
--
-- Why it exists: a host that watches how often its bots think (a governor refusing new
-- work while decisions come too slowly) otherwise reads every bot's
-- planner.lastSteppedAt every frame to find out which of them moved. The hook makes a
-- step an event, so the host only looks at the bots that stepped.
--
-- What it promises, and so what this file holds it to: exactly one call per stamp of
-- lastSteppedAt, whatever route stepped the bot, BEFORE the step's decision (so a step
-- a throwing canRun ends is still announced), never for a step that never reached the
-- planner, and an error in the hook contained like every other consumer hook.
local Bots = require("./shim/library")("Bots")

local passed, failed = 0, 0
local function check(name, ok, detail)
	if ok then
		passed += 1
		print(("  ok   %s"):format(name))
	else
		failed += 1
		print(("  FAIL %s -- %s"):format(name, tostring(detail)))
	end
end

local now = 1000
Bots.setClock(function()
	return now
end)
-- A fixed generator: phases and jitters land the same way every run.
local seed = 1
Bots.setRandom(function()
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end)

local updates = 0
local function goals(canRun: (() -> boolean)?): { any }
	return {
		{
			name = "Work",
			canRun = canRun or function()
				return true
			end,
			actions = {
				{
					name = "Busy",
					update = function()
						updates += 1
						return "Running"
					end,
				},
			},
		},
	}
end

-- (every call: the bot, its time, the previous step's, and what the planner held then)
local function recorder(): ({ any }, (any, number, number?) -> ())
	local calls: { any } = {}
	local function onStep(bot: any, at: number, previous: number?)
		local stamp, goal = bot.planner.lastSteppedAt, bot:currentGoal()
		table.insert(calls, { bot = bot, at = at, previous = previous, stamp = stamp, goal = goal })
	end
	return calls, onStep
end

print("once per step, whatever stepped it, with its time and the last one's")
do
	Bots.Brain.reset(true)
	local squad = Bots.Blackboard.new("squad")
	local calls, onStep = recorder()
	local bot = Bots.Bot.new({ goals = goals(), group = squad, onStep = onStep })

	Bots.Brain.tick(1000)
	check("a tick: one call", #calls == 1, #calls)
	check("... its time the step's", calls[1].at == 1000 and calls[1].stamp == 1000, calls[1].at)
	check("... no previous on the first step", calls[1].previous == nil, calls[1].previous)
	check("... the bot itself", calls[1].bot == bot)

	Bots.Brain.tick(1000.5)
	check("a second tick: a second call", #calls == 2, #calls)
	check("... previous the first step's", calls[2].previous == 1000 and calls[2].at == 1000.5, calls[2].previous)

	bot:stimulate(nil, 1000.6)
	check("a stimulate: one call", #calls == 3 and calls[3].at == 1000.6 and calls[3].previous == 1000.5, #calls)

	Bots.Brain.stimulateGroup(squad, { order = "go" }, 1000.7)
	check("a group stimulate: one call", #calls == 4 and calls[4].at == 1000.7, #calls)

	-- The drain steps it once it is due again (a stimulate pushed its next step out).
	Bots.Brain.step(1000.75, 1)
	check("the drain, not yet due: no call", #calls == 4, #calls)
	Bots.Brain.step(1002, 1)
	check("the drain, due: one call", #calls == 5 and calls[5].at == 1002 and calls[5].previous == 1000.7, #calls)

	-- A direct planner step (a host driving the planner itself).
	Bots.Planner.step(bot, 1003, Bots.Brain.tunables())
	check("a direct Planner.step: one call", #calls == 6 and calls[6].at == 1003, #calls)

	local every = true
	for _, call in calls do
		every = every and call.stamp == call.at
	end
	check("every call sees lastSteppedAt already stamped with its time", every)
	bot:destroy()
end

print("before the step's decision")
do
	Bots.Brain.reset(true)
	local calls, onStep = recorder()
	local bot = Bots.Bot.new({ goals = goals(), onStep = onStep })
	Bots.Brain.tick(1000)
	check("the first step's call: nothing adopted yet", calls[1].goal == nil, calls[1].goal)
	check("... the step then adopts", bot:currentGoal() == "Work", bot:currentGoal())
	Bots.Brain.tick(1000.5)
	check("the next one's: what the last step decided", calls[2].goal == "Work", calls[2].goal)
	bot:destroy()
end

print("assigned after creation, and cleared")
do
	Bots.Brain.reset(true)
	local bot = Bots.Bot.new({ goals = goals() })
	Bots.Brain.tick(1000)
	check("a bot without one steps as before", bot.planner.lastSteppedAt == 1000, bot.planner.lastSteppedAt)
	local calls, onStep = recorder()
	bot.onStep = onStep
	Bots.Brain.tick(1000.5)
	check("assigned: called at the next step", #calls == 1 and calls[1].previous == 1000, #calls)
	bot.onStep = nil
	Bots.Brain.tick(1001)
	check("cleared: no more calls", #calls == 1, #calls)
	check("... and the step still ran", bot.planner.lastSteppedAt == 1001, bot.planner.lastSteppedAt)
	bot:destroy()
end

print("a step a throwing canRun ends is still announced")
do
	Bots.Brain.reset(true)
	local calls, onStep = recorder()
	-- (Brain's per-bot isolation warns about this bot's step: expected below)
	local bot = Bots.Bot.new({
		goals = goals(function()
			error("a canRun that throws")
		end),
		onStep = onStep,
	})
	Bots.Brain.tick(1000)
	check("one call", #calls == 1 and calls[1].at == 1000, #calls)
	check("... for the stamp the step made", bot.planner.lastSteppedAt == 1000, bot.planner.lastSteppedAt)
	bot:destroy()
end

print("a throwing onStep is contained")
do
	Bots.Brain.reset(true)
	local tries = 0
	-- (its error is warned: expected below)
	local bot = Bots.Bot.new({
		goals = goals(),
		onStep = function()
			tries += 1
			error("an onStep that throws")
		end,
	})
	local before = updates
	Bots.Brain.tick(1000)
	check("it was called", tries == 1, tries)
	check("... and the step went on: the goal adopted", bot:currentGoal() == "Work", bot:currentGoal())
	check("... its action run", updates == before + 1, updates - before)
	Bots.Brain.tick(1000.5)
	check("... and the next step too", tries == 2 and updates == before + 2, tries)
	bot:destroy()
end

print("a step that never reaches the planner calls nothing")
do
	Bots.Brain.reset(true)
	local calls, onStep = recorder()
	-- A personal sensor that throws: Brain skips the bot's planner step (warned: expected below).
	local bot = Bots.Bot.new({
		goals = goals(),
		onStep = onStep,
		sensors = {
			broken = function()
				error("a sensor that throws")
			end,
		},
	})
	Bots.Brain.tick(1000)
	check("a bot whose personal sensor threw: no call", #calls == 0, #calls)
	check("... and no stamp", bot.planner.lastSteppedAt == nil, bot.planner.lastSteppedAt)
	bot:destroy()

	-- A step refused because the bot's last one is still suspended (a hook yielded; warned).
	local calls2, onStep2 = recorder()
	local other = Bots.Bot.new({ goals = goals(), onStep = onStep2 })
	Bots.Brain.tick(1001)
	check("primed", #calls2 == 1, #calls2)
	other.planner.stepping = true
	other:stimulate(nil, 1001.5)
	check("a refused re-entry: no call", #calls2 == 1, #calls2)
	other.planner.stepping = false
	other:stimulate(nil, 1002)
	check("... called again once it may step", #calls2 == 2 and calls2[2].previous == 1001, #calls2)
	other:destroy()
end

print("Bot.new checks it")
do
	Bots.Brain.reset(true)
	local ok = pcall(Bots.Bot.new, { goals = goals(), onStep = 5 })
	check("a non-function onStep is refused", not ok)
	check("... and nothing registered", Bots.Brain.count() == 0, Bots.Brain.count())
end

Bots.setClock(nil)
Bots.setRandom(nil)
Bots.Brain.reset(true)
print(("\n%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	error("test failures")
end
