--!strict
local Shared = require(script.Parent.Parent.Parent.shared.Movement.types)
local ActorTypes = require(script.Parent.Parent.Actor.types)
local MovementTypes = {}

export type VelocityMotionOptions = Shared.VelocityMotionOptions
export type ForceMotionOptions = Shared.ForceMotionOptions
export type PositionMotionOptions = Shared.PositionMotionOptions
export type VelocityMotionUpdate = Shared.VelocityMotionUpdate
export type ForceMotionUpdate = Shared.ForceMotionUpdate
export type PositionMotionUpdate = Shared.PositionMotionUpdate
export type VelocityMotionHandle = Shared.VelocityMotionHandle
export type ForceMotionHandle = Shared.ForceMotionHandle
export type PositionMotionHandle = Shared.PositionMotionHandle
export type MotionKind = Shared.MotionKind
export type MotionSnapshot = Shared.MotionSnapshot
export type MotionHandle<Update> = Shared.MotionHandle<Update>
export type MotionPredictionOptions = { prediction: { actor: ActorTypes.Actor, actionId: string, sequenceId: number }? }

export type MovementController = {
	ApplyImpulse: (
		self: MovementController,
		impulse: Vector3,
		metadata: MotionPredictionOptions?
	) -> (boolean, string?),
	TargetVelocity: (
		self: MovementController,
		options: VelocityMotionOptions,
		metadata: MotionPredictionOptions?
	) -> (VelocityMotionHandle?, string?),
	ApplyForce: (
		self: MovementController,
		options: ForceMotionOptions,
		metadata: MotionPredictionOptions?
	) -> (ForceMotionHandle?, string?),
	HoldPosition: (
		self: MovementController,
		options: PositionMotionOptions,
		metadata: MotionPredictionOptions?
	) -> (PositionMotionHandle?, string?),
	GetActiveMotions: (self: MovementController) -> { MotionSnapshot },
	Destroy: (self: MovementController) -> (),
}

export type InternalMovementController = MovementController & {
	_getMotionProjection: (self: InternalMovementController) -> Shared.MotionProjection,
	_observeMotionIntent: (self: InternalMovementController, callback: () -> ()) -> () -> (),
}

return MovementTypes
