--!strict
local ActorTypes = require(script.Parent.Parent.Actor.types)
local PropertyTypes = require(script.Parent.Parent.Property.types)
local MovementTypes = require(script.Parent.types)
local MotionRuntime = require(script.Parent.utils.MovementExecution)

export type MovementController = MovementTypes.MovementController

local MovementController = {}

function MovementController.new(actor: ActorTypes.Actor): MovementController
	local controller: MovementTypes.InternalMovementController = {} :: MovementTypes.InternalMovementController
	local model: Model? = actor.model
	local motion: MotionRuntime.Runtime = MotionRuntime.new(actor)
	local humanoid: Humanoid? = if model ~= nil then model:FindFirstChildOfClass("Humanoid") else nil
	local properties = actor:GetController("PropertyController") :: PropertyTypes.InternalPropertyController?
	local disconnect: (() -> ())? = nil
	local destroyed: boolean = false
	local originalWalkSpeed: number? = if humanoid ~= nil then humanoid.WalkSpeed else nil
	local originalJumpPower: number? = if humanoid ~= nil then humanoid.JumpPower else nil
	local originalUseJumpPower: boolean? = if humanoid ~= nil then humanoid.UseJumpPower else nil
	local touchedWalkSpeed: boolean = false
	local touchedJumpPower: boolean = false

	function controller:ApplyImpulse(
		impulse: Vector3,
		metadata: MovementTypes.MotionPredictionOptions?
	): (boolean, string?)
		return motion:ApplyImpulse(impulse, metadata)
	end

	function controller:TargetVelocity(
		options: MovementTypes.VelocityMotionOptions,
		metadata: MovementTypes.MotionPredictionOptions?
	): (MovementTypes.VelocityMotionHandle?, string?)
		return motion:Create("Velocity", options, metadata)
	end

	function controller:ApplyForce(
		options: MovementTypes.ForceMotionOptions,
		metadata: MovementTypes.MotionPredictionOptions?
	): (MovementTypes.ForceMotionHandle?, string?)
		return motion:Create("Force", options, metadata)
	end

	function controller:HoldPosition(
		options: MovementTypes.PositionMotionOptions,
		metadata: MovementTypes.MotionPredictionOptions?
	): (MovementTypes.PositionMotionHandle?, string?)
		return motion:Create("Position", options, metadata)
	end

	function controller:GetActiveMotions(): { MovementTypes.MotionSnapshot }
		return motion:GetActiveMotions()
	end

	function controller:_getMotionProjection()
		return motion.intent:Snapshot()
	end

	function controller:_observeMotionIntent(callback: () -> ()): () -> ()
		return motion.intent:Observe(callback)
	end

	local function apply(names: { string }): ()
		local boundHumanoid: Humanoid? = humanoid
		local boundProperties: PropertyTypes.InternalPropertyController? = properties

		if destroyed or boundHumanoid == nil or boundProperties == nil or boundHumanoid.Parent ~= model then
			return
		end

		for _, name: string in names do
			-- Native field callbacks may synchronously tear down the binding.
			if destroyed or boundHumanoid.Parent ~= model then
				return
			end

			if name == "WalkSpeed" then
				local value: number? = boundProperties:GetResolvedProperty(name)

				if value ~= nil then
					touchedWalkSpeed = true
					boundHumanoid.WalkSpeed = value
				end
			elseif name == "JumpPower" then
				local value: number? = boundProperties:GetResolvedProperty(name)

				if value ~= nil then
					touchedJumpPower = true
					boundHumanoid.UseJumpPower = true

					if not destroyed and boundHumanoid.Parent == model then
						-- A mode-change callback can also commit a newer Property value.
						boundHumanoid.JumpPower = boundProperties:GetResolvedProperty(name) :: number
					end
				end
			end
		end
	end

	function controller:Destroy(): ()
		if destroyed then
			return
		end

		destroyed = true
		motion:Destroy()

		if disconnect ~= nil then
			disconnect()
			disconnect = nil
		end

		local boundHumanoid: Humanoid? = humanoid
		humanoid = nil
		properties = nil
		local boundModel: Model? = model
		model = nil

		if boundHumanoid ~= nil and boundHumanoid.Parent == boundModel then
			if touchedWalkSpeed then
				boundHumanoid.WalkSpeed = originalWalkSpeed :: number
			end

			if touchedJumpPower then
				boundHumanoid.JumpPower = originalJumpPower :: number
				boundHumanoid.UseJumpPower = originalUseJumpPower :: boolean
			end
		end
	end

	if humanoid ~= nil and properties ~= nil then
		-- Commit before public Property/Tag notifications, regardless of subscriber order.
		-- Own partial setup too: a factory that throws is never returned to ActorRuntime.
		local success: boolean, failure: any = pcall(function()
			disconnect = (properties :: PropertyTypes.InternalPropertyController):_observeResolvedMutations({
				Commit = apply,
				Dispatch = function() end,
			})

			apply({ "WalkSpeed", "JumpPower" })
		end)

		if not success then
			controller:Destroy()
			error(failure, 0)
		end
	end

	return controller
end

return MovementController
