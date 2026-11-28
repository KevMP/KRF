--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local StatusEffects = require(script.Parent.Parent.utils.StatusEffects)
local definition: KRF.PresentationDefinition = {
	id = "Breakthrough",
	entry = { state = KRF.PresentationStates.Action.Active, id = "Breakthrough" },
	create = StatusEffects.Aura(Color3.fromRGB(255, 223, 113)),
}
return definition
