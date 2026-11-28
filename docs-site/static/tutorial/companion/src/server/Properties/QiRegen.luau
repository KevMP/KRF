--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local definition: KRF.PropertyDefinition = { id = "QiRegen", defaultBaseValue = 1, autoAssign = true }
return definition
