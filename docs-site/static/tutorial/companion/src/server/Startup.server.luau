--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local ActionRequests = require(ReplicatedStorage.Shared.ActionRequests)
local Actions = require(script.Parent.Actions)
local Controllers = require(script.Parent.Controllers)
local ReplicationDomains = require(script.Parent.ReplicationDomains)
local EnemyActors = require(script.Parent.EnemyActors)
local Hints = require(script.Parent.Hints)
local PlayerActors = require(script.Parent.PlayerActors)
local Properties = require(script.Parent.Properties)
local Resources = require(script.Parent.Resources)
local Tags = require(script.Parent.Tags)

local started: boolean, failure: KRF.ServerStartupFailure? = KRF.Server.Init({
	properties = Properties,
	controllers = Controllers,
	replicationDomains = ReplicationDomains,
	tags = Tags,
	resources = Resources,
	actions = Actions,
	hints = Hints,
	actionRequestSchemas = ActionRequests,
})

if not started then
	local detail: string = if failure then `{failure.system}: {failure.reason}` else "unknown failure"

	error(`KRF server startup failed ({detail})`, 0)
end

PlayerActors.Start()
EnemyActors.Start()
