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
		ResolveCharacterOwner = function()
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
	expect((runtime.physical:Resolve(nil, true))).toBe(root)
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
		ResolveCharacterOwner = function()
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
		ResolveCharacterOwner = function()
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
		ResolveCharacterOwner = function()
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

it("runs server-owned NPC motion locally, routes client-owned motion, and drops work when the owner changes", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace
	root:SetNetworkOwner(nil)

	local player: Player? = nil
	local assignments: number = 0

	local actor: ActorTypes.Actor = {
		model = model,
		GetId = function()
			return "npc"
		end,
		GetController = function()
			return {
				_getActiveReplicationState = function()
					return { { actionId = "Dash", sequenceId = 7 } }
				end,
			}
		end,
	} :: any

	local runtime: Execution.Runtime = Execution.new(actor, {
		ResolveOwner = function()
			return player
		end,
		ResolveCharacterOwner = function()
			return nil
		end,
		Assign = function()
			assignments += 1
		end,
		IsReady = function()
			return true
		end,
		Observe = function()
			return function() end
		end,
	})

	expect((runtime:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 5))).toBe(true)
	local serverMotion = assert(runtime:Create("Velocity", { velocity = Vector3.xAxis, maxForce = 100 }))
	expect(#root:GetChildren()).toBe(2)
	expect(#runtime.intent:Snapshot().active).toBe(0)
	player = { UserId = 42 } :: any
	runtime.lastStep = 0
	runtime:Step()
	expect(#root:GetChildren()).toBe(0)
	expect((serverMotion:Update({ velocity = Vector3.zero }))).toBe(false)

	local before: Vector3 = root.AssemblyLinearVelocity
	expect((runtime:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 10))).toBe(true)
	local clientMotion = assert(runtime:Create("Velocity", { velocity = Vector3.xAxis * 10, maxForce = 100 }))
	expect(root.AssemblyLinearVelocity).toBe(before)
	expect(#root:GetChildren()).toBe(0)
	expect(root:GetAttribute("KRF_MotionActor")).toBe("npc")
	local state = runtime.intent:Snapshot()
	expect(state.ownerId).toBe(42)
	expect(#state.active).toBe(1)
	expect(#state.impulses).toBe(1)
	expect(state.impulses[1].prediction).toBeNil()

	local metadata: Types.MotionPredictionOptions =
		{ prediction = { actor = actor, actionId = "Dash", sequenceId = 7 } }

	local accepted, reason = runtime:ApplyImpulse(Vector3.zero, metadata)
	expect(accepted).toBe(false)
	expect(reason).toBe("MotionPredictionOriginInvalid")
	expect((runtime:Create("Velocity", { velocity = Vector3.zero, maxForce = 100 }, metadata))).toBeNil()

	player = { UserId = 43 } :: any
	runtime.lastStep = 0
	runtime:Step()
	local transferred = runtime.intent:Snapshot()
	expect(transferred.epoch).toBe(state.epoch + 1)
	expect(transferred.ownerId).toBe(43)
	expect(#transferred.active).toBe(0)
	expect(#transferred.impulses).toBe(0)
	expect((clientMotion:Update({ velocity = Vector3.zero }))).toBe(false)
	assert(runtime:Create("Velocity", { velocity = Vector3.xAxis, maxForce = 100 }))
	player = nil
	runtime.lastStep = 0
	runtime:Step()
	expect(runtime.intent:Snapshot().ownerId).toBe(0)
	expect(#runtime.intent:Snapshot().active).toBe(0)
	expect(root:GetAttribute("KRF_MotionActor")).toBeNil()
	expect(assignments).toBe(0)
	runtime:Destroy()
	model:Destroy()
end)
