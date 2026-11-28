--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueReach = require(ReplicatedStorage.Shared.TechniqueReach)
local TechniqueTargets = {}
function TechniqueTargets.Find(attacker: Model, technique: Techniques.Technique): { KRF.Actor }
	local folder = workspace:FindFirstChild("Dummies")
	local models: { Model } = {}
	if folder ~= nil then
		for _, model in folder:GetChildren() do
			if model:IsA("Model") then
				local actor = KRF.ActorRegistry.GetActorByModel(model)
				local resources = if actor ~= nil
					then actor:GetController("ResourceController") :: KRF.ResourceController
					else nil
				if resources ~= nil and (resources:GetCurrent("Health") or 0) > 0 then
					table.insert(models, model)
				end
			end
		end
	end
	local targets: { KRF.Actor } = {}
	for _, model in TechniqueReach.Find(attacker, technique, models) do
		local actor = KRF.ActorRegistry.GetActorByModel(model)
		if actor ~= nil then
			table.insert(targets, actor)
		end
	end
	return targets
end
return TechniqueTargets
