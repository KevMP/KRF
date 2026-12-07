--!strict
local MotionRoot = {}

function MotionRoot.Select(model: Model?): (BasePart?, string?)
	if model == nil then
		return nil, "MotionRootMissing"
	end

	if model:FindFirstChildOfClass("Humanoid") == nil then
		return model.PrimaryPart, if model.PrimaryPart then nil else "MotionRootMissing"
	end

	local candidate: Instance? = nil

	for _, child in model:GetChildren() do
		if child.Name == "HumanoidRootPart" then
			if candidate then
				return nil, "MotionRootAmbiguous"
			end

			candidate = child
		end
	end

	local root: BasePart? = if candidate and candidate:IsA("BasePart") then candidate else nil

	return root, if root then nil else "MotionRootMissing"
end

return table.freeze(MotionRoot)
