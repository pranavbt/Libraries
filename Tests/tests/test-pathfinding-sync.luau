-- An agent whose path is answered at once, before it waits for the answer.
--
-- PathfindingService does that for a goal it can refuse on sight, and the shim's ComputeAsync
-- never yields either, so every answer here comes inside the request itself.
local rbx = require("./shim/roblox")
local task = require("@lune/task")
local PathAgent = require("./shim/library")("Pathfinding", "PathAgent")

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

print("an answer that comes at once is still heard")
do
	local model = rbx.Instance.new("Model")
	local humanoid, root = rbx.Instance.new("Humanoid"), rbx.Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Position = rbx.Vector3.new(0, 3, 0)
	humanoid.Parent, root.Parent = model, model
	humanoid.Health = 100
	local moves = 0
	humanoid.MoveTo = function()
		moves += 1
	end

	local agent = PathAgent.new(humanoid, root, { straightLineMax = 0 })
	agent:SetGoal(rbx.Vector3.new(4000, 3, 0))
	task.wait(0.3)
	check("the first goal gets an answer", agent:GetStatus() ~= "Computing", agent:GetStatus())
	local before = moves
	agent:SetGoal(rbx.Vector3.new(40, 3, 0))
	task.wait(3)
	check("and so does the next one", agent:GetStatus() ~= "Computing", agent:GetStatus())
	check("the body was told to move again", moves > before, moves)
	agent:Destroy()
end

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	error("test-pathfinding-sync failed")
end
