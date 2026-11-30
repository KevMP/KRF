--!strict
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local MovementTypes = require(script.Parent.Parent.Parent.Movement.types)
local ReplicationTypes = require(script.Parent.Parent.Parent.Replication.types)
local Projection = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionProjection)

local Replication = {}

function Replication.Build(): ReplicationTypes.ReplicationDomainDefinition
	local function controller(actor: ActorTypes.Actor): MovementTypes.InternalMovementController
		return actor:GetController("MovementController") :: MovementTypes.InternalMovementController
	end

	return {
		id = "KRF.Movement",
		audience = "Owner",
		state = Projection.Schema,
		events = {},
		snapshot = function(actor: ActorTypes.Actor): any
			local movement = controller(actor)

			return Projection.Encode(
				if movement and movement._getMotionProjection
					then movement:_getMotionProjection()
					else { epoch = 1, revision = 0, ownerId = 0, ready = false, active = {}, impulses = {} }
			)
		end,
		observe = function(
			actor: ActorTypes.Actor,
			onCommitted: ReplicationTypes.ReplicationDomainOnCommitted
		): () -> ()
			local movement = controller(actor)

			if not movement or not movement._observeMotionIntent then
				return function() end
			end

			local active: boolean = true
			local retry: thread? = nil

			local function recover(): ()
				retry = nil

				local success: boolean = pcall(onCommitted, nil)

				if not success and active then
					retry = task.delay(0.1, recover)
				end
			end

			local disconnect = movement:_observeMotionIntent(function()
				-- Verify once outside any enclosing Action publication group as well.
				-- State-only retry joins N3's retained group; it never replays events.
				if retry == nil then
					retry = task.defer(recover)
				end

				onCommitted()
			end)

			return function(): ()
				active = false
				disconnect()

				if retry and coroutine.status(retry) ~= "dead" then
					task.cancel(retry)
				end

				retry = nil
			end
		end,
	}
end

return table.freeze(Replication)
