--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local KRF = require(ReplicatedStorage.Packages.KRF)
local Cultivation = require(ServerScriptService.Game.Controllers.Cultivation)
local Properties = require(ServerScriptService.Game.Properties)
local Resources = require(ServerScriptService.Game.Resources)

local afterEach = JestGlobals.afterEach
local beforeEach = JestGlobals.beforeEach
local describe = JestGlobals.describe
local expect = JestGlobals.expect
local it = JestGlobals.it

local models: { Model } = {}

local function registerCharacter(): KRF.Actor
	local model: Model = Instance.new("Model")
	model.Parent = workspace
	table.insert(models, model)

	return assert(KRF.ActorRuntime.RegisterActor(model))
end

describe("Cultivation", function()
	beforeEach(function()
		KRF.Server._ResetForTests()

		local started: boolean, failure: KRF.ServerStartupFailure? = KRF.Server.Init({
			properties = Properties,
			resources = Resources,
			controllers = { Cultivation },
		})

		expect(started).toBe(true)
		expect(failure).toBeNil()
	end)

	afterEach(function()
		for _, model: Model in models do
			local actor: KRF.Actor? = KRF.ActorRegistry.GetActorByModel(model)

			if actor ~= nil then
				KRF.ActorRuntime.UnregisterActor(actor, "TestCleanup")
			end

			model:Destroy()
		end

		table.clear(models)
		KRF.Server._ResetForTests()
	end)

	it("advances one character without refilling Qi or advancing another character", function()
		local first: KRF.Actor = registerCharacter()
		local second: KRF.Actor = registerCharacter()
		local firstCultivation: Cultivation.Cultivation = first:GetController("Cultivation") :: Cultivation.Cultivation
		local secondCultivation: Cultivation.Cultivation =
			second:GetController("Cultivation") :: Cultivation.Cultivation
		local firstResources: KRF.ResourceController =
			first:GetController("ResourceController") :: KRF.ResourceController
		local secondResources: KRF.ResourceController =
			second:GetController("ResourceController") :: KRF.ResourceController

		assert(firstResources:SetCurrent("Qi", 40))

		firstCultivation.Advance()

		expect(firstCultivation.GetRealm()).toBe(2)
		expect(firstResources:GetMax("Qi")).toBe(200)
		expect(firstResources:GetCurrent("Qi")).toBe(40)
		expect(secondCultivation.GetRealm()).toBe(1)
		expect(secondResources:GetMax("Qi")).toBe(100)
		expect(secondResources:GetCurrent("Qi")).toBe(0)
	end)
end)
