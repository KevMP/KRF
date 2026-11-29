--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local requireDescendants = require(ReplicatedStorage.Shared.RequireDescendants)

local presentations: { KRF.PresentationDefinition } = requireDescendants(script)

return presentations
