--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local StatusEffects = require(script.Parent.Parent.utils.StatusEffects)
local definition: KRF.PresentationDefinition = {
	id = "Meditating",
	entry = { state = KRF.PresentationStates.Tag.Active, id = "Meditating" },
	create = StatusEffects.Aura(Color3.fromRGB(139, 245, 190)),
}
return definition
