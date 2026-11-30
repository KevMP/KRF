--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local ActorTypes = require(KRF.server.Actor.types)
local Intent = require(KRF.server.Movement.utils.MotionIntent)
local Replication = require(KRF.server.Networking.utils.MovementReplication)
local Utils = require(script.Parent.Parent.Utils.Networking.PublicationTestUtils)

it(
	"retries a failed final release capture, including a grouped Action publication, without another authored mutation",
	function()
		for _, grouped: boolean in { false, true } do
			local intent: Intent.Runtime

			local actor: ActorTypes.Actor = {
				GetId = function()
					return "actor"
				end,
				GetController = function()
					return {
						_getMotionProjection = function()
							return intent:Snapshot()
						end,
						_observeMotionIntent = function(_self: any, callback: () -> ())
							return intent:Observe(callback)
						end,
					}
				end,
			} :: any

			intent = Intent.new(actor, {
				Now = os.clock,
				OwnerId = function()
					return 42
				end,
				Ready = function()
					return true
				end,
				ValidateActivation = function()
					return false
				end,
			})

			local definition = Replication.Build()
			local snapshot = definition.snapshot
			local fail: boolean = false

			definition.snapshot = function(target)
				if fail then
					error("TransientMovementCaptureFailure")
				end

				return snapshot(target)
			end

			local publication = Utils.createRuntime({ definition })
			assert(publication:AttachActor(actor))
			local handle = assert(intent:Create("Force", { force = Vector3.yAxis }))
			expect(#assert(publication:CaptureBaseline(actor)).domains["KRF.Movement"].value.active).toBe(1)
			fail = true

			if grouped then
				pcall(function()
					publication:WithActorCommit(actor, function()
						handle:Release()
					end)
				end)
			else
				handle:Release()
			end

			expect(#intent:Snapshot().active).toBe(0)
			fail = false
			task.wait(0.15)
			expect(#assert(publication:CaptureBaseline(actor)).domains["KRF.Movement"].value.active).toBe(0)
			publication:Destroy()
			intent:Destroy()
		end
	end
)

it("keeps retrying transient capture failures and cancels pending work on detach", function()
	local changed: (() -> ())? = nil

	local actor: ActorTypes.Actor = {
		GetController = function()
			return {
				_observeMotionIntent = function(_self: any, callback: () -> ())
					changed = callback

					return function()
						changed = nil
					end
				end,
			}
		end,
	} :: any

	local fail = true
	local calls = 0

	local disconnect = assert(Replication.Build().observe, "Movement domain must be observable")(actor, function()
		calls += 1

		if fail then
			error("TransientCaptureFailure")
		end
	end)

	pcall(assert(changed, "Intent observer must be attached"))
	task.wait(0.13)
	expect(calls >= 2).toBe(true)
	fail = false
	task.wait(0.13)
	local recovered = calls
	task.wait(0.13)
	expect(calls).toBe(recovered)
	assert(changed, "Intent observer must be attached")()
	assert(disconnect, "Movement observer must provide cleanup")()
	local detached = calls
	task.wait(0.13)
	expect(calls).toBe(detached)
	expect(changed).toBeNil()
end)
