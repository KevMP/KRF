--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FlamePalm.Damage",
	entry = { event = KRF.PresentationEvents.Hint.Received, id = "FlamePalm.Impact" },
	create = TechniqueEffects.Damage(Techniques.FlamePalm),
}
return definition
