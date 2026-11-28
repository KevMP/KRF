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
		local resources = target:GetController("ResourceController") :: KRF.ResourceController
		local tags = target:GetController("TagController") :: KRF.TagController
		local previousHealth = resources:GetCurrent("Health") or 0
		resources:Drain("Health", technique.damage)
		if (resources:GetCurrent("Health") or 0) > 0 then
			tags:AddTag(technique.status)
		end

		for _, player: Player in Players:GetPlayers() do
			KRF.ServerHintRuntime.SendTo(player, technique.id .. ".Impact", target, {
				attackerId = context.actor:GetId(),
				sequenceId = context.sequenceId,
				Damage = previousHealth - (resources:GetCurrent("Health") or 0),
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
