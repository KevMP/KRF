--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local Types = require(ReplicatedStorage.Packages.KRF.shared.Movement.types)
local Reconciliation = require(ReplicatedStorage.Packages.KRF.client.Movement.utils.MovementReconciliation)

local function fixture(failures: { [string]: boolean }?)
	local faults: { [string]: boolean } = failures or {}
	local now: number = 10
	local impulses: number = 0
	local created: number = 0
	local released: number = 0
	local updated: number = 0
	local diagnostics: { string } = {}
	local ready: boolean = true

	local runtime = Reconciliation.new("actor", {
		Now = function()
			return now
		end,
		CanExecute = function()
			return ready
		end,
		ApplyImpulse = function(_impulse: Vector3): (boolean, string?, boolean)
			if faults.impulse then
				if faults.uncertain then
					impulses += 1
				end

				return false, "NativeImpulseUnavailable", faults.uncertain == true
			end

			impulses += 1

			return true, nil, true
		end,
		Create = function(_spec: Types.MotionSpec): (Types.MotionHandle<any>?, string?)
			if faults.create then
				return nil, "NativeConstraintUnavailable"
			end

			created += 1

			return table.freeze({
				Update = function(_self, _patch): (boolean, string?)
					updated += 1

					if faults.update then
						return false, "NativeUpdateUnavailable"
					end

					return true, nil
				end,
				Release = function(_self): ()
					released += 1
				end,
			}),
				nil
		end,
		Report = function(reason: string): ()
			table.insert(diagnostics, reason)
		end,
	})

	return {
		runtime = runtime,
		advance = function(seconds: number): ()
			now += seconds
			runtime:Step()
		end,
		readiness = function(value: boolean): ()
			ready = value
			runtime:Step()
		end,
		counts = function(): { number }
			return { impulses, created, released, updated }
		end,
		diagnostics = diagnostics,
	}
end

local function operation(id: number, kind: string?, actionId: string?, sequenceId: number?): Types.MotionOperation
	return {
		id = id,
		revision = 1,
		createdAt = 10,
		spec = if kind == "Force"
			then { kind = "Force", force = Vector3.yAxis }
			else { kind = "Impulse", impulse = Vector3.xAxis },
		prediction = if actionId
			then { actorId = "actor", actionId = actionId, sequenceId = sequenceId :: number }
			else nil,
	}
end

local function snapshot(
	revision: number,
	active: { Types.MotionOperation }?,
	impulses: { Types.MotionOperation }?
): Types.MotionProjection
	return {
		epoch = 1,
		revision = revision,
		ready = true,
		ownerId = 1,
		active = active or {},
		impulses = impulses or {},
	}
end

