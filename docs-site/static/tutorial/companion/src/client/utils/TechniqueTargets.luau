--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueReach = require(ReplicatedStorage.Shared.TechniqueReach)

local TechniqueTargets = {}

function TechniqueTargets.Find(attacker: Model, technique: Techniques.Technique): { KRF.ActorView }
	local folder = workspace:FindFirstChild("Dummies")
	local models: { Model } = {}
	for _, view: KRF.ActorView in KRF.ActorViewRegistry.GetAllActorViews() do
		local model = view:GetModel()
		if
			model ~= nil
			and folder ~= nil
			and model.Parent == folder
			and (view:GetResources():GetCurrent("Health") or 0) > 0
		then
			table.insert(models, model)
		end
	end
	local targets: { KRF.ActorView } = {}
	for _, model in TechniqueReach.Find(attacker, technique, models) do
		local view = KRF.ActorViewRegistry.GetActorViewByModel(model)
		if view ~= nil then
			table.insert(targets, view)
		end
	end
	return targets
end

return TechniqueTargets
