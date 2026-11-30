--!strict
local Types = require(script.Parent.Parent.types)
local current: Types.ClientMovementRuntime? = nil

return table.freeze({
	Get = function(): Types.ClientMovementRuntime?
		return current
	end,
	Install = function(runtime: Types.ClientMovementRuntime?): ()
		current = runtime
	end,
})
