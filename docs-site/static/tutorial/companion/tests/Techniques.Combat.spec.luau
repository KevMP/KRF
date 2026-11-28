--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local Actions = require(ServerScriptService.Game.Actions)
local Controllers = require(ServerScriptService.Game.Controllers)
local Properties = require(ServerScriptService.Game.Properties)
local Resources = require(ServerScriptService.Game.Resources)
local Tags = require(ServerScriptService.Game.Tags)
local TechniqueTargets = require(ServerScriptService.Game.utils.TechniqueTargets)

local afterEach = JestGlobals.afterEach
local beforeEach = JestGlobals.beforeEach
local describe = JestGlobals.describe
local expect = JestGlobals.expect
local it = JestGlobals.it

local models: { Model } = {}
local folder: Folder

local function register(position: Vector3, dummy: boolean): KRF.Actor
	local model = Instance.new("Model")
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 2)
	root.Anchored = true
	root.CFrame = CFrame.new(position)
	root.Parent = model
	model.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.Parent = model
	model.Parent = if dummy then folder else workspace
	table.insert(models, model)
	local actor: KRF.Actor = assert(KRF.ActorRuntime.RegisterActor(model))
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	assert(properties:SetBaseProperty("QiRegen", 0))
	local resources = actor:GetController("ResourceController") :: KRF.ResourceController
	assert(resources:SetCurrent("Qi", 100))
	return actor
end

local function actionsOf(actor: KRF.Actor): KRF.ActionController
	return actor:GetController("ActionController") :: KRF.ActionController
end

local function resourcesOf(actor: KRF.Actor): KRF.ResourceController
	return actor:GetController("ResourceController") :: KRF.ResourceController
end

local function tagsOf(actor: KRF.Actor): KRF.TagController
	return actor:GetController("TagController") :: KRF.TagController
end

local function waitFor(description: string, predicate: () -> boolean): ()
	local deadline = os.clock() + 6
	while not predicate() do
		assert(os.clock() < deadline, "Timed out waiting for " .. description)
		task.wait()
	end
end

