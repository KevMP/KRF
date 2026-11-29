--!strict
local RunService = game:GetService("RunService")

local Flinch = {}

local RISE_SECONDS: number = 0.05
local TOTAL_SECONDS: number = 0.35

local JOINTS: { { part: string, joint: string, degrees: number } } = {
	{ part = "UpperTorso", joint = "Waist", degrees = 24 },
	{ part = "Head", joint = "Neck", degrees = 18 },
}

type Drive = {
	startedAt: number,
	degrees: number,
	token: {},
	base: CFrame?,
	written: CFrame?,
}

local drives: { [Joint]: Drive } = {}
local stepping: RBXScriptConnection? = nil

type Joint = Motor6D | AnimationConstraint

local function asJoint(instance: Instance): Joint?
	if instance:IsA("Motor6D") or instance:IsA("AnimationConstraint") then
		return instance :: Joint
	end

	return nil
end

local function weight(elapsed: number): number?
	if elapsed >= TOTAL_SECONDS then
		return nil
	elseif elapsed < RISE_SECONDS then
		return elapsed / RISE_SECONDS
	end

	return (1 - (elapsed - RISE_SECONDS) / (TOTAL_SECONDS - RISE_SECONDS)) ^ 2
end

local function stillOurs(joint: Joint, drive: Drive): boolean
	return drive.written ~= nil and drive.base ~= nil and joint.Transform:FuzzyEq(drive.written, 1e-3)
end

local function release(joint: Joint, drive: Drive): ()
	drives[joint] = nil

	if stillOurs(joint, drive) then
		joint.Transform = drive.base :: CFrame
	end
end

local function step(): ()
	local now: number = os.clock()

	for joint: Joint, drive: Drive in drives do
		local amount: number? = weight(now - drive.startedAt)

		if joint.Parent == nil then
			drives[joint] = nil
		elseif amount == nil then
			release(joint, drive)
		else
			local base: CFrame = if stillOurs(joint, drive) then drive.base :: CFrame else joint.Transform
			local written: CFrame = base * CFrame.Angles(math.rad(drive.degrees * amount), 0, 0)

			joint.Transform = written
			drive.base = base
			drive.written = written
		end
	end

	if next(drives) == nil and stepping ~= nil then
		stepping:Disconnect()
		stepping = nil
	end
end

function Flinch.Play(model: Model): () -> ()
	local token: {} = {}
	local started: { Joint } = {}

	for _, spec in JOINTS do
		local part: Instance? = model:FindFirstChild(spec.part)
		local child: Instance? = if part ~= nil then part:FindFirstChild(spec.joint) else nil
		local joint: Joint? = if child ~= nil then asJoint(child) else nil

		if joint ~= nil then
			local existing: Drive? = drives[joint]

			drives[joint] = {
				startedAt = os.clock(),
				degrees = spec.degrees,
				token = token,
				base = if existing ~= nil then existing.base else nil,
				written = if existing ~= nil then existing.written else nil,
			}
			table.insert(started, joint)
		end
	end

	if #started > 0 and stepping == nil then
		stepping = RunService.PreSimulation:Connect(step)
	end

	return function(): ()
		for _, joint: Joint in started do
			local drive: Drive? = drives[joint]

			if drive ~= nil and drive.token == token then
				release(joint, drive)
			end
		end
	end
end

return Flinch
