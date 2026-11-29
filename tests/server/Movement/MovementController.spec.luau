--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it: (string, () -> ()) -> () = JestGlobals.it :: any
local expect = JestGlobals.expect
local KRF = require(ReplicatedStorage.Packages.KRF)
local Server = require(ReplicatedStorage.Packages.KRF.server)
local TagControllerModule = require(ReplicatedStorage.Packages.KRF.server.Tags.TagController)
local MovementControllerModule = require(ReplicatedStorage.Packages.KRF.server.Movement.MovementController)

local models: { Model } = {}

local function createModel(withHumanoid: boolean?): (Model, Humanoid)
	local model: Model = Instance.new("Model")

	local humanoid: Humanoid = Instance.new("Humanoid")
	humanoid.WalkSpeed = 9
	humanoid.JumpPower = 27
	humanoid.UseJumpPower = false

	if withHumanoid ~= false then
		humanoid.Parent = model
	else
		humanoid:Destroy()
	end

	model.Parent = workspace
	table.insert(models, model)

	return model, humanoid
end

local function register(model: Model, options: KRF.RegisterActorOpts?): KRF.Actor
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model, options)
	expect(reason).toBeNil()
	assert(actor ~= nil, "Actor registration must succeed")

	return actor
end

local function start(config: KRF.ServerStartConfig): ()
	local success: boolean, failure: KRF.ServerStartupFailure? = Server.Init(config)
	expect(success).toBe(true)
	expect(failure).toBeNil()
end

JestGlobals.beforeEach(function()
	Server._ResetForTests()
	TagControllerModule._setAutomaticSteppingEnabledForTests(false)
end)

JestGlobals.afterEach(function()
	for _, model: Model in models do
		local actor: KRF.Actor? = KRF.ActorRegistry.GetActorByModel(model)

		if actor ~= nil then
			KRF.ActorRuntime.UnregisterActor(actor)
		end

		model:Destroy()
	end

	table.clear(models)
	TagControllerModule._setAutomaticSteppingEnabledForTests(true)
	Server._ResetForTests()
end)

it("automatically attaches after Properties and applies defaults before dependent factories run", function()
	local model: Model, humanoid: Humanoid = createModel()
	local inspected: boolean = false

	start({
		controllers = {
			{
				key = "InspectMovement",
				dependsOn = { "MovementController" },
				factory = function(actor: KRF.Actor): KRF.Controller
					expect(actor:GetController("PropertyController")).toBeDefined()
					expect(actor:GetController("MovementController")).toBeDefined()
					expect(humanoid.WalkSpeed).toBe(16)
					expect(humanoid.JumpPower).toBe(50)
					expect(humanoid.UseJumpPower).toBe(true)
					inspected = true

					return { Destroy = function() end }
				end,
			},
		},
	})

	register(model)
	expect(inspected).toBe(true)
end)

it("uses game definitions and completed registration overrides", function()
	start({
		properties = {
			{ id = "WalkSpeed", defaultBaseValue = 22 },
			{ id = "JumpPower", defaultBaseValue = 65 },
		},
	})

	local defaultModel: Model, defaultHumanoid: Humanoid = createModel()
	register(defaultModel)
	expect(defaultHumanoid.WalkSpeed).toBe(22)
	expect(defaultHumanoid.JumpPower).toBe(65)
	local model: Model, humanoid: Humanoid = createModel()
	register(model, { properties = { WalkSpeed = 31, JumpPower = 80 } })
	expect(humanoid.WalkSpeed).toBe(31)
	expect(humanoid.JumpPower).toBe(80)
end)

