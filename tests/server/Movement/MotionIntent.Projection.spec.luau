--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local ActorTypes = require(ReplicatedStorage.Packages.KRF.server.Actor.types)
local Types = require(ReplicatedStorage.Packages.KRF.server.Movement.types)
local Projection = require(ReplicatedStorage.Packages.KRF.shared.Movement.utils.MotionProjection)
local Intent = require(ReplicatedStorage.Packages.KRF.server.Movement.utils.MotionIntent)

local function fixture()
	local now: number = 10
	local owner: number = 1

	local actor: ActorTypes.Actor = {
		GetId = function()
			return "actor"
		end,
	} :: any

	local runtime = Intent.new(actor :: any, {
		Now = function()
			return now
		end,
		OwnerId = function()
			return owner
		end,
		Ready = function()
			return true
		end,
		ValidateActivation = function(actionId: string, sequenceId: number): boolean
			return actionId == "Dash" and sequenceId == 7
		end,
	})

	return {
		runtime = runtime,
		actor = actor,
		advance = function(seconds: number): ()
			now += seconds
		end,
		owner = function(value: number): ()
			owner = value
			runtime:Refresh()
		end,
	}
end

it("commits bounded recoverable intent with independent update and state-based retirement", function()
	local test = fixture()
	local runtime = test.runtime
	local first = assert(runtime:Create("Force", { force = Vector3.xAxis }))
	local second = assert(runtime:Create("Force", { force = Vector3.yAxis }))
	local before = runtime:Snapshot()
	expect(#before.active).toBe(2)
	expect(first:Update({ force = Vector3.zAxis })).toBe(true)
	expect(before.active[1].spec.force).toBe(Vector3.xAxis)
	first:Release()
	first:Release()
	expect(#runtime:Snapshot().active).toBe(1)
	local updated, reason = first:Update({ force = Vector3.zero })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionReleased")
	second:Release()
	expect(#runtime:Snapshot().active).toBe(0)
	runtime:Destroy()
end)

it("enforces the update budget while retaining release and recovers the next time window", function()
	local test = fixture()
	local handle = assert(test.runtime:Create("Force", { force = Vector3.yAxis }))

	for _ = 1, 119 do
		assert(test.runtime:ApplyImpulse(Vector3.zero))
	end

	local applied, reason = test.runtime:ApplyImpulse(Vector3.zero)
	expect(applied).toBe(false)
	expect(reason).toBe("MotionRateExceeded")
	local updated, updateReason = handle:Update({ force = Vector3.xAxis })
	expect(updated).toBe(false)
	expect(updateReason).toBe("MotionRateExceeded")
	local exhausted, exhaustedReason = test.runtime:Create("Force", { force = Vector3.yAxis })
	expect(exhausted).toBeNil()
	expect(exhaustedReason).toBe("MotionRateExceeded")
	handle:Release()
	expect(#test.runtime:Snapshot().active).toBe(0)
	test.advance(1.1)
	expect((test.runtime:ApplyImpulse(Vector3.zero))).toBe(true)
	test.runtime:Destroy()
end)

it("retains a bounded marker fence and rejects exhausted identities and reentrant owner changes", function()
	local test = fixture()

	test.runtime.source.ValidateActivation = function()
		return true
	end

	for sequenceId = 1, 33 do
		assert(
			test.runtime:ApplyImpulse(
				Vector3.zero,
				{ prediction = { actor = test.actor, actionId = "Dash", sequenceId = sequenceId } }
			)
		)
	end

	local duplicate, duplicateReason = test.runtime:ApplyImpulse(
		Vector3.zero,
		{ prediction = { actor = test.actor, actionId = "Dash", sequenceId = 1 } }
	)

	expect(duplicate).toBe(false)
	expect(duplicateReason).toBe("MotionPredictionAlreadyMarked")
	local handle = assert(test.runtime:Create("Force", { force = Vector3.yAxis }, {}))

	test.runtime.source.OwnerId = function()
		return 43
	end

	local updated, reason = handle:Update({ force = Vector3.zero })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionReleased")
	test.runtime.nextId = 4294967295
	expect((test.runtime:Create("Force", { force = Vector3.yAxis }))).toBeNil()
	local exhausted, exhaustedReason = test.runtime:ApplyImpulse(Vector3.zero)
	expect(exhausted).toBe(false)
	expect(exhaustedReason).toBe("MotionIdentityExhausted")
	test.runtime:Destroy()
	test.runtime:Destroy()
end)

it("does not invoke an observer disconnected during an earlier commit observer", function()
	local test = fixture()
	local stop: () -> () = function() end

	test.runtime:Observe(function()
		stop()
	end)

	stop = test.runtime:Observe(function()
		error("Disconnected observer ran")
	end)

	expect((test.runtime:ApplyImpulse(Vector3.zero))).toBe(true)
	test.runtime:Destroy()
end)

it("rejects invalid metadata and invalid updates without consuming association or state", function()
	local test = fixture()

	for _, value: any in
		{
			false,
			{ extra = true },
			{ prediction = false },
			{ prediction = {} },
			{ prediction = { actor = test.actor, actionId = "Dash", sequenceId = 0 } },
			{ prediction = { actor = test.actor, actionId = "Other", sequenceId = 7 } },
			{ prediction = { actor = test.actor, actionId = "Dash", sequenceId = 7, extra = 1 } },
		}
	do
		local success, reason = test.runtime:ApplyImpulse(Vector3.zero, value)
		expect(success).toBe(false)
		expect(reason).toBe("MotionPredictionOriginInvalid")
	end

	local handle = assert(test.runtime:Create("Velocity", { velocity = Vector3.xAxis, maxForce = 100 }))
	local revision: number = test.runtime:Snapshot().revision
	expect((handle:Update({ maxForce = -1 }))).toBe(false)
	expect(test.runtime:Snapshot().revision).toBe(revision)
	expect((test.runtime:Create("Force", { force = false }))).toBeNil()
	test.runtime:Destroy()
end)

it("does not install intent when readiness checking synchronously destroys its owner", function()
	local test = fixture()

	test.runtime.source.Ready = function(): boolean
		test.runtime:Destroy()

		return true
	end

	local handle, reason = test.runtime:Create("Force", { force = Vector3.yAxis })
	expect(handle).toBeNil()
	expect(reason).toBe("MovementControllerDestroyed")
	expect(#test.runtime:Snapshot().active).toBe(0)
end)

it("publishes terminal cleanup with schema-valid revision headroom and never wraps an ownership epoch", function()
	local test = fixture()
	local handle = assert(test.runtime:Create("Force", { force = Vector3.yAxis }))

	test.runtime.revision = 9007199254740990
	handle:Release()
	expect(test.runtime:Snapshot().revision).toBe(9007199254740991)
	expect(Projection.Decode(Projection.Encode(test.runtime:Snapshot()))).never.toBeNil()
	expect(test.runtime:Snapshot().ready).toBe(false)
	expect(#test.runtime:Snapshot().active).toBe(0)
	local retired, reason = test.runtime:ApplyImpulse(Vector3.zero)
	expect(retired).toBe(false)
	expect(reason).toBe("MotionIdentityExhausted")

	local epoch = fixture()
	epoch.runtime.epoch = 4294967295
	epoch.owner(2)
	expect(epoch.runtime:Snapshot().epoch).toBe(4294967295)
	expect(epoch.runtime:Snapshot().ready).toBe(false)
	epoch.runtime:Destroy()
end)

it("bounds retained impulses and rejects invalid intent without mutating the projection", function()
	local test = fixture()
	local runtime = test.runtime

	for _ = 1, 40 do
		expect(runtime:ApplyImpulse(Vector3.xAxis)).toBe(true)
	end

	expect(#runtime:Snapshot().impulses).toBe(32)
	local before = runtime:Snapshot().revision
	local success, reason = runtime:ApplyImpulse(Vector3.new(math.huge, 0, 0))
	expect(success).toBe(false)
	expect(reason).toBe("MotionVectorInvalid")
	expect(runtime:Snapshot().revision).toBe(before)
	test.advance(0.36)
	expect(#runtime:Snapshot().impulses).toBe(0)

	for _ = 1, 16 do
		assert(runtime:Create("Force", { force = Vector3.yAxis }))
	end

	local excess, excessReason = runtime:Create("Force", { force = Vector3.yAxis })
	expect(excess).toBeNil()
	expect(excessReason).toBe("MotionCapacityExceeded")
	runtime:Destroy()
end)

it("rejects duplicate and foreign activation markers before committing intent even after release", function()
	local test = fixture()
	local runtime = test.runtime

	local marker: Types.MotionPredictionOptions =
		{ prediction = { actor = test.actor, actionId = "Dash", sequenceId = 7 } }

	local handle = assert(runtime:Create("Force", { force = Vector3.yAxis }, marker))
	handle:Release()
	local success, reason = runtime:ApplyImpulse(Vector3.xAxis, marker)
	expect(success).toBe(false)
	expect(reason).toBe("MotionPredictionAlreadyMarked")

	local foreign, foreignReason =
		runtime:ApplyImpulse(Vector3.xAxis, { prediction = { actor = {} :: any, actionId = "Dash", sequenceId = 7 } })

	expect(foreign).toBe(false)
	expect(foreignReason).toBe("MotionPredictionOriginInvalid")
	expect(#runtime:Snapshot().impulses).toBe(0)
	runtime:Destroy()
end)

it("invalidates old handles and operation identities when the Character owner association changes", function()
	local test = fixture()
	local handle = assert(test.runtime:Create("Force", { force = Vector3.yAxis }))
	local oldEpoch: number = test.runtime:Snapshot().epoch
	test.owner(2)
	expect(test.runtime:Snapshot().epoch).toBe(oldEpoch + 1)
	expect(#test.runtime:Snapshot().active).toBe(0)
	expect((handle:Update({ force = Vector3.zero }))).toBe(false)
	test.runtime:Destroy()
	expect((test.runtime:ApplyImpulse(Vector3.zero))).toBe(false)
end)

it("retains committed authority through a synchronous publication fault and never reports remote execution", function()
	local test = fixture()

	local disconnect = test.runtime:Observe(function()
		error("capture failed")
	end)

	local handle = assert(test.runtime:Create("Force", { force = Vector3.yAxis }))
	expect(#test.runtime:Snapshot().active).toBe(1)
	handle:Release()
	expect(#test.runtime:Snapshot().active).toBe(0)
	disconnect()
	test.runtime:Destroy()
end)
