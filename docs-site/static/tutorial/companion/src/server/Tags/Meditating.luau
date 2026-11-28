--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local definition: KRF.TagDefinition = {
	id = "Meditating",
	visibility = "ClientVisible",
	duplicateBehavior = "Ignore",
	properties = { QiRegen = { add = 10 } },
}
return definition
