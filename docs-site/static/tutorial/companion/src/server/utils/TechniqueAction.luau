--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueTargets = require(script.Parent.TechniqueTargets)

local TechniqueAction = {}

local function strike(context: KRF.ActionExecutionContext, technique: Techniques.Technique): ()
	local model: Model? = context.actor.model
	if model == nil then
		return
	end

	for _, target: KRF.Actor in TechniqueTargets.Find(model, technique) do
		local targetModel = target.model
		local humanoid = if targetModel ~= nil then targetModel:FindFirstChildOfClass("Humanoid") else nil
		if humanoid == nil or humanoid.Health <= 0 then
			continue
		end
		local tags = target:GetController("TagController") :: KRF.TagController
		local previousHealth = humanoid.Health
		humanoid:TakeDamage(technique.damage)
		local damage = previousHealth - humanoid.Health
		if damage <= 0 then
			continue
		end
		if humanoid.Health > 0 then
			tags:AddTag(technique.status)
		end

		for _, player: Player in Players:GetPlayers() do
			KRF.ServerHintRuntime.SendTo(player, technique.id .. ".Impact", target, {
				attackerId = context.actor:GetId(),
				sequenceId = context.sequenceId,
				Damage = damage,
			})
		end
	end
end

function TechniqueAction.Define(technique: Techniques.Technique): KRF.ActionDefinition
	local elapsed = 0
	local landed = false

	return {
		id = technique.id,
		visibility = "ClientVisible",
		autoGrant = true,
		blockedTags = { technique.id .. "Cooldown" },
		appliedTags = { technique.id .. "Cooldown" },
		activeTags = { "Attacking" },
		costs = { Qi = technique.cost },
		locks = { "Stance" },
		onUpdate = function(context: KRF.ActionExecutionContext, deltaTime: number): ()
			elapsed += deltaTime
			if not landed and elapsed >= technique.windup then
				landed = true
				strike(context, technique)
			end
			if elapsed >= technique.windup + technique.recovery then
				context:End()
			end
		end,
	}
end

return TechniqueAction
