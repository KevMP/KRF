--!strict
local Types = require(script.Parent.Parent.types)
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local RequestTypes = require(script.Parent.Parent.Parent.ActionRequest.types)
local NetworkingTypes = require(script.Parent.Parent.Parent.Networking.types)
local PayloadCodec = require(script.Parent.Parent.Parent.Parent.shared.ActionRequest.utils.ActionPayloadCodec)
local Observers = require(script.Parent.Parent.Parent.Parent.shared.Signal.PrivateObservers)
local Eligibility = require(script.Parent.ActionPredictionEligibility)
local ActionState = require(script.Parent.ClientActionRuntimeState)

type Entry = {
	actor: ActorTypes.ActorView,
	actionId: string,
	estimate: Types.ActionPredictionEstimate?,
	reason: string?,
	diagnostic: string?,
}

local Coordinator = {}

function Coordinator.new(
	policies: Types.ActionPredictionPolicyCatalog,
	requests: RequestTypes.ClientActionRequestRuntime,
	readiness: NetworkingTypes.ActorViewStateReadinessSource?
): Types.ActionPredictionCoordinator
	local entries: { [string]: Entry } = {}
	local order: { string } = {}
	local facts = Observers.new(4, "PredictionConsumerLimit") :: Observers.Registry<(Types.ActionRequestEvent) -> ()>

	local payloads =
		Observers.new(4, "PredictionConsumerLimit") :: Observers.Registry<(RequestTypes.ActionStartPayload) -> ()>

	local stopFacts = ActionState.ObserveActionRequest(function(fact: Types.ActionRequestEvent): ()
		if fact.kind == "RequestAdmitted" and fact.operation == "Start" then
			entries[fact.originalStartKey] =
				{ actor = fact.actor, actionId = fact.actionId, estimate = nil, reason = nil, diagnostic = nil }

			table.insert(order, fact.originalStartKey)

			if #order > 64 then
				entries[table.remove(order, 1) :: string] = nil
			end
		end

		for _, observer in facts.Snapshot() do
			if observer.active then
				Observers.Run(observer.callback, fact)
			end
		end
	end)

	local stopPayloads = requests:ObserveStartPayloads(function(payload: RequestTypes.ActionStartPayload): ()
		for _, observer in payloads.Snapshot() do
			if observer.active then
				Observers.Run(observer.callback, payload)
			end
		end
	end)

	return table.freeze({
		ObserveActionRequest = facts.Add,
		ObserveStartPayloads = payloads.Add,
		Estimate = function(
			context: Types.ActionPredictionCheckContext
		): (Types.ActionPredictionEstimate, string?, string?)
			local entry: Entry? = entries[context.originalStartKey]
			local policy: Types.CompiledActionPredictionPolicy? = policies[context.actionId]

			if not entry or not policy or entry.actor ~= context.actor or entry.actionId ~= context.actionId then
				return "Unknown", "PredictionAdmissionMissing", nil
			end

			if entry.estimate == nil then
				-- Every consumer receives its own decoded payload. Cache only the verdict;
				-- a callback's parameter mutations must not become another consumer's input.
				entry.estimate, entry.reason, entry.diagnostic = Eligibility.Estimate(
					policy,
					context.actor,
					readiness ~= nil and readiness:IsStateReady(context.actor),
					context,
					os.clock
				)
			end

			return entry.estimate :: Types.ActionPredictionEstimate, entry.reason, entry.diagnostic
		end,
		Decode = function(payload: RequestTypes.ActionStartPayload): (boolean, any)
			return PayloadCodec.Decode(payload.payload, payload.encoded)
		end,
		Destroy = function(): ()
			stopFacts()
			stopPayloads()
			facts.Destroy()
			payloads.Destroy()
			table.clear(entries)
			table.clear(order)
		end,
	})
end

return table.freeze(Coordinator)
