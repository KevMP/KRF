--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local definition: KRF.PropertyDefinition = { id = "MoveSpeed", defaultBaseValue = 16, autoAssign = true }
return definition
