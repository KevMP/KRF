--!strict
local Techniques = require(script.Parent.Techniques)

local TechniqueReach = {}
type Candidate = { model: Model, distance: number }

function TechniqueReach.Find(attacker: Model, technique: Techniques.Technique, models: { Model }): { Model }
	local root = attacker:FindFirstChild("HumanoidRootPart")
	local hits: { Model } = {}
	if root == nil or not root:IsA("BasePart") then
		return hits
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	if look.Magnitude < 0.001 then
		return hits
	end
	local facing = look.Unit
	local minimumDot = math.cos(math.rad(technique.halfAngle))
	local candidates: { Candidate } = {}
	local ray = RaycastParams.new()
	ray.FilterType = Enum.RaycastFilterType.Exclude
	ray.FilterDescendantsInstances = { attacker }
	for _, model in models do
		local targetRoot = model:FindFirstChild("HumanoidRootPart")
		if model == attacker or targetRoot == nil or not targetRoot:IsA("BasePart") then
			continue
		end
		local delta = targetRoot.Position - root.Position
		local horizontal = Vector3.new(delta.X, 0, delta.Z)
		local inCone = horizontal.Magnitude < 0.001 or facing:Dot(horizontal.Unit) >= minimumDot
		if delta.Magnitude > technique.range or not inCone then
			continue
		end
		local obstruction = workspace:Raycast(root.Position, delta, ray)
		if obstruction == nil or obstruction.Instance:IsDescendantOf(model) then
			table.insert(candidates, { model = model, distance = delta.Magnitude })
		end
	end
	table.sort(candidates, function(first: Candidate, second: Candidate)
		return first.distance < second.distance
	end)
	for index = 1, math.min(#candidates, technique.maxTargets) do
		table.insert(hits, candidates[index].model)
	end
	return hits
end

return TechniqueReach
