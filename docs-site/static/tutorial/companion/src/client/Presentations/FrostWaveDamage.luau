--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FrostWave.Damage",
	entry = { event = KRF.PresentationEvents.Hint.Received, id = "FrostWave.Impact" },
	create = TechniqueEffects.Damage(Techniques.FrostWave),
}
return definition
