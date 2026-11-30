--!strict
local MotionConfig = require(script.Parent.MotionConfig)
local RunService = game:GetService("RunService")

export type Actuator = {
	attachment: Attachment,
	constraint: LinearVelocity | VectorForce | AlignPosition,
}

local MotionActuator = {}

function MotionActuator.ApplyImpulse(root: BasePart, impulse: Vector3): (boolean, string?)
	if RunService:IsServer() and root:GetNetworkOwner() ~= nil then
		return false, "MotionImpulseRequiresServerOwnership"
	end

	root:ApplyImpulse(impulse)

	return true, nil
end

function MotionActuator.RefreshCenter(actuator: Actuator, root: BasePart, config: MotionConfig.Config): ()
	local constraint = actuator.constraint

	if constraint:IsA("LinearVelocity") then
		actuator.attachment.Position = root.CFrame:PointToObjectSpace(root.AssemblyCenterOfMass)
	elseif constraint:IsA("AlignPosition") then
		-- ApplyAtCenterOfMass solves the COM to Position, even with a root attachment.
		-- Convert the authored root-origin goal, accounting for articulated COM changes.
		constraint.Position = (config.position :: Vector3) + (root.AssemblyCenterOfMass - root.Position)
	end
end

function MotionActuator.Update(actuator: Actuator, config: MotionConfig.Config, root: BasePart): ()
	local constraint = actuator.constraint

	if constraint:IsA("LinearVelocity") then
		constraint.MaxForce = config.maxForce :: number
		constraint.VectorVelocity = config.velocity :: Vector3
	elseif constraint:IsA("VectorForce") then
		constraint.Force = config.force :: Vector3
	else
		constraint.MaxForce = config.maxForce :: number
		constraint.MaxVelocity = config.maxVelocity :: number
		constraint.Responsiveness = config.responsiveness :: number
	end

	MotionActuator.RefreshCenter(actuator, root, config)
end

function MotionActuator.Destroy(actuator: Actuator): ()
	actuator.constraint:Destroy()
	actuator.attachment:Destroy()
end

function MotionActuator.Create(root: BasePart, config: MotionConfig.Config): (Actuator?, string?)
	local attachment: Attachment = Instance.new("Attachment")
	attachment.Name = "KRF_Motion"

	local constraint: LinearVelocity | VectorForce | AlignPosition

	if config.kind == "Velocity" then
		local velocity: LinearVelocity = Instance.new("LinearVelocity")
		velocity.RelativeTo = Enum.ActuatorRelativeTo.World
		velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		velocity.ForceLimitsEnabled = true
		velocity.ForceLimitMode = Enum.ForceLimitMode.Magnitude
		constraint = velocity
	elseif config.kind == "Force" then
		local force: VectorForce = Instance.new("VectorForce")
		force.RelativeTo = Enum.ActuatorRelativeTo.World
		force.ApplyAtCenterOfMass = true
		constraint = force
	else
		local position: AlignPosition = Instance.new("AlignPosition")
		position.Mode = Enum.PositionAlignmentMode.OneAttachment
		position.ApplyAtCenterOfMass = true
		position.RigidityEnabled = false
		position.ForceLimitMode = Enum.ForceLimitMode.Magnitude
		constraint = position
	end

	constraint.Name = "KRF_Motion"
	constraint.Attachment0 = attachment

	local actuator: Actuator = { attachment = attachment, constraint = constraint }

	local success: boolean = pcall(function()
		MotionActuator.Update(actuator, config, root)
		attachment.Parent = root
		constraint.Parent = root
	end)

	if not success then
		MotionActuator.Destroy(actuator)

		return nil, "MotionActuationFailed"
	end

	return actuator, nil
end

return MotionActuator
