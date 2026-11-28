--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StatusEffects = require(script.Parent.Parent.utils.StatusEffects)
local definition: KRF.PresentationDefinition = {
	id = "Burning",
	entry = { state = KRF.PresentationStates.Tag.Active, id = "Burning" },
	create = StatusEffects.Aura(Techniques.FlamePalm.color),
}
return definition
