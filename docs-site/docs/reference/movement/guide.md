---
title: Movement
---

# Movement

To slow a character or change how high it jumps, change its Properties. MovementController applies resolved `WalkSpeed` and `JumpPower` to the Actor's Humanoid while Roblox continues to handle ordinary walking and jumping.

## Use the built-in Controller

`Server.Init` registers MovementController automatically. The existing Actor attachment pass constructs it after PropertyController, so its first application includes any `properties` supplied to `RegisterActor`. Game Property definitions can replace the built-in defaults of 16 for WalkSpeed and 50 for JumpPower.

An Actor without a Humanoid is valid. It still receives a MovementController and can use physical motion through a movable PrimaryPart assembly. KRF neither creates a Humanoid nor binds one added later for Property synchronization. Respawning means registering a new Model as a new Actor.

## Slow a character with a Tag

Include this definition in your server Tag catalog:

```lua
local Chilled: KRF.TagDefinition = {
	id = "Chilled",
	visibility = "ServerOnly",
	duplicateBehavior = "Refresh",
	defaultDuration = 3,
	properties = { WalkSpeed = { multiply = 0.5 } },
}
```

Apply it through the Actor's TagController:

```lua
local tags = actor:GetController("TagController") :: KRF.TagController
tags:AddTag("Chilled")
```

With the default base speed, the Humanoid now walks at 8. When Chilled expires or is removed, the resolved speed returns to 16 unless another modifier changes it. MovementController assigns no special behavior to Tag names; [Property resolution](../properties/guide) determines the value. Gameplay rules such as preventing attacks while stunned belong to Actions and their Tag gates.

## Change jump strength

Set the base `JumpPower` Property or modify it with a Tag. Applying that value also enables `Humanoid.UseJumpPower`. JumpHeight isn't supported, and KRF doesn't define a JumpHeight Property.

If you override either built-in definition with `autoAssign = false`, an Actor without that Property keeps its original Humanoid field. MovementController doesn't invent a default or assign the Property. Registration values or a later `SetBaseProperty` call start synchronization for that field.

## Observe and end the binding

Movement settings are installed during Property commit, before public Property and Tag notifications. Changes to unrelated Properties and unchanged resolved values don't rewrite the fields. Direct Humanoid writes are outside this contract: KRF doesn't monitor them or enforce values each frame. A later resolved Property change can overwrite them.

Destroying MovementController disconnects its observation and restores the settings it touched to their pre-attachment values if the original Humanoid is still attached to the bound Model. This also happens on unregister, Model removal and registration rollback. Cleanup tolerates PropertyController already being gone. Fields whose Properties stayed unassigned are left alone.

See [Movement API](./api) for the public surface.

## Apply knockback

For a hit reaction, issue one world-space impulse from server gameplay code. These examples assume KRF is required, `Server.Init` has succeeded, and `actor` is a registered Actor with a valid motion root. Current player Characters receive owner-client intent. NPC motion follows the selected root's network owner: the server runs it when `GetNetworkOwner()` is `nil`, and an owning client runs it otherwise. Use the same server API in both cases; see the [execution boundary](./api#execution-boundary) for readiness and delivery limits.

```lua
local movement = actor:GetController("MovementController") :: KRF.MovementController
local model: Model = actor.model :: Model
local root: BasePart = (if model:FindFirstChildOfClass("Humanoid")
	then model:FindFirstChild("HumanoidRootPart")
	else model.PrimaryPart) :: BasePart
local desiredVelocityChange: Vector3 = Vector3.new(25, 15, 0)
movement:ApplyImpulse(root.AssemblyMass * desiredVelocityChange)
```

The mass multiplication is the game's choice. `ApplyImpulse` takes raw impulse, so the same value gives heavier assemblies a smaller velocity change. It creates nothing to release and leaves sustained motion active. A strong position hold may resist the resulting displacement.

