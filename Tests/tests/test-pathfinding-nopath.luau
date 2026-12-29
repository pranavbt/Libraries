-- PathAgent after a NoPath: it holds off before searching again (Options.noPathRetry).
--
-- A search that finds no path is the pathfinder's worst case: it gives up only after searching
-- everything reachable from the start (~100 ms of the engine's pathfinding thread on a big map,
-- against a few ms for a path it finds). The agent used to ask again 0.4 s after every NoPath,
-- for as long as its goal stayed unreachable, so a few stuck agents kept that thread busy with
-- searches that could only fail (a live server's profile, 4 Dec 2026: 9 of 10 searches NoPath,
-- 77-103 ms each). Now: nothing for noPathRetry after a NoPath; the same goal from the same
-- place waits double each further failure, up to noPathRetryMax; the goal or the body moving
-- past repathThreshold, or a path found, ends it.
--
-- Timed in real seconds (the agent's loop runs on os.clock and task.wait), with margins of a
-- tenth of a second or more around every expected search.
local library = require("./shim/library")
local rbx = require("./shim/roblox")
local Paths = library("Pathfinding", "Paths")
local PathAgent = library("Pathfinding", "PathAgent")
local process = require("@lune/process")
local task = require("@lune/task")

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

local V = rbx.Vector3.new
local NoPath = rbx.Enum.PathStatus.NoPath
local Success = rbx.Enum.PathStatus.Success

local function newAgent(options)
	local model = rbx.Instance.new("Model")
	model.Parent = rbx.workspace
	local humanoid = rbx.Instance.new("Humanoid")
	humanoid.Parent = model
	local root = rbx.Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Position = V(0, 0, 0)
	root.Parent = model
	return PathAgent.new(humanoid, root, options), root
end

-- Searches since `base`.
local function since(base)
	return rbx.pathComputes() - base
end

print("an unreachable goal is searched once, then held off")
do
	Paths.reset()
	rbx.setPathResult(NoPath)
	local agent, root = newAgent({ repathThreshold = 8, noPathRetry = 0.5, noPathRetryMax = 30 })
	local base = rbx.pathComputes()
	local far = V(100, 0, 0) -- past straightLineMax (24): no nudge, the agent holds

	agent:SetGoal(far) -- t = 0: the first search
	task.wait(0.2)
	check("one search", since(base) == 1, since(base))
	check("and the goal reported Unreachable", agent:GetStatus() == "Unreachable", agent:GetStatus())

	task.wait(0.8) -- t = 1.0. The old agent: searches at 0, 0.4 and 0.8.
	check("one more after noPathRetry (0.5 s), not one every 0.4 s", since(base) == 2, since(base))

	-- The second failure (t 0.5) doubled the same goal's wait to 1 s: nothing before t 1.5.
	agent:Stop()
	agent:SetGoal(far) -- a brain re-picking the same spot, while the loop is mid-wait in its hold
	-- (read at once: GoTo and Approach poll straight after SetGoal - Codex's review, 4 Dec)
	check("re-picked, it reads Unreachable at once", agent:GetStatus() == "Unreachable", agent:GetStatus())
	task.wait(0.2) -- t = 1.2
	check("Stop then the same goal again buys no fresh search", since(base) == 2, since(base))
	check("and it is still Unreachable, not Computing", agent:GetStatus() == "Unreachable", agent:GetStatus())

	-- A different goal waits only out the short hold (0.5 s after the failure at t 0.5).
	agent:SetGoal(V(-100, 0, 0))
	check("a new goal reports Computing while held", agent:GetStatus() == "Computing", agent:GetStatus())
	task.wait(0.3) -- t = 1.5
	check("then is searched as soon as the short hold lifts", since(base) == 3, since(base))
	check("and found unreachable too", agent:GetStatus() == "Unreachable", agent:GetStatus())

	-- The body moved past repathThreshold, and now a path exists: searched after the short hold.
	rbx.setPathResult(Success, {
		{ Position = V(0, 0, 20), Action = rbx.Enum.PathWaypointAction.Walk },
		{ Position = V(-100, 0, 0), Action = rbx.Enum.PathWaypointAction.Walk },
	})
	root.Position = V(0, 0, 20)
	task.wait(0.6) -- t = 2.1; that failure (t ~1.25) held all searches till ~1.75
	check("a moved body searches again", since(base) == 4, since(base))
	check("and walks the path it found", agent:GetStatus() == "Moving", agent:GetStatus())
	agent:Destroy()
end

print("the same goal from the same place waits double each failure")
do
	Paths.reset()
	rbx.setPathResult(NoPath)
	local agent = newAgent({ repathThreshold = 8, noPathRetry = 0.3, noPathRetryMax = 30 })
	local base = rbx.pathComputes()
	agent:SetGoal(V(100, 0, 0)) -- searches at 0, 0.3, 0.9 (0.3 + 0.6), 2.1 (0.9 + 1.2)
	task.wait(0.45)
	check("two searches by 0.45 s", since(base) == 2, since(base))
	task.wait(0.35) -- 0.8
	check("none more before 0.9 s (the wait doubled to 0.6)", since(base) == 2, since(base))
	task.wait(0.3) -- 1.1
	check("the third at 0.9 s", since(base) == 3, since(base))
	task.wait(0.8) -- 1.9
	check("none more before 2.1 s (doubled again to 1.2)", since(base) == 3, since(base))
	agent:Destroy()
end

print("the doubling stops at noPathRetryMax")
do
	Paths.reset()
	rbx.setPathResult(NoPath)
	local agent = newAgent({ repathThreshold = 8, noPathRetry = 0.2, noPathRetryMax = 0.4 })
	local base = rbx.pathComputes()
	agent:SetGoal(V(100, 0, 0)) -- searches at 0, 0.2, 0.6, 1.0, 1.4 (uncapped: 0, 0.2, 0.6, 1.4)
	task.wait(1.2)
	check("four searches by 1.2 s: capped at 0.4 s apart", since(base) == 4, since(base))
	agent:Destroy()
end

print(("\n%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	process.exit(1)
end
