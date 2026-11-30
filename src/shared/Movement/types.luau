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

export type MotionSpec = {
	read kind: "Impulse" | MotionKind,
	read impulse: Vector3?,
	read velocity: Vector3?,
	read force: Vector3?,
	read position: Vector3?,
	read maxForce: number?,
	read maxVelocity: number?,
	read responsiveness: number?,
}

export type MotionAssociation = { read actorId: string, read actionId: string, read sequenceId: number }

export type MotionOperation = {
	read id: number,
	read revision: number,
	read createdAt: number,
	read spec: MotionSpec,
	read prediction: MotionAssociation?,
}

export type MotionProjection = {
	read epoch: number,
	read revision: number,
	read ownerId: number,
	read ready: boolean,
	read active: { MotionOperation },
	read impulses: { MotionOperation },
}

return MovementTypes
