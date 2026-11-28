--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FrostWaveImpact",
	entry = { event = KRF.PresentationEvents.Hint.Received, id = "FrostWave.Impact" },
	predict = true,
	create = TechniqueEffects.Impact(Techniques.FrostWave),
}
return definition
