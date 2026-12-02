--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = ReplicatedStorage.Packages.KRF
local JestGlobals: any = require(ReplicatedStorage.DevPackages.JestGlobals)
local it: any = JestGlobals.it
local expect: any = JestGlobals.expect
local beforeEach: any = JestGlobals.beforeEach
local afterEach: any = JestGlobals.afterEach
local ActionTypes = require(KRF.server.Action.types)
local ActorTypes = require(KRF.server.Actor.types)
local TagTypes = require(KRF.server.Tags.types)
local ResourceTypes = require(KRF.server.Resource.types)
local GoodSignal: any = require(KRF.shared.Signal.GoodSignal)
local TestUtils = require(script.Parent.Parent.Utils.Action.ActionResourceTestUtils)

local originalConnect: any = GoodSignal.Connect
beforeEach(TestUtils.reset)

afterEach(function()
	GoodSignal.Connect = originalConnect
	TestUtils.cleanup()
end)

local function registerActor(): (ActorTypes.Actor, ActionTypes.InternalActionController, TagTypes.TagController)
	local actor: ActorTypes.Actor, actions: ActionTypes.ActionController = TestUtils.registerActor()

	return actor,
		actions :: ActionTypes.InternalActionController,
		actor:GetController("TagController") :: TagTypes.TagController
end

local function start(actions: ActionTypes.ActionController, id: string): number
	local result: ActionTypes.ActionRequestResult = actions:RequestAction(id)
	expect(result.accepted).toBe(true)
	assert(result.accepted, "Expected accepted Action")

	return result.sequenceId
end

