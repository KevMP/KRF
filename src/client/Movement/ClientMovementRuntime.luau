--!strict
local Types = require(script.Parent.types)
local State = require(script.Parent.utils.MovementRuntimeState)

local Runtime: Types.ClientMovementRuntime = {
	ApplyImpulse = function(actor, impulse)
		local owner = State.Get()

		if not owner then
			return false, "ClientNotReady"
		end

		return owner.ApplyImpulse(actor, impulse)
	end,
	TargetVelocity = function(actor, options)
		local owner = State.Get()

		if not owner then
			return nil, "ClientNotReady"
		end

		return owner.TargetVelocity(actor, options)
	end,
	ApplyForce = function(actor, options)
		local owner = State.Get()

		if not owner then
			return nil, "ClientNotReady"
		end

		return owner.ApplyForce(actor, options)
	end,
	HoldPosition = function(actor, options)
		local owner = State.Get()

		if not owner then
			return nil, "ClientNotReady"
		end

		return owner.HoldPosition(actor, options)
	end,
}

return table.freeze(Runtime)
