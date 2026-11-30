--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local ActorTypes = require(KRF.server.Actor.types)
local Types = require(KRF.server.Movement.types)
local Execution = require(KRF.server.Movement.utils.MovementExecution)

it("authors player intent without server actuators, binds the root and invalidates handles on reassociation", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local player: Player? = { UserId = 42 } :: any
	local usable: boolean = true

	local actor: ActorTypes.Actor = {
		model = model,
		GetId = function()
			return "actor"
		end,
		GetController = function()
			return {
				_getActiveReplicationState = function()
					return { { actionId = "Dash", sequenceId = 7 } }
				end,
			}
		end,
	} :: any

	local association: ((Model) -> ())? = nil

	local runtime = Execution.new(actor, {
		ResolveOwner = function()
			return player
		end,
		Assign = function() end,
		Observe = function(callback)
			association = callback

			return function()
				association = nil
			end
		end,
		IsReady = function()
			return usable
		end,
	})

	local marker: Types.MotionPredictionOptions = { prediction = { actor = actor, actionId = "Dash", sequenceId = 7 } }
	expect((runtime:ApplyImpulse(Vector3.xAxis, marker))).toBe(true)
	local force = assert(runtime:Create("Force", { force = Vector3.yAxis }))
	runtime:Step()
	usable = false
	runtime:Step()
	expect(runtime.intent:Snapshot().ready).toBe(true)
	task.wait(0.06)
	runtime:Step()
	expect(runtime.intent:Snapshot().ready).toBe(false)
	usable = true
	expect(#root:GetChildren()).toBe(0)
	expect(runtime.physical.root).toBe(root)
	expect(#runtime:GetActiveMotions()).toBe(1)

	local replacement: Part = Instance.new("Part")
	replacement.Parent = model
	model.PrimaryPart = replacement
	expect((runtime.physical:Resolve())).toBe(root)
	usable = false
	runtime.intent:Refresh()
	expect(runtime.intent:Snapshot().ready).toBe(false)
	usable = true
	runtime.intent:Refresh()
	expect(runtime.intent:Snapshot().ready).toBe(true)
	local oldEpoch: number = runtime.intent:Snapshot().epoch
	player = { UserId = 43 } :: any
	local changed = assert(association, "Ownership association observer must be installed")
	local unrelated: Model = Instance.new("Model")
	changed(unrelated)
	unrelated:Destroy()
	changed(model)
	expect(runtime.intent:Snapshot().epoch).toBe(oldEpoch + 1)
	expect((force:Update({ force = Vector3.zero }))).toBe(false)
	runtime:Destroy()
	runtime:Destroy()
	changed(model)
	runtime:Step()
	expect(runtime.intent:Snapshot().ready).toBe(false)
	expect(root:GetAttribute("KRF_MotionActor")).toBeNil()
	expect((runtime:ApplyImpulse(Vector3.zero))).toBe(false)
	expect((runtime:Create("Force", { force = Vector3.zero }))).toBeNil()
	model:Destroy()
end)

it("installs the validated player root before reentrant publication and leaves failed selection open", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local replacement: Part = Instance.new("Part")
	replacement.Parent = model

	local player: Player = { UserId = 42 } :: any

	local actor: ActorTypes.Actor = {
		model = model,
		GetId = function()
			return "actor"
		end,
		GetController = function()
			return nil
		end,
	} :: any

	local runtime = Execution.new(actor, {
		ResolveOwner = function()
			return player
		end,
		Assign = function() end,
		Observe = function()
			return function() end
		end,
		IsReady = function()
			return true
		end,
	})

	expect((runtime:Create("Force", { force = false }))).toBeNil()
	expect(runtime.physical.root).toBeNil()
	model.PrimaryPart = replacement
	expect(replacement:GetAttribute("KRF_MotionActor")).toBe("actor")
	model.PrimaryPart = root

	runtime.intent:Observe(function()
		model.PrimaryPart = replacement
	end)

	local handle = assert(runtime:Create("Force", { force = Vector3.yAxis }))
	expect(runtime.physical.root).toBe(root)
	expect(root:GetAttribute("KRF_MotionActor")).toBe("actor")
	expect(replacement:GetAttribute("KRF_MotionActor")).toBeNil()
	handle:Release()
	task.wait(0.06)
	runtime:Step()
	expect(runtime.step).toBeNil()
	runtime:Destroy()
	model:Destroy()
end)

it("recovers idle anchored readiness, rejects unavailable roots, and rejects malformed NPC metadata safely", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Anchored = true
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local player: Player? = { UserId = 42 } :: any

	local actor: ActorTypes.Actor = {
		model = model,
		GetId = function()
			return "actor"
		end,
		GetController = function()
			return nil
		end,
	} :: any

	local runtime = Execution.new(actor, {
		ResolveOwner = function()
			return player
		end,
		Assign = function() end,
		Observe = function()
			return function() end
		end,
		IsReady = function()
			return true
		end,
	})

	expect(runtime.intent:Snapshot().ready).toBe(false)
	local handle, reason = runtime:Create("Force", { force = Vector3.yAxis })
	expect(handle).toBeNil()
	expect(reason).toBe("MotionAssemblyUnusable")
	root.Anchored = false
	task.wait()
	expect(runtime.intent:Snapshot().ready).toBe(true)

	expect((runtime:ApplyImpulse(Vector3.zero, { prediction = { actor = actor, actionId = "Dash", sequenceId = 1 } }))).toBe(
		false
	)

	player = nil
	runtime.intent:Refresh()
	local rejected, failure = runtime:ApplyImpulse(Vector3.zero, true :: any)
	expect(rejected).toBe(false)
	expect(failure).toBe("MotionPredictionOriginInvalid")
	expect((runtime:Create("Force", { force = Vector3.zero }, true :: any))).toBeNil()
	root:Destroy()
	expect((runtime:ApplyImpulse(Vector3.zero))).toBe(false)
	runtime:Destroy()
	model:Destroy()
end)

it("disconnects readiness polling when association identity is exhausted", function()
	local model = Instance.new("Model")

	local root = Instance.new("Part")
	root.Anchored = true
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local ownerId = 42

	local actor: ActorTypes.Actor = {
		model = model,
		GetId = function()
			return "actor"
		end,
		GetController = function()
			return {
				_getActiveReplicationState = function()
					return { { actionId = "Dash", sequenceId = 8 } }
				end,
			}
		end,
	} :: any

	local runtime = Execution.new(actor, {
		ResolveOwner = function()
			return { UserId = ownerId } :: any
		end,
		Assign = function() end,
		IsReady = function()
			return false
		end,
		Observe = function()
			return function() end
		end,
	})

	expect((runtime:ApplyImpulse(Vector3.xAxis))).toBe(false)
	root.Anchored = false

	local handle, reason = runtime:Create(
		"Force",
		{ force = Vector3.xAxis },
		{ prediction = { actor = actor, actionId = "Dash", sequenceId = 7 } }
	)

	expect(handle).toBeNil()
	expect(reason).toBe("MotionPredictionOriginInvalid")
	runtime.intent.epoch = 4294967295
	ownerId = 43
	runtime.lastStep = 0
	runtime:Step()
	expect(runtime.intent:Snapshot().ready).toBe(false)
	expect(runtime.step).toBeNil()
	expect(runtime.intent.retirementReason).toBe("MotionIdentityExhausted")
	runtime.lastStep = 0
	runtime:Step()
	expect(runtime.step).toBeNil()
	runtime:Destroy()
	model:Destroy()
end)