When gameplay needs to react to a failed operation, read its returned success flag or handle and reason. See [failure reasons](./api#failure-reasons); the Action example below handles failure at activation.

## Follow NPC network ownership

If your game gives an enemy's assembly to the player it is fighting, keep calling the enemy's server MovementController. KRF uses that network owner for `ApplyImpulse`, `TargetVelocity`, `ApplyForce` and `HoldPosition`; the client must initialize KRF normally. Roblox replicates the resulting physical motion to the server and other clients.

KRF follows NPC ownership set by the game or Roblox. When the owner changes or leaves, active motion handles and pending impulses are retired. Create a new operation if the enemy should keep moving under the new owner. Transferring ownership does not replay an old impulse or restore an old handle.

NPC motion does not need prediction metadata. Automatic prediction and direct `ClientMovementRuntime` calls remain limited to the local player's current Character. Giving a client physics ownership does not grant it Action permission or access to other private domains.

## Steer sustained motion

Create separate handles for steering and a continuing push. Change either without replacing the other:

```lua
local movement = actor:GetController("MovementController") :: KRF.MovementController
local steering: KRF.VelocityMotionHandle? = movement:TargetVelocity({
	velocity = Vector3.new(12, 4, 0),
	maxForce = 20000,
})
if not steering then
	return
end
local push: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.new(0, 500, 0) })
if not push then
	steering:Release()
	return
end

steering:Update({ velocity = Vector3.new(0, 8, 12) })
push:Update({ force = Vector3.new(200, 500, 0) })

-- Release at the gameplay boundary chosen by your ability or AI.
steering:Release()
push:Release()
```

Tune force caps for the assembly mass, gravity and the desired acceleration. Concurrent velocity goals aren't added together. Each constraint keeps applying its own bounded force, so opposed goals can compete. Release removes actuation without clearing momentum.

## Hold an attacker and victim separately

An up-tilt can launch a victim and then hold both Actors at independent absolute world positions. The game decides hit validity, timing and those points. An NPC victim executes on its current network owner, or on the server when unowned; a player victim executes on its owning client. With `attacker` and `victim` registered, and `attackerPoint` and `victimPoint` chosen world-space `Vector3` values:

```lua
local attackerMovement = attacker:GetController("MovementController") :: KRF.MovementController
local victimMovement = victim:GetController("MovementController") :: KRF.MovementController
local victimModel: Model = victim.model :: Model
local victimRoot: BasePart = (if victimModel:FindFirstChildOfClass("Humanoid")
	then victimModel:FindFirstChild("HumanoidRootPart")
	else victimModel.PrimaryPart) :: BasePart
victimMovement:ApplyImpulse(Vector3.new(0, 25, 0) * victimRoot.AssemblyMass)

local victimHold: KRF.PositionMotionHandle? = victimMovement:HoldPosition({ position = victimPoint, maxForce = 30000 })
if not victimHold then
	return
end
local attackerHold: KRF.PositionMotionHandle? = attackerMovement:HoldPosition({ position = attackerPoint, maxForce = 30000 })
if not attackerHold then
	victimHold:Release()
	return
end
victimMovement:ApplyImpulse(Vector3.new(10, 0, 0) * victimRoot.AssemblyMass)
victimHold:Update({ position = victimPoint + Vector3.new(3, 0, 0) })
attackerHold:Update({ position = attackerPoint + Vector3.new(0, 2, 0) })

-- Your combo's ordinary end/interrupt cleanup releases each owned handle.
victimHold:Release()
attackerHold:Release()
```

These holds target each selected root's origin. There is no link between Actors and no automatic tracking of the other Actor's motion. A hold uses bounded physical force, so it cannot promise an immovable lock, an exact target under conflicting forces, or immunity to collisions.

## Release from authored Action callbacks

An Action factory can keep its handle in activation-local state and release it from both terminal hooks. Include a factory like this in your normal server Action catalog:

```lua
local function createLift(): KRF.ActionDefinition
	local hold: KRF.PositionMotionHandle? = nil
	local function release(): ()
		if hold then
			hold:Release()
			hold = nil
		end
	end

	return {
		id = "Lift",
		visibility = "ServerOnly",
		autoGrant = true,
		onStart = function(context: KRF.ActionExecutionContext): ()
			local movement = context.actor:GetController("MovementController") :: KRF.MovementController
			local created: KRF.PositionMotionHandle?, reason: string? = movement:HoldPosition({ position = Vector3.new(0, 25, 0), maxForce = 20000 })
			if not created then
				context:Interrupt(reason or "MotionUnavailable")
				return
			end
			hold = created
		end,
		onEnd = release,
		onInterrupt = release,
	}
end
```

KRF doesn't attach motion handles to Actions automatically. Without these authored releases, completing the Action leaves the contribution active until explicit release or Controller/Actor/assembly teardown. No timer is inferred. Inspect current contributions with `movement:GetActiveMotions()` when diagnosing forgotten cleanup.

## Predict a Dash on the owner client

A dash can start its initial physical impulse before the server result arrives. Put the request schema in a shared ModuleScript named `ActionRequestSchemas` under ReplicatedStorage. It defines the network payload; the server still validates the gameplay direction.

```lua
-- ReplicatedStorage/ActionRequestSchemas
local KRF = require(game:GetService("ReplicatedStorage").Packages.KRF)
return {
    Dash = { start = KRF.Schema.Struct({ x = KRF.Schema.F32, z = KRF.Schema.F32 }) },
}
```

Initialize the server before registering player Characters. Each spawn must have its own Actor lifetime. The server marker explicitly names the same Actor's activation; this is the operation the client may adopt.

```lua
-- ServerScriptService/Dash.server
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local schemas = require(ReplicatedStorage.ActionRequestSchemas)

local function Dash(): KRF.ActionDefinition
    return {
        id = "Dash",
        visibility = "ClientVisible",
        autoGrant = true,
        onCanStart = function(ctx)
            local direction = Vector3.new(ctx.parameters.x, 0, ctx.parameters.z)
            return direction.Magnitude <= 1
        end,
        onStart = function(ctx)
            local movement = ctx.actor:GetController("MovementController") :: KRF.MovementController
            local direction = Vector3.new(ctx.parameters.x, 0, ctx.parameters.z)
            local committed, reason = movement:ApplyImpulse(direction * 120, {
                prediction = { actor = ctx.actor, actionId = ctx.actionId, sequenceId = ctx.sequenceId },
            })
            if not committed then warn(reason) end
            ctx:End()
        end,
    }
end

assert(KRF.Server.Init({ actions = { Dash }, actionRequestSchemas = schemas }))
local function bindPlayer(player: Player)
    local function bindCharacter(character: Model)
        character:WaitForChild("HumanoidRootPart")
        if player.Character ~= character then return end
        local actor, reason = KRF.ActorRuntime.RegisterActor(character)
        assert(actor, reason)
        character.Destroying:Connect(function() KRF.ActorRuntime.UnregisterActor(actor) end)
    end
    player.CharacterAdded:Connect(bindCharacter)
    if player.Character then task.spawn(bindCharacter, player.Character) end
end
Players.PlayerAdded:Connect(bindPlayer)
for _, player in Players:GetPlayers() do bindPlayer(player) end
```

Initialize the client with a policy and one descriptor producer. No Presentation is needed. This example requests a Dash with Q through the direct Action API; an ordinary configured Input route to Dash uses the same admission and prediction path.

```lua
-- StarterPlayerScripts/Dash.client
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local KRF = require(ReplicatedStorage.Packages.KRF)

assert(KRF.Client.Init({
    actionRequestSchemas = require(ReplicatedStorage.ActionRequestSchemas),
    actionPredictionPolicies = { Dash = {} },
    movementPredictions = {
        Dash = {
            predict = function(ctx)
                local direction = Vector3.new(ctx.parameters.x, 0, ctx.parameters.z)
                return { kind = "Impulse", impulse = direction * 120 }
            end,
        },
    },
}))

UserInputService.InputBegan:Connect(function(input, processed)
    if processed or input.KeyCode ~= Enum.KeyCode.Q then return end
    local character = Players.LocalPlayer.Character
    local actor = if character then KRF.ActorViewRegistry.GetActorViewByModel(character) else nil
    if actor then
        KRF.ClientActionRuntime.RequestAction(actor, "Dash", { x = 1, z = 0 })
    end
end)
```

Only an admitted Start may predict, after the request has gone through egress. The server remains responsible for costs, cooldowns, hit/range validation and other rules; add those to the Action and shared prediction policy when the game needs them. An impulse is raw force over time and depends on mass, so tune 120 for the intended rig. A rejected speculative impulse may already have displaced the player. Exact association prevents replay of the operation; it does not restore the resulting position or velocity.

For a sustained initial operation, return a Velocity, Force or Position descriptor and place the same second metadata argument on its server creation call. Keep the returned server handle, call `Update` for steering, and `Release` at the authored gameplay boundary, as in the examples above. Ending Dash alone does not release it.

For an enemy UpTilt or knockback, use the victim's server MovementController without an attacker prediction marker:

```lua
local victimMovement = victim:GetController("MovementController") :: KRF.MovementController
assert(victimMovement:ApplyImpulse(Vector3.new(0, 600, 0)))
local hold = assert(victimMovement:HoldPosition({ position = victimPoint, maxForce = 20000 }))
assert(hold:Update({ position = nextVictimPoint }))
hold:Release()
```

The victim owner receives that intent without a prediction catalog or Presentation. Client-owned NPC victims use the same delivery path; server-owned NPC victims execute directly on the server. See the [execution and reconciliation contracts](./api#execution-boundary) for the 0.35-second impulse freshness window, bounded correlation, Unknown outcomes and ownership recovery limits.
