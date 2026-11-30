--!strict
local ActorTypes = require(script.Parent.Parent.Actor.types)
local Shared = require(script.Parent.Parent.Parent.shared.Movement.types)
local ActionTypes = require(script.Parent.Parent.Action.types)

export type MovementPredictionDefinition = {
	read predict: (ActionTypes.ActionPredictionCheckContext) -> Shared.MotionSpec?,
}

export type MovementPredictions = { [string]: MovementPredictionDefinition }

export type ClientMovementRuntime = {
	read ApplyImpulse: (ActorTypes.ActorView, Vector3) -> (boolean, string?),
	read TargetVelocity: (
		ActorTypes.ActorView,
		Shared.VelocityMotionOptions
	) -> (Shared.VelocityMotionHandle?, string?),
	read ApplyForce: (ActorTypes.ActorView, Shared.ForceMotionOptions) -> (Shared.ForceMotionHandle?, string?),
	read HoldPosition: (ActorTypes.ActorView, Shared.PositionMotionOptions) -> (Shared.PositionMotionHandle?, string?),
}

return {}
