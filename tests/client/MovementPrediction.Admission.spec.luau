--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local ActionTypes = require(KRF.client.Action.types)
local ActorTypes = require(KRF.client.Actor.types)
local MovementTypes = require(KRF.client.Movement.types)
local PayloadCodec = require(KRF.shared.ActionRequest.utils.ActionPayloadCodec)
local Prediction = require(KRF.client.Movement.utils.MovementPrediction)
local Reconciliation = require(KRF.client.Movement.utils.MovementReconciliation)
local Utils = require(script.Parent.Utils.PresentationPredictionTestUtils)

local function fixture(producer: MovementTypes.MovementPredictionDefinition, allowed: boolean?)
	local actor: ActorTypes.ActorView = {
		GetId = function()
			return "actor"
		end,
	} :: any

	local observations = Utils.port()

	local port: any = table.clone(observations.port)

	port.Decode = function(payload)
		return PayloadCodec.Decode(payload.payload, payload.encoded)
	end

	port.Estimate = function(ctx)
		ctx.parameters.aim = 999

		return if allowed == false then "LikelyBlocked" else "LikelyAllowed"
	end

	local impulseCount: number = 0
	local releaseCount: number = 0
	local forceCount: number = 0
	local diagnostics: { string } = {}

	local runtime = Reconciliation.new("actor", {
		Now = function()
			return 10
		end,
		CanExecute = function()
			return true
		end,
		ApplyImpulse = function()
			impulseCount += 1

			return true, nil, true
		end,
		Create = function()
			forceCount += 1

			return {
				Update = function()
					return true, nil
				end,
				Release = function()
					releaseCount += 1
				end,
			},
				nil
		end,
		Report = function(reason)
			table.insert(diagnostics, reason)
		end,
	})

	local current: boolean = true

	local stop = Prediction.Install({ Charge = producer }, port :: ActionTypes.ActionPredictionCoordinator, {
		Acquire = function(candidate)
			return if current and candidate == actor then runtime else nil
		end,
		Find = function(candidate)
			return if candidate == actor then runtime else nil
		end,
		IsCurrent = function(candidate, owner)
			return current and candidate == actor and owner == runtime
		end,
		Wake = function() end,
		Report = function(reason)
			table.insert(diagnostics, reason)
		end,
	})

	return {
		actor = actor,
		port = observations,
		runtime = runtime,
		counts = function()
			return { impulseCount, forceCount, releaseCount }
		end,
		retire = function()
			current = false
		end,
		stop = function()
			stop()
			runtime:Destroy()
		end,
		diagnostics = diagnostics,
	}
end

it("uses the original exact payload for direct and routed producers and retires a rejected constraint", function()
	for _, origin: "Direct" | "Input" in { "Direct", "Input" } do
		local parameters: number? = nil

		local test = fixture({
			predict = function(ctx)
				parameters = ctx.parameters.aim

				return { kind = "Force", force = Vector3.xAxis }
			end,
		})

		local start = Utils.admit(test.port, test.actor, "Charge", { aim = 7 }, { origin = origin })
		task.wait()
		expect(parameters).toBe(7)
		expect(test.counts()).toEqual({ 0, 1, 0 })
		Utils.outcome(test.port, test.actor, "Charge", start, "Rejected", nil, "Denied")
		expect(test.counts()).toEqual({ 0, 1, 1 })
		test.stop()
	end
end)

it("skips blocked, retired, absent and failed producers without suppressing a fresh authoritative impulse", function()
	local producers: { any } = {
		function()
			return nil
		end,
		function()
			error("ProducerFault")
		end,
		function()
			coroutine.yield()
		end,
		function()
			return { kind = "Impulse", impulse = false }
		end,
		function()
			local deadline = os.clock() + 0.007

			local now: number = os.clock()

			repeat
				now = os.clock()
			until now >= deadline

			return { kind = "Impulse", impulse = Vector3.xAxis }
		end,
	}

	for _, producer in producers do
		local test = fixture({ predict = producer })
		Utils.admit(test.port, test.actor, "Charge", { aim = 1 })
		task.wait()
		expect(test.counts()[1]).toBe(0)

		test.runtime:Install({
			epoch = 1,
			revision = 1,
			ownerId = 42,
			ready = true,
			active = {},
			impulses = {
				{
					id = 1,
					revision = 1,
					createdAt = 10,
					spec = { kind = "Impulse", impulse = Vector3.xAxis },
					prediction = { actorId = "actor", actionId = "Charge", sequenceId = 1 },
				},
			},
		})

		expect(test.counts()[1]).toBe(1)
		test.stop()
	end

	local blocked = fixture({
		predict = function()
			error("Blocked producer must not run")
		end,
	}, false)

	Utils.admit(blocked.port, blocked.actor, "Charge", { aim = 1 })
	task.wait()
	expect(blocked.counts()[1]).toBe(0)
	blocked.stop()

	local retired = fixture({
		predict = function()
			error("Retired producer must not run")
		end,
	})

	Utils.admit(retired.port, retired.actor, "Charge", { aim = 1 })
	retired.retire()
	task.wait()
	expect(retired.counts()[1]).toBe(0)
	retired.stop()
end)

it("drops invalid payload reservations and keeps unrelated admissions out of movement", function()
	local test = fixture({
		predict = function()
			error("Invalid payload must not reach producer")
		end,
	})

	Utils.admit(test.port, test.actor, "Dash")
	Utils.admit(test.port, test.actor, "Charge", { aim = 1 }, { encoded = "invalid" })
	task.wait()
	expect(test.diagnostics).toContain("MovementPredictionPayloadInvalid")
	expect(test.counts()[1]).toBe(0)
	test.stop()
end)

it("disconnects an already-installed fact observer if payload subscription fails", function()
	local observations = Utils.port()

	local core: any = table.clone(observations.port)

	core.ObserveStartPayloads = function()
		error("PayloadObserverInstallationFailure")
	end

	local success = pcall(Prediction.Install, {}, core, {} :: any)
	expect(success).toBe(false)
	expect(next(observations.observers)).toBeNil()
end)
