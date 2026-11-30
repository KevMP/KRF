--!strict
local Types = require(script.Parent.types)
local RequestTypes = require(script.Parent.Parent.Parent.shared.ActionRequest.types)
local PredictionTypes = require(script.Parent.Parent.Action.types)
local Validator = {}

function Validator.Compile(
	value: any,
	requests: RequestTypes.ActionRequestCatalog?,
	policies: PredictionTypes.ActionPredictionPolicyCatalog
): (Types.MovementPredictions?, string?)
	local compiled: Types.MovementPredictions = {}

	if value == nil then
		return table.freeze(compiled), nil
	end

	if type(value) ~= "table" or getmetatable(value) ~= nil then
		return nil, "MovementPredictionsInvalid"
	end

	for actionId: any, definition: any in next, value do
		if type(actionId) ~= "string" or not requests or not requests.requestsById[actionId] then
			return nil, "MovementPredictionActionUnknown"
		end

		if not policies[actionId] then
			return nil, "MovementPredictionPolicyMissing"
		end

		if
			type(definition) ~= "table"
			or getmetatable(definition) ~= nil
			or type(rawget(definition, "predict")) ~= "function"
		then
			return nil, "MovementPredictionProducerInvalid"
		end

		for key: any in next, definition do
			if key ~= "predict" then
				return nil, "MovementPredictionFieldUnknown"
			end
		end

		compiled[actionId] =
			table.freeze({ predict = rawget(definition, "predict") }) :: Types.MovementPredictionDefinition
	end

	return table.freeze(compiled), nil
end

return table.freeze(Validator)
