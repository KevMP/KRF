--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local definition: KRF.TagDefinition = { id = "Attacking", visibility = "ClientVisible", duplicateBehavior = "Ignore" }
return definition
