--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local ActorTypes = require(KRF.client.Actor.types)
local RequestTypes = require(KRF.client.ActionRequest.types)
local ActionState = require(KRF.client.Action.utils.ClientActionRuntimeState)
local Coordinator = require(KRF.client.Action.utils.ActionPredictionCoordinator)
local Utils = require(script.Parent.Utils.PresentationPredictionTestUtils)

it("evaluates eligibility once for two consumers while each decodes the original wire parameters", function()
	local original = ActionState.GetObservations()
	local port = Utils.port()
	ActionState.InstallObservations({ Observe = port.port.ObserveActionRequest } :: any)

	local actor: ActorTypes.ActorView = {
		GetId = function()
			return "actor"
		end,
	} :: any

	local calls: number = 0

	local policies = Utils.policies({
		Fireball = {
			canPredictStart = function(ctx)
				calls += 1
				ctx.parameters.aim = 999

				return true
			end,
		},
	})

	local requests: RequestTypes.ClientActionRequestRuntime = {
		ObserveStartPayloads = function(_self, observer)
			return port.port.ObserveStartPayloads(observer)
		end,
	} :: any

	local core = Coordinator.new(policies, requests, nil)
	local received: number = 0

	for _ = 1, 2 do
		core.ObserveActionRequest(function(fact)
			expect(fact.actor).toBe(actor)
		end)

		core.ObserveStartPayloads(function(payload)
			local decoded, parameters = core.Decode(payload)
			expect(decoded).toBe(true)
			expect(parameters.aim).toBe(7)

			local estimate = core.Estimate({
				actor = actor,
				actionId = "Fireball",
				originalStartKey = payload.admission.originalStartKey,
				parameters = parameters,
			})

			expect(estimate).toBe("LikelyAllowed")
			received += 1
		end)
	end

	Utils.admit(port, actor, "Fireball", { aim = 7 }, { origin = "Direct" })
	Utils.admit(port, actor, "Fireball", { aim = 7 }, { origin = "Input" })
	expect(calls).toBe(2)
	expect(received).toBe(4)

	local missing, reason =
		core.Estimate({ actor = actor, actionId = "Fireball", originalStartKey = "absent", parameters = {} })

	expect(missing).toBe("Unknown")
	expect(reason).toBe("PredictionAdmissionMissing")
	core.Destroy()
	ActionState.InstallObservations(original)
end)

it("bounds admission history and disconnects consumers without retaining callbacks", function()
	local original = ActionState.GetObservations()
	local port = Utils.port()
	ActionState.InstallObservations({ Observe = port.port.ObserveActionRequest } :: any)
	local actor: ActorTypes.ActorView = {} :: any

	local requests: RequestTypes.ClientActionRequestRuntime = {
		ObserveStartPayloads = function(_self, observer)
			return port.port.ObserveStartPayloads(observer)
		end,
	} :: any

	local core = Coordinator.new(Utils.policies({ Dash = {} }), requests, nil)
	local count: number = 0

	local stop = core.ObserveActionRequest(function()
		count += 1
	end)

	local first = Utils.admit(port, actor, "Dash")
	stop()

	for _ = 1, 64 do
		Utils.admit(port, actor, "Dash")
	end

	expect(count).toBe(1)
	expect((core.Estimate({ actor = actor, actionId = "Dash", originalStartKey = first.key }))).toBe("Unknown")
	core.Destroy()
	expect(next(port.observers)).toBeNil()
	expect(next(port.payloads)).toBeNil()
	ActionState.InstallObservations(original)
end)

it("does not call subscribers disconnected during the same fact or payload dispatch", function()
	local original = ActionState.GetObservations()
	local port = Utils.port()
	ActionState.InstallObservations({ Observe = port.port.ObserveActionRequest } :: any)
	local actor: ActorTypes.ActorView = {} :: any

	local requests: RequestTypes.ClientActionRequestRuntime = {
		ObserveStartPayloads = function(_self, observer)
			return port.port.ObserveStartPayloads(observer)
		end,
	} :: any

	local core = Coordinator.new(Utils.policies({ Dash = {} }), requests, nil)
	local stopFact: () -> () = function() end
	local stopPayload: () -> () = function() end

	core.ObserveActionRequest(function()
		stopFact()
	end)

	core.ObserveStartPayloads(function()
		stopPayload()
	end)

	stopFact = core.ObserveActionRequest(function()
		error("Disconnected fact observer ran")
	end)

	stopPayload = core.ObserveStartPayloads(function()
		error("Disconnected payload observer ran")
	end)

	local start = Utils.admit(port, actor, "Dash")
	Utils.outcome(port, actor, "Dash", start, "Unknown")
	core.Destroy()
	ActionState.InstallObservations(original)
end)
