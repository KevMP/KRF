--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local packages = ReplicatedStorage:WaitForChild("Packages")
local KRF = require(packages:WaitForChild("KRF"))
local ActionRequests = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ActionRequests"))
local ActionInputPolicies = require(script.Parent.ActionInputPolicies)
local ActionPredictionPolicies = require(script.Parent.ActionPredictionPolicies)
local AssetPreload = require(script.Parent.AssetPreload)
local Controls = require(script.Parent.Controls)
local Hud = require(script.Parent.Hud)
local HintPredictionPolicies = require(script.Parent.HintPredictionPolicies)
local Presentations = require(script.Parent.Presentations)

AssetPreload.Start()

local started: boolean, failure: KRF.ClientStartupFailure? = KRF.Client.Init({
	actionRequestSchemas = ActionRequests,
	actionInputPolicies = ActionInputPolicies,
	actionPredictionPolicies = ActionPredictionPolicies,
	presentations = Presentations,
	hintPredictionPolicies = HintPredictionPolicies,
})

if not started then
	local detail: string = if failure then `{failure.system}: {failure.reason}` else "unknown failure"

	error(`KRF client startup failed ({detail})`, 0)
end

Controls.Start()
Hud.Start()
