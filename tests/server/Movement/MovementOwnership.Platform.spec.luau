--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local ActorTypes = require(KRF.server.Actor.types)
local NetworkingTypes = require(KRF.server.Networking.types)
local Ownership = require(KRF.server.Movement.utils.MovementOwnership)

it("resolves only the registered Model's actual current Character association", function()
	local model: Model = Instance.new("Model")
	local actor: ActorTypes.Actor = { model = model } :: any
	local player: Player? = { Parent = Players, Character = model } :: any

	local source: NetworkingTypes.PlayerAssociationSource = {
		GetPlayerFromCharacter = function()
			return player
		end,
	} :: any

	local mutablePlayer: any = player
	expect(Ownership.ResolveOwner(actor, source)).toBe(player)
	mutablePlayer.Character = nil
	expect(Ownership.ResolveOwner(actor, source)).toBeNil()
	mutablePlayer.Character = model
	mutablePlayer.Parent = nil
	expect(Ownership.ResolveOwner(actor, source)).toBeNil()
	player = nil
	expect(Ownership.ResolveOwner(actor, source)).toBeNil()
	actor.model = nil
	expect(Ownership.ResolveOwner(actor, source)).toBeNil()
	model:Destroy()
end)

it("assigns only where permitted and fails readiness closed on an unavailable engine ownership query", function()
	local player: Player = {} :: any
	local allowed: boolean = false
	local calls: number = 0
	local current: Player? = nil

	local root: BasePart = {
		CanSetNetworkOwnership = function()
			return allowed
		end,
		SetNetworkOwner = function(_self, target)
			expect(target).toBe(player)
			calls += 1
			current = target
		end,
		GetNetworkOwner = function()
			return current
		end,
	} :: any

	Ownership.Assign(root, player)
	expect(calls).toBe(0)
	expect(Ownership.IsReady(root, player)).toBe(false)
	allowed = true
	Ownership.Assign(root, player)
	expect(calls).toBe(1)
	expect(Ownership.IsReady(root, player)).toBe(true)

	local mutableRoot: any = root

	mutableRoot.GetNetworkOwner = function()
		error("Unavailable ownership query")
	end

	expect(Ownership.IsReady(root, player)).toBe(false)
end)

it("resolves an NPC's current network owner and ignores departed players and unavailable ownership", function()
	local actor: ActorTypes.Actor = { model = nil } :: any
	local player: Player? = { Parent = Players } :: any
	local available: boolean = true

	local root: BasePart = {
		GetNetworkOwner = function()
			if not available then
				error("Ownership unavailable")
			end

			return player
		end,
	} :: any

	local source: NetworkingTypes.PlayerAssociationSource = {
		GetPlayerFromCharacter = function()
			return nil
		end,
	} :: any

	expect(Ownership.ResolveOwner(actor, source, root)).toBe(player)

	local mutablePlayer: any = player
	mutablePlayer.Parent = nil
	expect(Ownership.ResolveOwner(actor, source, root)).toBeNil()
	player = nil
	expect(Ownership.ResolveOwner(actor, source, root)).toBeNil()
	available = false
	expect(Ownership.ResolveOwner(actor, source, root)).toBeNil()
end)