it("interrupts all matching active instances only on the Actor receiving the Tag", function()
	TestUtils.initialize({
		{ id = "Channel", visibility = "ClientVisible", autoGrant = true, interruptingTags = { "Stunned", "Rooted" } },
		{ id = "Unaffected", visibility = "ServerOnly", autoGrant = true },
		{ id = "Empty", visibility = "ServerOnly", autoGrant = true, interruptingTags = {} },
	}, {}, {
		{ id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
		{ id = "Rooted", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
		{ id = "Other", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
	})

	local firstActor: ActorTypes.Actor, actions: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	local _secondActor: ActorTypes.Actor, otherActions: ActionTypes.InternalActionController = registerActor()
	local interrupted: { ActionTypes.ActionInterruptedEvent } = {}

	actions.OnActionInterrupted:Connect(function(event: ActionTypes.ActionInterruptedEvent)
		table.insert(interrupted, event)
	end)

	local first: number = start(actions, "Channel")
	local second: number = start(actions, "Channel")
	local ended: number = start(actions, "Channel")
	local unaffected: number = start(actions, "Unaffected")
	local empty: number = start(actions, "Empty")
	local other: number = start(otherActions, "Channel")
	expect(actions:EndAction(ended)).toBe(true)
	expect(tags:AddTag("Other")).toBe(true)
	expect(interrupted).toEqual({})
	expect(tags:AddTag("Stunned")).toBe(true)

	expect(interrupted).toEqual({
		{
			actor = firstActor,
			actionId = "Channel",
			sequenceId = first,
			reason = "ActionInterruptingTagPresent:Stunned",
		},
		{
			actor = firstActor,
			actionId = "Channel",
			sequenceId = second,
			reason = "ActionInterruptingTagPresent:Stunned",
		},
	})

	expect(actions:_getActiveReplicationState()).toEqual({
		{ actionId = "Unaffected", sequenceId = unaffected },
		{ actionId = "Empty", sequenceId = empty },
	})

	expect(otherActions:_getActiveReplicationState()).toEqual({ { actionId = "Channel", sequenceId = other } })
	local rooted: number = start(actions, "Channel")
	expect(tags:AddTag("Rooted")).toBe(true)
	expect(interrupted[3].sequenceId).toBe(rooted)
	expect(interrupted[3].reason).toBe("ActionInterruptingTagPresent:Rooted")
end)

it("allows activation under a pre-existing Tag and ignores refresh and ignored duplicates", function()
	TestUtils.initialize({
		{ id = "Channel", visibility = "ServerOnly", autoGrant = true, interruptingTags = { "Stunned", "Rooted" } },
		{
			id = "Blocked",
			visibility = "ServerOnly",
			autoGrant = true,
			blockedTags = { "Stunned" },
			interruptingTags = { "Stunned" },
		},
	}, {}, {
		{ id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Refresh" },
		{ id = "Rooted", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
	})

	local _actor: ActorTypes.Actor, actions: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	expect(tags:AddTag("Stunned")).toBe(true)
	expect(tags:AddTag("Rooted")).toBe(true)
	local sequence: number = start(actions, "Channel")
	expect(tags:AddTag("Stunned")).toBe(true)
	expect(tags:AddTag("Rooted")).toBe(true)
	expect(actions:_getActiveReplicationState()).toEqual({ { actionId = "Channel", sequenceId = sequence } })
	expect(actions:RequestAction("Blocked")).toEqual({ accepted = false, reason = "ActionBlockedTagPresent:Stunned" })
	expect(tags:RemoveTag("Stunned")).toBe(true)
	expect(tags:AddTag("Stunned")).toBe(true)
	expect(actions:_getActiveReplicationState()).toEqual({})
end)

it("uses explicit interruption with committed cleanup and replication before the terminal hook", function()
	local order: { string } = {}
	local decisions: number = 0

	TestUtils.initialize({
		{
			id = "Channel",
			visibility = "ClientVisible",
			autoGrant = true,
			interruptingTags = { "Stunned" },
			locks = { "Hands" },
			activeTags = { "Casting" },
			appliedTags = { "Bleeding" },
			costs = { Mana = 20 },
			canBeInterruptedBy = function(): boolean
				decisions += 1

				return false
			end,
			onStart = function()
				task.wait(30)
				table.insert(order, "resumed")
			end,
			onEnd = function()
				table.insert(order, "ended")
			end,
			onInterrupt = function(context: ActionTypes.ActionExecutionContext, reason: string)
				local tags: TagTypes.TagController =
					context.actor:GetController("TagController") :: TagTypes.TagController

				expect(context:IsActive()).toBe(false)
				expect(tags:HasTag("Casting")).toBe(false)
				expect(tags:HasTag("Bleeding")).toBe(true)
				expect(reason).toBe("ActionInterruptingTagPresent:Stunned")
				table.insert(order, "hook")
			end,
		},
		{ id = "Replacement", visibility = "ServerOnly", autoGrant = true, locks = { "Hands" } },
	}, {
		{ id = "Mana", visibility = "ServerOnly", autoAssign = true, initialValue = 100, max = { value = 100 } },
	}, {
		{ id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
		{ id = "Casting", visibility = "ClientVisible", duplicateBehavior = "Stack" },
		{ id = "Bleeding", visibility = "ServerOnly", duplicateBehavior = "Ignore" },
	})

	local actor: ActorTypes.Actor, actions: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	local batches: { { ActionTypes.ActionReplicationMutation } } = {}

	actions:_observeMutations(function(batch: { ActionTypes.ActionReplicationMutation })
		table.insert(batches, batch)

		if batch[1].kind == "Interrupted" then
			expect(actions:_getActiveReplicationState()).toEqual({})
			expect(tags:HasTag("Casting")).toBe(false)
			table.insert(order, "committed")
		end
	end)

	actions.OnActionInterrupted:Connect(function()
		table.insert(order, "signal")
	end)

	local sequence: number = start(actions, "Channel")
	expect(tags:AddTag("Stunned")).toBe(true)
	expect(order).toEqual({ "committed", "signal", "hook" })
	expect(batches[2]).toEqual({ { kind = "Interrupted", actionId = "Channel", sequenceId = sequence } })
	expect(decisions).toBe(0)
	expect(start(actions, "Replacement")).toBe(2)
	local resources = actor:GetController("ResourceController") :: ResourceTypes.ResourceController
	expect(resources:GetCurrent("Mana")).toBe(80)
end)

it("skips targets ended by an earlier hook and leaves reentrant new activations running", function()
	local actions: ActionTypes.InternalActionController? = nil
	local interrupted: { number } = {}
	local ended: { number } = {}

	TestUtils.initialize({
		{
			id = "Channel",
			visibility = "ServerOnly",
			autoGrant = true,
			interruptingTags = { "Stunned" },
			onInterrupt = function(context: ActionTypes.ActionExecutionContext)
				table.insert(interrupted, context.sequenceId)

				if context.sequenceId == 1 then
					expect((actions :: ActionTypes.InternalActionController):EndAction(2)).toBe(true)
					expect(start(actions :: ActionTypes.InternalActionController, "Channel")).toBe(3)
				end
			end,
			onEnd = function(context: ActionTypes.ActionExecutionContext)
				table.insert(ended, context.sequenceId)
			end,
		},
	}, {}, { { id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Refresh" } })

	local _actor: ActorTypes.Actor, registered: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	actions = registered
	start(registered, "Channel")
	start(registered, "Channel")
	expect(tags:AddTag("Stunned")).toBe(true)
	expect(interrupted).toEqual({ 1 })
	expect(ended).toEqual({ 2 })
	expect(registered:_getActiveReplicationState()).toEqual({ { actionId = "Channel", sequenceId = 3 } })
end)

it("preserves Started before Interrupted when an activation applies its own interrupting Tag", function()
	local starts: number = 0

	TestUtils.initialize({
		{
			id = "Channel",
			visibility = "ServerOnly",
			autoGrant = true,
			interruptingTags = { "Stunned" },
			activeTags = { "Stunned" },
			onStart = function()
				starts += 1
			end,
		},
	}, {}, { { id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Ignore" } })

	local _actor: ActorTypes.Actor, actions: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	local order: { string } = {}

	actions.OnActionStarted:Connect(function()
		table.insert(order, "Started")
	end)

	actions.OnActionInterrupted:Connect(function()
		table.insert(order, "Interrupted")
	end)

	expect(start(actions, "Channel")).toBe(1)
	expect(order).toEqual({ "Started", "Interrupted" })
	expect(starts).toBe(0)
	expect(tags:HasTag("Stunned")).toBe(false)
end)

it("disconnects its Tag subscription before reentrant teardown additions and tolerates repeated Destroy", function()
	local disconnections: number = 0

	TestUtils.initialize({
		{
			id = "Channel",
			visibility = "ServerOnly",
			autoGrant = true,
			interruptingTags = { "Stunned" },
			onInterrupt = function(context: ActionTypes.ActionExecutionContext)
				local tags: TagTypes.TagController =
					context.actor:GetController("TagController") :: TagTypes.TagController

				expect(tags:AddTag("Stunned")).toBe(true)
			end,
		},
	}, {}, { { id = "Stunned", visibility = "ServerOnly", duplicateBehavior = "Refresh" } })

	GoodSignal.Connect = function(self: any, callback: any): any
		local connection: any = originalConnect(self, callback)

		return {
			Disconnect = function()
				disconnections += 1
				connection:Disconnect()
			end,
		}
	end

	local _actor: ActorTypes.Actor, actions: ActionTypes.InternalActionController, tags: TagTypes.TagController =
		registerActor()

	GoodSignal.Connect = originalConnect
	start(actions, "Channel")
	local reasons: { string } = {}

	actions.OnActionInterrupted:Connect(function(event: ActionTypes.ActionInterruptedEvent)
		table.insert(reasons, event.reason)
	end)

	actions:Destroy()
	actions:Destroy()
	expect(disconnections).toBe(1)
	expect(reasons).toEqual({ "ActionControllerDestroyed" })
	expect(tags:AddTag("Stunned")).toBe(true)
	expect(reasons).toEqual({ "ActionControllerDestroyed" })
end)