it("adopts a predicted impulse in either result/publication order and never repeats recovered identities", function()
	for _, resultFirst: boolean in { true, false } do
		local test = fixture()
		local runtime = test.runtime
		expect(runtime:Predict("request", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(true)

		if resultFirst then
			runtime:Outcome("request", "Accepted", 7)
		end

		runtime:Install(snapshot(1, {}, { operation(1, nil, "Dash", 7) }))
		expect(test.counts()[1]).toBe(1)

		if not resultFirst then
			runtime:Outcome("request", "Accepted", 7)
		end

		runtime:Install(snapshot(2, {}, { operation(1, nil, "Dash", 7) }))
		expect(test.counts()[1]).toBe(1)
		runtime:Destroy()
	end
end)

it(
	"retains an uncertain native impulse attempt without reporting prediction success or replaying matched authority",
	function()
		for _, resultFirst: boolean in { true, false } do
			local faults = { impulse = true, uncertain = true }
			local test = fixture(faults)
			expect(test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(false)
			test.runtime:Skip("dash")

			if resultFirst then
				test.runtime:Outcome("dash", "Accepted", 7)
			end

			faults.impulse = false
			test.runtime:Install(snapshot(1, {}, { operation(1, nil, "Dash", 7) }))

			if not resultFirst then
				test.runtime:Outcome("dash", "Accepted", 7)
			end

			expect(test.counts()[1]).toBe(1)
			expect(test.diagnostics).toContain("MovementPredictionImpulseUncertain")
			test.runtime:Destroy()
		end
	end
)

it("updates a matched sustained handle in place and releases only when authority retires it", function()
	local test = fixture()
	local runtime = test.runtime
	runtime:Predict("request", "Dash", { kind = "Force", force = Vector3.xAxis })
	runtime:Outcome("request", "Accepted", 7)
	runtime:Install(snapshot(1, { operation(1, "Force", "Dash", 7) }))
	expect(test.counts()).toEqual({ 0, 1, 0, 1 })
	runtime:Outcome("request", "Rejected", nil)
	expect(test.counts()[3]).toBe(0)
	runtime:Install(snapshot(2))
	expect(test.counts()[3]).toBe(1)
	runtime:Install(snapshot(1, { operation(1, "Force", "Dash", 7) }))
	expect(test.counts()[2]).toBe(1)
	runtime:Destroy()
end)

it("executes fresh unpredicted operations without a catalog and expires stale impulses", function()
	local test = fixture()
	test.runtime:Install(snapshot(1, {}, { operation(1), operation(2) }))
	expect(test.counts()[1]).toBe(2)
	test.advance(0.36)
	test.runtime:Install(snapshot(2, {}, { operation(1), operation(2), operation(3) }))
	expect(test.counts()[1]).toBe(2)
	test.runtime:Destroy()
end)

it("retires rejected and unsupported speculative holds without reversing an impulse", function()
	local test = fixture()
	test.runtime:Predict("hold", "Hold", { kind = "Force", force = Vector3.yAxis })
	test.runtime:Outcome("hold", "Rejected", nil)
	expect(test.counts()[3]).toBe(1)
	test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	test.runtime:Outcome("dash", "Unknown", nil)
	test.advance(2.1)
	expect(test.counts()[1]).toBe(1)
	test.runtime:Predict("hold2", "Hold", { kind = "Force", force = Vector3.yAxis })
	test.runtime:Outcome("hold2", "Accepted", 2)
	test.advance(2.1)
	expect(test.counts()[3]).toBe(2)
	test.runtime:Destroy()
end)

it("conservatively drops ambiguous impulses and takes over sustained intent after bounded correlation", function()
	local test = fixture()
	test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	test.runtime:Predict("hold", "Hold", { kind = "Force", force = Vector3.xAxis })
	test.runtime:Install(snapshot(1, { operation(2, "Force", "Hold", 9) }, { operation(1, nil, "Dash", 8) }))
	expect(test.counts()).toEqual({ 1, 1, 0, 0 })
	test.advance(1.1)
	expect(test.counts()).toEqual({ 1, 2, 1, 0 })
	expect(test.diagnostics).toContain("MovementCorrelationUnresolved")
	test.runtime:Destroy()
end)

it("suspends local actuators on readiness loss and recovers only current sustained intent", function()
	local test = fixture()
	test.runtime:Install(snapshot(1, { operation(1, "Force") }, { operation(2) }))
	test.readiness(false)
	expect(test.counts()[3]).toBe(1)
	test.advance(0.4)
	test.readiness(true)
	expect(test.counts()).toEqual({ 1, 2, 1, 0 })
	test.runtime:Destroy()
	expect(test.counts()[3]).toBe(2)
end)

it("does not cross-adopt rapid same-Action requests or a different origin Actor", function()
	local test = fixture()
	test.runtime:Predict("one", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	test.runtime:Predict("two", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	test.runtime:Outcome("two", "Accepted", 8)
	test.runtime:Outcome("one", "Accepted", 7)

	local victim = operation(3, nil, "Dash", 7)

	victim = {
		id = victim.id,
		revision = victim.revision,
		createdAt = victim.createdAt,
		spec = victim.spec,
		prediction = { actorId = "attacker", actionId = "Dash", sequenceId = 7 },
	}

	test.runtime:Install(snapshot(1, {}, { operation(1, nil, "Dash", 8), operation(2, nil, "Dash", 7), victim }))
	expect(test.counts()[1]).toBe(3)
	test.runtime:Destroy()
end)

it("retains fired impulse association after speculative expiry and never runs an expired producer", function()
	local test = fixture()
	test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	test.runtime:Outcome("dash", "Accepted", 7)
	test.advance(2.1)
	local late = operation(1, nil, "Dash", 7)
	late = { id = late.id, revision = late.revision, createdAt = 12.1, spec = late.spec, prediction = late.prediction }
	test.runtime:Install(snapshot(1, {}, { late }))
	expect(test.counts()[1]).toBe(1)
	expect(test.runtime:Admit("expired", "Hold")).toBe(true)
	test.advance(2.1)
	expect(test.runtime:Predict("expired", "Hold", { kind = "Force", force = Vector3.yAxis })).toBe(false)
	expect(test.counts()[2]).toBe(0)
	test.runtime:Destroy()
	expect(test.runtime:HasWork()).toBe(false)
end)

it("bounds tombstones without suppressing unrelated Actions and rejects duplicate prediction calls", function()
	local test = fixture()

	for index = 1, 32 do
		local key: string = tostring(index)
		expect(test.runtime:Predict(key, "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(true)
		test.runtime:Outcome(key, "Accepted", index)
	end

	expect(test.runtime:Predict("overflow", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(false)
	test.advance(2.1)
	expect(test.runtime:Predict("new", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(true)
	expect(test.runtime:Predict("new", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(false)
	local unrelated = operation(100, nil, "Lift", 1)

	unrelated =
		{ id = unrelated.id, revision = 1, createdAt = 12.1, spec = unrelated.spec, prediction = unrelated.prediction }

	test.runtime:Install(snapshot(1, {}, { unrelated }))
	expect(test.counts()[1]).toBe(34)
	test.runtime:Destroy()
end)

it("keeps in-place authoritative revisions and clears every influence across a newer ownership epoch", function()
	local test = fixture()
	local first = operation(1, "Force")
	test.runtime:Install(snapshot(1, { first }))

	local update: Types.MotionOperation =
		{ id = 1, revision = 2, createdAt = 10, spec = { kind = "Force", force = Vector3.zAxis } }

	test.runtime:Install(snapshot(2, { update }))
	test.runtime:Install(snapshot(3, { update }))
	expect(test.counts()).toEqual({ 0, 1, 0, 1 })
	test.runtime:Install({ epoch = 2, revision = 0, ownerId = 1, ready = true, active = {}, impulses = {} })
	expect(test.counts()[3]).toBe(1)
	test.runtime:Install(snapshot(4, { first }))
	expect(test.counts()[2]).toBe(1)
	test.runtime:Destroy()
	test.runtime:Destroy()
end)

it(
	"skips unapplied and invalid predictions, duplicate admissions and destroyed owners without claiming motion",
	function()
		local failures = { impulse = true, create = true }
		local test = fixture(failures)
		expect(test.runtime:Admit("dash", "Dash")).toBe(true)
		expect(test.runtime:Admit("dash", "Dash")).toBe(false)
		expect(test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.xAxis })).toBe(false)
		test.runtime:Skip("dash")
		test.runtime:Skip("absent")
		expect(test.runtime:Predict("force", "Hold", { kind = "Force", force = Vector3.xAxis })).toBe(false)
		test.runtime:Skip("force")
		expect(test.runtime:Predict("invalid", "Dash", { kind = "Impulse", impulse = false } :: any)).toBe(false)
		test.runtime:Skip("invalid")
		expect(test.counts()).toEqual({ 0, 0, 0, 0 })
		expect(test.runtime:HasWork()).toBe(false)
		test.runtime:Destroy()
		expect(test.runtime:Admit("late", "Dash")).toBe(false)
		test.runtime:Step()
		test.runtime:Install(snapshot(1))
	end
)

it("allows late definitive association after ambiguous sustained takeover without retiring authority", function()
	local test = fixture()
	test.runtime:Predict("hold", "Hold", { kind = "Force", force = Vector3.xAxis })
	test.runtime:Outcome("hold", "Unknown", nil)
	test.runtime:Install(snapshot(1, { operation(1, "Force", "Hold", 7) }))
	test.advance(0.5)
	expect(test.counts()[2]).toBe(1)
	test.advance(0.6)
	expect(test.counts()).toEqual({ 0, 2, 1, 0 })
	test.runtime:Outcome("hold", "Accepted", 7)
	test.advance(2)
	expect(test.counts()[3]).toBe(1)
	expect(test.diagnostics).never.toContain("MovementPredictionUnconfirmed:Accepted")
	test.runtime:Destroy()
end)

it("diagnoses a mismatched predicted impulse and keeps unmarked and different-kind authority independent", function()
	local test = fixture()
	test.runtime:Predict("dash", "Dash", { kind = "Impulse", impulse = Vector3.yAxis })
	test.runtime:Outcome("dash", "Accepted", 7)
	test.runtime:Install(snapshot(1, {}, { operation(1, nil, "Dash", 7), operation(2) }))
	expect(test.counts()[1]).toBe(2)
	expect(test.diagnostics).toContain("MovementImpulseDivergence")
	test.runtime:Predict("hold", "Hold", { kind = "Force", force = Vector3.yAxis })
	test.runtime:Outcome("hold", "Accepted", 8)
	test.runtime:Install(snapshot(2, {}, { operation(3, nil, "Hold", 8) }))
	expect(test.counts()).toEqual({ 3, 1, 1, 0 })
	test.runtime:Predict("burst", "Burst", { kind = "Impulse", impulse = Vector3.yAxis })
	test.runtime:Outcome("burst", "Accepted", 9)
	test.runtime:Install(snapshot(3, { operation(4, "Force", "Burst", 9) }))
	expect(test.counts()[2]).toBe(2)
	test.runtime:Destroy()
end)

it("recovers a failed authoritative update without repeatedly releasing the same failed influence", function()
	local failures = { update = false, create = false }
	local test = fixture(failures)
	test.runtime:Install(snapshot(1, { operation(1, "Force") }))
	failures.update = true
	failures.create = true

	local nextOperation: Types.MotionOperation =
		{ id = 1, revision = 2, createdAt = 10, spec = { kind = "Force", force = Vector3.zAxis } }

	test.runtime:Install(snapshot(2, { nextOperation }))
	expect(test.counts()).toEqual({ 0, 1, 1, 1 })
	test.runtime:Step()
	expect(test.counts()[3]).toBe(1)
	failures.create = false
	test.runtime:Step()
	expect(test.counts()[2]).toBe(2)
	test.runtime:Destroy()
end)

it("preserves conservative impulse fences after bounded unknown history eviction and prunes removed holds", function()
	local test = fixture()

	for index = 1, 32 do
		test.runtime:Predict(tostring(index), "Dash", { kind = "Impulse", impulse = Vector3.xAxis })
	end

	test.advance(2.1)
	test.runtime:Predict("next", "Other", { kind = "Impulse", impulse = Vector3.xAxis })

	local late: Types.MotionOperation = {
		id = 1,
		revision = 1,
		createdAt = 12.1,
		spec = { kind = "Impulse", impulse = Vector3.xAxis },
		prediction = { actorId = "actor", actionId = "Dash", sequenceId = 100 },
	}

	test.runtime:Install(snapshot(1, {}, { late }))
	expect(test.counts()[1]).toBe(33)
	expect(test.diagnostics).toContain("MovementCorrelationHistoryEvicted")
	test.runtime:Install(snapshot(2, { operation(2, "Force", "Dash", 101) }))
	test.runtime:Install(snapshot(3))
	test.runtime:Destroy()
end)

it("suspends speculative handles immediately and retires their work after expiry", function()
	local test = fixture()
	assert(test.runtime:Predict("request", "Dash", { kind = "Force", force = Vector3.xAxis }))
	test.readiness(false)
	expect(test.counts()[3]).toBe(1)
	test.runtime:Suspend()
	test.advance(3)
	expect(test.runtime:HasWork()).toBe(false)
	test.runtime:Destroy()
end)

it("clears speculative and authoritative handles when a newer association epoch arrives", function()
	local test = fixture()
	test.runtime:Install(snapshot(1, { operation(1, "Force") }, {}))
	assert(test.runtime:Predict("request", "Dash", { kind = "Force", force = Vector3.xAxis }))

	local replacement: Types.MotionProjection =
		{ epoch = 2, revision = 1, ownerId = 1, ready = true, active = {}, impulses = {} }

	test.runtime:Install(replacement)
	expect(test.counts()[3]).toBe(2)
	expect(test.runtime:HasWork()).toBe(false)
	test.runtime:Destroy()
end)

it("does not repeat unresolved sustained diagnostics on later simulation frames", function()
	local test = fixture()
	assert(test.runtime:Predict("request", "Dash", { kind = "Force", force = Vector3.xAxis }))
	test.runtime:Install(snapshot(1, { operation(1, "Force", "Dash", 7) }, {}))
	test.advance(1.1)
	local diagnostics = #test.diagnostics
	test.advance(0.1)
	expect(#test.diagnostics).toBe(diagnostics)
	expect(test.counts()[2]).toBe(2)
	test.runtime:Destroy()
end)