describe("attack techniques", function()
	beforeEach(function()
		KRF.Server._ResetForTests()
		local started, failure = KRF.Server.Init({
			properties = Properties,
			tags = Tags,
			resources = Resources,
			actions = Actions,
			controllers = Controllers,
		})
		expect(started).toBe(true)
		expect(failure).toBeNil()
		folder = Instance.new("Folder")
		folder.Name = "Dummies"
		folder.Parent = workspace
	end)

	afterEach(function()
		for _, model in models do
			local actor = KRF.ActorRegistry.GetActorByModel(model)
			if actor ~= nil then
				KRF.ActorRuntime.UnregisterActor(actor, "TestCleanup")
			end
			model:Destroy()
		end
		table.clear(models)
		folder:Destroy()
		KRF.Server._ResetForTests()
	end)

	it("spends Qi once and burns only the nearest target in front", function()
		local attacker = register(Vector3.new(0, 5, 0), false)
		local target = register(Vector3.new(0, 5, -6), true)
		local other = register(Vector3.new(3, 5, -8), true)
		local actions = actionsOf(attacker)
		local healthChanges: { number } = {}
		resourcesOf(target).OnResourceChanged:Connect(function(change: KRF.ResourceChange)
			if change.resourceId == "Health" then
				table.insert(healthChanges, change.currentNewValue)
			end
		end)
		expect(actions:RequestAction("FlamePalm").accepted).toBe(true)
		expect(resourcesOf(attacker):GetCurrent("Qi")).toBe(80)
		expect(resourcesOf(target):GetCurrent("Health")).toBe(200)
		local retry = actions:RequestAction("FlamePalm")
		expect(retry.accepted).toBe(false)
		if not retry.accepted then
			expect(retry.reason).toBe("ActionBlockedTagPresent:FlamePalmCooldown")
		end
		expect(resourcesOf(attacker):GetCurrent("Qi")).toBe(80)
		waitFor("Flame Palm's strike", function(): boolean
			return #healthChanges >= 1
		end)
		expect(healthChanges[1]).toBe(176)
		expect(tagsOf(target):HasTag("Burning")).toBe(true)
		expect(resourcesOf(other):GetCurrent("Health")).toBe(200)
		waitFor("the first Burning tick", function(): boolean
			return #healthChanges >= 2
		end)
		expect(healthChanges[2]).toBe(172)
	end)

	it("hits several targets with Frost and restores their speed when Chilled expires", function()
		local attacker = register(Vector3.new(0, 5, 0), false)
		local first = register(Vector3.new(-3, 5, -7), true)
		local second = register(Vector3.new(3, 5, -7), true)
		local behind = register(Vector3.new(0, 5, 6), true)
		expect(actionsOf(attacker):RequestAction("FrostWave").accepted).toBe(true)
		waitFor("Frost Wave to chill both targets", function(): boolean
			return tagsOf(first):HasTag("Chilled") and tagsOf(second):HasTag("Chilled")
		end)
		for _, target in { first, second } do
			expect(resourcesOf(target):GetCurrent("Health")).toBe(182)
			expect(tagsOf(target):HasTag("Chilled")).toBe(true)
			local humanoid = (target.model :: Model):FindFirstChildOfClass("Humanoid") :: Humanoid
			expect(humanoid.WalkSpeed).toBe(8)
		end
		expect(resourcesOf(behind):GetCurrent("Health")).toBe(200)
		expect(resourcesOf(attacker):GetCurrent("Qi")).toBe(70)
		waitFor("Chilled to expire", function(): boolean
			return not tagsOf(first):HasTag("Chilled") and not tagsOf(second):HasTag("Chilled")
		end)
		for _, target in { first, second } do
			local humanoid = (target.model :: Model):FindFirstChildOfClass("Humanoid") :: Humanoid
			expect(tagsOf(target):HasTag("Chilled")).toBe(false)
			expect(humanoid.WalkSpeed).toBe(16)
		end
	end, 10000)

	it("rejects a cast without enough Qi before applying its cooldown or damage", function()
		local attacker = register(Vector3.new(0, 5, 0), false)
		local target = register(Vector3.new(0, 5, -6), true)
		resourcesOf(attacker):SetCurrent("Qi", 19)
		expect(actionsOf(attacker):RequestAction("FlamePalm").accepted).toBe(false)
		task.wait(Techniques.FlamePalm.windup + 0.1)
		expect(resourcesOf(attacker):GetCurrent("Qi")).toBe(19)
		expect(tagsOf(attacker):HasTag("FlamePalmCooldown")).toBe(false)
		expect(resourcesOf(target):GetCurrent("Health")).toBe(200)
	end)

	it("does not land a strike interrupted during its windup", function()
		local attacker = register(Vector3.new(0, 5, 0), false)
		local target = register(Vector3.new(0, 5, -6), true)
		local actions = actionsOf(attacker)
		local result = actions:RequestAction("FlamePalm")
		expect(result.accepted).toBe(true)
		if not result.accepted then
			error(result.reason)
		end
		assert(actions:InterruptAction(result.sequenceId, "TestInterrupt"))
		task.wait(Techniques.FlamePalm.windup + 0.1)
		expect(resourcesOf(target):GetCurrent("Health")).toBe(200)
		expect(tagsOf(target):HasTag("Burning")).toBe(false)
		expect(tagsOf(attacker):HasTag("Attacking")).toBe(false)
		expect(resourcesOf(attacker):GetCurrent("Qi")).toBe(80)
	end)

	it("excludes targets behind a wall and characters outside the dummy folder", function()
		local attacker = register(Vector3.new(0, 5, 0), false)
		register(Vector3.new(0, 5, -6), true)
		register(Vector3.new(3, 5, -6), false)
		local wall = Instance.new("Part")
		wall.Size = Vector3.new(20, 10, 1)
		wall.Anchored = true
		wall.Position = Vector3.new(0, 5, -3)
		wall.Parent = folder
		expect(#TechniqueTargets.Find(attacker.model :: Model, Techniques.FrostWave)).toBe(0)
	end)
end)
