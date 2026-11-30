--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local Validator = require(ReplicatedStorage.Packages.KRF.client.Movement.MovementPredictionValidator)
local Catalog = require(ReplicatedStorage.Packages.KRF.shared.ActionRequest.ActionRequestCatalog)
local Utils = require(script.Parent.Utils.PresentationPredictionTestUtils)

it("requires a concrete request Action and a shared policy before compiling a movement producer", function()
	local requests = assert(Catalog.Compile(Utils.schemas))

	local producer = function()
		return { kind = "Impulse", impulse = Vector3.xAxis }
	end

	local compiled, reason = Validator.Compile({ Dash = { predict = producer } }, requests, { Dash = {} })
	expect(reason).toBeNil()
	expect(assert(compiled).Dash.predict).toBe(producer)
	expect(table.isfrozen(compiled)).toBe(true)
	local missing, missingReason = Validator.Compile({ Dash = { predict = producer } }, requests, {})
	expect(missing).toBeNil()
	expect(missingReason).toBe("MovementPredictionPolicyMissing")
	local unknown, unknownReason = Validator.Compile({ Missing = { predict = producer } }, requests, {})
	expect(unknown).toBeNil()
	expect(unknownReason).toBe("MovementPredictionActionUnknown")
end)

it("rejects malformed catalogs and callbacks and accepts an omitted catalog", function()
	local requests = assert(Catalog.Compile(Utils.schemas))

	for _, value: any in
		{
			false,
			2,
			"bad",
			{ Dash = {} },
			{ Dash = { predict = false } },
			{ Dash = { predict = function() end, extra = true } },
		}
	do
		local compiled = Validator.Compile(value, requests, { Dash = {} })
		expect(compiled).toBeNil()
	end

	local compiled, reason = Validator.Compile(nil, nil, {})
	expect(compiled).toEqual({})
	expect(reason).toBeNil()
end)
