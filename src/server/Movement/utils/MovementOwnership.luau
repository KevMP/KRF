--!strict
local Players = game:GetService("Players")
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local NetworkingTypes = require(script.Parent.Parent.Parent.Networking.types)
local Association = require(script.Parent.Parent.Parent.Networking.utils.NativePlayerAssociation)
local associations = Association.new()
local Ownership = {}

function Ownership.ResolveOwner(actor: ActorTypes.Actor, source: NetworkingTypes.PlayerAssociationSource?): Player?
	local model: Model? = actor.model
	local player: Player? = if model then (source or associations).GetPlayerFromCharacter(model) else nil

	return if player and player.Parent == Players and player.Character == model then player else nil
end

function Ownership.Assign(root: BasePart, player: Player): ()
	if root:CanSetNetworkOwnership() then
		root:SetNetworkOwner(player)
	end
end

function Ownership.IsReady(root: BasePart, player: Player): boolean
	local success: boolean, current: any = pcall(root.GetNetworkOwner, root)

	return success and current == player
end

function Ownership.Observe(callback: (Model) -> ()): () -> ()
	return associations.ObserveAssociationChanged(callback)
end

return table.freeze(Ownership)