it("leaves unassigned fields alone and starts applying each when assigned", function()
	start({
		properties = {
			{ id = "WalkSpeed", defaultBaseValue = 16, autoAssign = false },
			{ id = "JumpPower", defaultBaseValue = 50, autoAssign = false },
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	expect(properties:HasProperty("WalkSpeed")).toBe(false)
	expect(properties:HasProperty("JumpPower")).toBe(false)
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(properties:SetBaseProperty("WalkSpeed", 20))
	expect(humanoid.WalkSpeed).toBe(20)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(properties:SetBaseProperty("JumpPower", 70))
	expect(humanoid.JumpPower).toBe(70)
	expect(humanoid.UseJumpPower).toBe(true)
	KRF.ActorRuntime.UnregisterActor(actor)
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("does not restore fields it never managed", function()
	start({ properties = {
		{ id = "JumpPower", defaultBaseValue = 50, autoAssign = false },
	} })

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)

	humanoid.JumpPower = 91
	KRF.ActorRuntime.UnregisterActor(actor)
	expect(humanoid.JumpPower).toBe(91)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("leaves all fields untouched through teardown when both movement Properties stay unassigned", function()
	start({
		properties = {
			{ id = "WalkSpeed", defaultBaseValue = 16, autoAssign = false },
			{ id = "JumpPower", defaultBaseValue = 50, autoAssign = false },
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)

	humanoid.WalkSpeed = 13
	humanoid.JumpPower = 91
	KRF.ActorRuntime.UnregisterActor(actor)
	expect(humanoid.WalkSpeed).toBe(13)
	expect(humanoid.JumpPower).toBe(91)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("restores a partial initial application and disconnects when construction fails", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local movement = actor:GetController("MovementController") :: KRF.MovementController
	movement:Destroy()
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	local originalGet = properties.GetResolvedProperty
	local reads: number = 0

	properties.GetResolvedProperty = function(self: KRF.PropertyController, name: string): number?
		reads += 1

		if name == "JumpPower" then
			error("InitialJumpReadFailed")
		end

		return originalGet(self, name)
	end

	local created: boolean, failure: any = pcall(MovementControllerModule.new, actor)
	expect(created).toBe(false)
	expect(string.find(tostring(failure), "InitialJumpReadFailed", 1, true) ~= nil).toBe(true)
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
	local setupReads: number = reads
	assert(properties:SetBaseProperty("WalkSpeed", 23))
	expect(reads).toBe(setupReads)
	expect(humanoid.WalkSpeed).toBe(9)
	properties.GetResolvedProperty = originalGet
end)

it("allows non-Humanoid Actors to register, change Properties and unregister", function()
	start({})
	local model: Model = createModel(false)
	local actor: KRF.Actor = register(model)
	expect(actor:GetController("MovementController")).toBeDefined()
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	assert(properties:SetBaseProperty("WalkSpeed", 24))
	assert(properties:SetBaseProperty("JumpPower", 60))
	expect(model:FindFirstChildOfClass("Humanoid")).toBeNil()
	expect(KRF.ActorRuntime.UnregisterActor(actor)).toBe(true)
end)

it("commits both Tag-modified settings before public notifications, including stacks, removal and expiry", function()
	start({
		tags = {
			{
				id = "Boost",
				visibility = "ServerOnly",
				duplicateBehavior = "Stack",
				maxStacks = 3,
				defaultDuration = 2,
				properties = { WalkSpeed = { add = 4, max = 22 }, JumpPower = { add = 5 } },
			},
			{
				id = "Hold",
				visibility = "ServerOnly",
				duplicateBehavior = "Refresh",
				properties = { WalkSpeed = { set = 0 } },
			},
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	local tags = actor:GetController("TagController") :: KRF.TagController
	local notifications: number = 0

	properties.OnPropertyChanged:Connect(function()
		notifications += 1
		expect(humanoid.WalkSpeed).toBe(properties:GetResolvedProperty("WalkSpeed"))
		expect(humanoid.JumpPower).toBe(properties:GetResolvedProperty("JumpPower"))
	end)

	tags.OnTagAdded:Connect(function()
		expect(humanoid.WalkSpeed).toBe(properties:GetResolvedProperty("WalkSpeed"))
		expect(humanoid.JumpPower).toBe(properties:GetResolvedProperty("JumpPower"))
	end)

	assert(tags:AddTag("Boost"))
	expect(humanoid.WalkSpeed).toBe(20)
	expect(humanoid.JumpPower).toBe(55)
	assert(tags:AddTag("Boost"))
	expect(humanoid.WalkSpeed).toBe(22)
	expect(humanoid.JumpPower).toBe(60)
	assert(tags:AddTag("Hold"))
	expect(humanoid.WalkSpeed).toBe(0)
	assert(tags:RemoveTag("Hold"))
	expect(humanoid.WalkSpeed).toBe(22)
	assert(tags:RemoveSingleTag("Boost"))
	expect(humanoid.WalkSpeed).toBe(20)
	expect(humanoid.JumpPower).toBe(55)
	TagControllerModule.Step(2)
	expect(humanoid.WalkSpeed).toBe(16)
	expect(humanoid.JumpPower).toBe(50)
	expect(notifications > 0).toBe(true)
end)

it("applies reentrant base changes before their public notifications", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	local observed: { number } = {}

	properties.OnResolvedPropertyChanged:Connect(function(_, name: string)
		if name == "WalkSpeed" then
			expect(humanoid.WalkSpeed).toBe(24)
			assert(properties:SetBaseProperty("JumpPower", 75))
		else
			table.insert(observed, humanoid.JumpPower)
		end
	end)

	assert(properties:SetBaseProperty("WalkSpeed", 24))
	expect(observed).toEqual({ 75 })
end)

it("does not police external writes or rewrite unrelated, independent or unchanged resolved fields", function()
	start({
		properties = { { id = "Defense", defaultBaseValue = 1, autoAssign = true } },
		tags = {
			{
				id = "Clamp",
				visibility = "ServerOnly",
				duplicateBehavior = "Refresh",
				properties = { WalkSpeed = { max = 10 } },
			},
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	local tags = actor:GetController("TagController") :: KRF.TagController
	assert(tags:AddTag("Clamp"))
	humanoid.WalkSpeed = 99
	humanoid.JumpPower = 88
	humanoid.UseJumpPower = false
	task.wait()
	assert(properties:SetBaseProperty("Defense", 2))
	assert(properties:SetBaseProperty("WalkSpeed", 17))
	expect(humanoid.WalkSpeed).toBe(99)
	expect(humanoid.JumpPower).toBe(88)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(properties:SetBaseProperty("WalkSpeed", 8))
	expect(humanoid.WalkSpeed).toBe(8)
	expect(humanoid.JumpPower).toBe(88)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(properties:SetBaseProperty("JumpPower", 60))
	expect(humanoid.WalkSpeed).toBe(8)
	expect(humanoid.JumpPower).toBe(60)
	expect(humanoid.UseJumpPower).toBe(true)
end)

it("restores original settings and stops observing after repeated explicit destruction", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	local movement = actor:GetController("MovementController") :: KRF.MovementController
	movement:Destroy()
	movement:Destroy()
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(properties:SetBaseProperty("WalkSpeed", 33))
	assert(properties:SetBaseProperty("JumpPower", 90))
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
end)

it("cleans up after PropertyController is removed first and restores surviving Model settings on removal", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local properties = actor:RemoveController("PropertyController") :: KRF.PropertyController
	properties:Destroy()
	model.Parent = nil
	expect(actor.enabled).toBe(false)
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("tolerates a destroyed Humanoid and never binds a replacement", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	humanoid:Destroy()

	local replacement: Humanoid = Instance.new("Humanoid")
	replacement.WalkSpeed = 7
	replacement.Parent = model

	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	assert(properties:SetBaseProperty("WalkSpeed", 30))
	KRF.ActorRuntime.UnregisterActor(actor)
	expect(replacement.WalkSpeed).toBe(7)
end)

it("restores both settings when a native speed callback destroys the binding", function()
	start({
		tags = {
			{
				id = "Boost",
				duplicateBehavior = "Refresh",
				visibility = "ServerOnly",
				properties = { WalkSpeed = { add = 4 }, JumpPower = { add = 10 } },
			},
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local movement = actor:GetController("MovementController") :: KRF.MovementController
	local tags = actor:GetController("TagController") :: KRF.TagController

	local connection: RBXScriptConnection = humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		movement:Destroy()
	end)

	assert(tags:AddTag("Boost"))
	connection:Disconnect()
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("does not write jump strength after destruction inside a native jump-mode callback", function()
	start({})
	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor = register(model)
	local movement = actor:GetController("MovementController") :: KRF.MovementController
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController

	humanoid.UseJumpPower = false

	local connection: RBXScriptConnection = humanoid:GetPropertyChangedSignal("UseJumpPower"):Connect(function()
		movement:Destroy()
	end)

	assert(properties:SetBaseProperty("JumpPower", 75))
	connection:Disconnect()
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
end)

it("rolls back settings and subscriptions when a later factory fails", function()
	local capturedProperties: KRF.PropertyController? = nil

	start({
		controllers = {
			{
				key = "FailAfterMovement",
				dependsOn = { "MovementController" },
				factory = function(actor: KRF.Actor): KRF.Controller
					capturedProperties = actor:GetController("PropertyController") :: KRF.PropertyController
					error("ExpectedFactoryFailure")
				end,
			},
		},
	})

	local model: Model, humanoid: Humanoid = createModel()
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)
	expect(actor).toBeNil()
	expect(reason).toBe("FactoryError:FailAfterMovement")
	expect(KRF.ActorRegistry.GetActorByModel(model)).toBeNil()
	expect(humanoid.WalkSpeed).toBe(9)
	expect(humanoid.JumpPower).toBe(27)
	expect(humanoid.UseJumpPower).toBe(false)
	assert(capturedProperties ~= nil, "Failing factory must have captured PropertyController")
	local changed: boolean, changeReason: string? = capturedProperties:SetBaseProperty("WalkSpeed", 44)
	expect(changed).toBe(false)
	expect(changeReason).toBe("PropertyControllerDestroyed")
	expect(humanoid.WalkSpeed).toBe(9)
end)
