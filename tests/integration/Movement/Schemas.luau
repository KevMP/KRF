--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local schemas: KRF.ActionRequestSchemas = { Dash = { start = KRF.Schema.Struct({ impulse = KRF.Schema.F32 }) } }

return schemas
