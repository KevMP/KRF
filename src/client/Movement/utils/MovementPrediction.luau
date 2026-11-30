--!strict
local Types = require(script.Parent.Parent.types)
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local ActionTypes = require(script.Parent.Parent.Parent.Action.types)
local RequestTypes = require(script.Parent.Parent.Parent.ActionRequest.types)
local Observers = require(script.Parent.Parent.Parent.Parent.shared.Signal.PrivateObservers)
local Reconciliation = require(script.Parent.MovementReconciliation)

export type PredictionHost = {
	Acquire: (ActorTypes.ActorView) -> Reconciliation.Runtime?,
	Find: (ActorTypes.ActorView) -> Reconciliation.Runtime?,
	IsCurrent: (ActorTypes.ActorView, Reconciliation.Runtime) -> boolean,
	Wake: (ActorTypes.ActorView) -> (),
	Report: (string) -> (),
}

local Prediction = {}

function Prediction.Install(
	catalog: Types.MovementPredictions,
	prediction: ActionTypes.ActionPredictionCoordinator?,
	host: PredictionHost
): () -> ()
	if not prediction then
		return function() end
	end

	local stopFacts = prediction.ObserveActionRequest(function(fact: ActionTypes.ActionRequestEvent): ()
		local runtime = if catalog[fact.actionId] then host.Acquire(fact.actor) else host.Find(fact.actor)

		if runtime and catalog[fact.actionId] and fact.kind == "RequestAdmitted" and fact.operation == "Start" then
			runtime:Admit(fact.originalStartKey, fact.actionId)
			host.Wake(fact.actor)
		end

		if runtime and fact.kind == "RequestOutcome" and fact.operation == "Start" then
			runtime:Outcome(fact.originalStartKey, fact.status, fact.sequenceId)
		end
	end)

	local subscribed: boolean, payloadSubscription: any = pcall(
		prediction.ObserveStartPayloads,
		function(payload: RequestTypes.ActionStartPayload): ()
			local admission = payload.admission
			local definition = catalog[admission.actionId]

			if not definition then
				return
			end

			local runtime = host.Acquire(admission.actor)

			if not runtime then
				return
			end

			task.defer(function()
				if not host.IsCurrent(admission.actor, runtime) then
					return
				end

				local decoded: boolean, parameters: any = prediction.Decode(payload)

				if not decoded then
					runtime:Skip(admission.originalStartKey)
					host.Report("MovementPredictionPayloadInvalid")

					return
				end

				local context: ActionTypes.ActionPredictionCheckContext = table.freeze({
					actor = admission.actor,
					actionId = admission.actionId,
					originalStartKey = admission.originalStartKey,
					parameters = parameters,
				})

				local estimate = prediction.Estimate(context)

				if estimate ~= "LikelyAllowed" then
					runtime:Skip(admission.originalStartKey)

					return
				end

				local _, original: any = prediction.Decode(payload)

				local producerContext = table.freeze({
					actor = admission.actor,
					actionId = admission.actionId,
					originalStartKey = admission.originalStartKey,
					parameters = original,
				})

				local started: number = os.clock()
				local success: boolean, reason: string?, spec: any = Observers.Run(definition.predict, producerContext)

				if not success or os.clock() - started > 0.005 then
					runtime:Skip(admission.originalStartKey)
					host.Report("MovementPredictionProducerFailed:" .. tostring(reason))

					return
				end

				local predicted: boolean = spec ~= nil
					and runtime:Predict(admission.originalStartKey, admission.actionId, spec)

				if not predicted then
					runtime:Skip(admission.originalStartKey)
				end

				host.Wake(admission.actor)
			end)
		end
	)

	if not subscribed then
		stopFacts()
		error(payloadSubscription, 0)
	end

	local stopPayloads: () -> () = payloadSubscription

	return function()
		stopFacts()
		stopPayloads()
	end
end

return table.freeze(Prediction)
