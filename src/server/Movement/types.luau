--!strict
local MovementTypes = {}

export type VelocityMotionOptions = { velocity: Vector3, maxForce: number }
export type ForceMotionOptions = { force: Vector3 }
export type PositionMotionOptions = { position: Vector3, maxForce: number, maxVelocity: number?, responsiveness: number? }
export type VelocityMotionUpdate = { velocity: Vector3?, maxForce: number? }
export type ForceMotionUpdate = { force: Vector3? }

export type PositionMotionUpdate = {
	position: Vector3?,
	maxForce: number?,
	maxVelocity: number?,
	responsiveness: number?,
}

export type MotionHandle<Update> = {
	read Update: (self: MotionHandle<Update>, options: Update) -> (boolean, string?),
	read Release: (self: MotionHandle<Update>) -> (),
}

export type VelocityMotionHandle = MotionHandle<VelocityMotionUpdate>
export type ForceMotionHandle = MotionHandle<ForceMotionUpdate>
export type PositionMotionHandle = MotionHandle<PositionMotionUpdate>
export type MotionKind = "Velocity" | "Force" | "Position"

export type MotionSnapshot = {
	read id: number,
	read kind: MotionKind,
	read velocity: Vector3?,
	read force: Vector3?,
	read position: Vector3?,
	read maxForce: number?,
	read maxVelocity: number?,
	read responsiveness: number?,
}

export type MovementController = {
	ApplyImpulse: (self: MovementController, impulse: Vector3) -> (boolean, string?),
	TargetVelocity: (self: MovementController, options: VelocityMotionOptions) -> (VelocityMotionHandle?, string?),
	ApplyForce: (self: MovementController, options: ForceMotionOptions) -> (ForceMotionHandle?, string?),
	HoldPosition: (self: MovementController, options: PositionMotionOptions) -> (PositionMotionHandle?, string?),
	GetActiveMotions: (self: MovementController) -> { MotionSnapshot },
	Destroy: (self: MovementController) -> (),
}

return MovementTypes
