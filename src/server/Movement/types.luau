--!strict
local MovementTypes = {}

export type MovementController = {
	Destroy: (self: MovementController) -> (),
}

return MovementTypes
