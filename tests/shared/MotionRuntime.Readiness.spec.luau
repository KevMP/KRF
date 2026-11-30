--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local Physics = require(KRF.shared.Movement.utils.MotionRuntime)
local Actuator = require(KRF.shared.Movement.utils.MotionActuator)

it("suspends unsafe actuation and recovers only the same bound assembly", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local ready: boolean = true

	local runtime = Physics.new(model, function()
		return ready
	end, true)

	local handle = assert(runtime:Create("Force", { force = Vector3.yAxis }))
	ready = false
	runtime:Step()
	expect(#root:GetChildren()).toBe(0)
	expect((handle:Update({ force = Vector3.zero }))).toBe(false)
	local unavailable, reason = runtime:ApplyImpulse(Vector3.xAxis)
	expect(unavailable).toBe(false)
	expect(reason).toBe("MotionOwnershipUnavailable")
	ready = true
	assert(runtime:Create("Force", { force = Vector3.yAxis }))
	root.Anchored = true
	runtime:Step()
	expect(#root:GetChildren()).toBe(0)
	root.Anchored = false
	assert(runtime:Create("Force", { force = Vector3.xAxis }))
	expect((runtime:ApplyImpulse(false :: any))).toBe(false)
	expect((runtime:Create("Force", { force = false }))).toBeNil()
	runtime:Destroy()
	runtime:Destroy()
	runtime:Step()
	expect((runtime:ApplyImpulse(Vector3.zero))).toBe(false)
	expect((runtime:Create("Force", { force = Vector3.zero }))).toBeNil()
	model:Destroy()
end)

it("contains synchronous native impulse teardown without claiming success or leaking physics", function()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace

	local runtime = Physics.new(model)
	local original = Actuator.ApplyImpulse

	Actuator.ApplyImpulse = function()
		runtime:Destroy()

		return true, nil
	end

	local success, reason, attempted = runtime:AttemptImpulse(Vector3.xAxis)
	Actuator.ApplyImpulse = original
	expect(success).toBe(false)
	expect(reason).toBe("MovementControllerDestroyed")
	expect(attempted).toBe(true)
	expect(#root:GetChildren()).toBe(0)
	model:Destroy()
end)
