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
local added: boolean, reason: string? = tags:AddTag("Chilled")
assert(added, reason)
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

For a hit reaction, issue one world-space impulse from server gameplay code. These examples assume KRF is required, `Server.Init` has succeeded, and `actor` is a registered Actor with a valid motion root. Impulse targets must currently be server-owned; a client-owned assembly returns `MotionImpulseRequiresServerOwnership`. See the [execution boundary](./api#execution-boundary) before using impulses on player Characters or NPCs with automatic client ownership.

```lua
local movement = actor:GetController("MovementController") :: KRF.MovementController
local model: Model = assert(actor.model)
local root: BasePart = assert(if model:FindFirstChildOfClass("Humanoid") then model:FindFirstChild("HumanoidRootPart") else model.PrimaryPart, "Actor needs a motion root") :: BasePart
local desiredVelocityChange: Vector3 = Vector3.new(25, 15, 0)
local applied: boolean, reason: string? = movement:ApplyImpulse(root.AssemblyMass * desiredVelocityChange)
assert(applied, reason)
```

The mass multiplication is the game's choice. `ApplyImpulse` takes raw impulse, so the same value gives heavier assemblies a smaller velocity change. It creates nothing to release and leaves sustained motion active. A strong position hold may resist the resulting displacement.

## Steer sustained motion

Create separate handles for steering and a continuing push. Change either without replacing the other:

```lua
local movement = actor:GetController("MovementController") :: KRF.MovementController
local steering, steeringReason = movement:TargetVelocity({
	velocity = Vector3.new(12, 4, 0),
	maxForce = 20000,
})
assert(steering, steeringReason)
local push, pushReason = movement:ApplyForce({ force = Vector3.new(0, 500, 0) })
if not push then
	steering:Release()
	error(pushReason)
end

local updated: boolean, updateReason: string? = steering:Update({ velocity = Vector3.new(0, 8, 12) })
assert(updated, updateReason)
assert(push:Update({ force = Vector3.new(200, 500, 0) }))

-- Release at the gameplay boundary chosen by your ability or AI.
steering:Release()
push:Release()
```

Tune force caps for the assembly mass, gravity and the desired acceleration. Concurrent velocity goals aren't added together. Each constraint keeps applying its own bounded force, so opposed goals can compete. Release removes actuation without clearing momentum.

## Hold an attacker and victim separately

An up-tilt can launch a victim and then hold both Actors at independent absolute world positions. The game decides hit validity, timing and those points. This example requires a server-owned victim assembly for its impulses. With `attacker` and `victim` registered, and `attackerPoint` and `victimPoint` chosen world-space `Vector3` values:

```lua
local attackerMovement = attacker:GetController("MovementController") :: KRF.MovementController
local victimMovement = victim:GetController("MovementController") :: KRF.MovementController
assert(victim.model)
local victimRoot: BasePart = assert(if victim.model:FindFirstChildOfClass("Humanoid") then victim.model:FindFirstChild("HumanoidRootPart") else victim.model.PrimaryPart, "Victim needs a motion root") :: BasePart
assert(victimMovement:ApplyImpulse(Vector3.new(0, 25, 0) * victimRoot.AssemblyMass))

local victimHold, victimReason = victimMovement:HoldPosition({ position = victimPoint, maxForce = 30000 })
assert(victimHold, victimReason)
local attackerHold, attackerReason = attackerMovement:HoldPosition({ position = attackerPoint, maxForce = 30000 })
if not attackerHold then
	victimHold:Release()
	error(attackerReason)
end

local push, pushReason = victimMovement:ApplyForce({ force = Vector3.new(400, 0, 0) })
if not push then
	victimHold:Release()
	attackerHold:Release()
	error(pushReason)
end
assert(victimMovement:ApplyImpulse(Vector3.new(10, 0, 0) * victimRoot.AssemblyMass))
assert(victimHold:Update({ position = victimPoint + Vector3.new(3, 0, 0) }))
assert(attackerHold:Update({ position = attackerPoint + Vector3.new(0, 2, 0) }))

-- Your combo's ordinary end/interrupt cleanup releases each owned handle.
push:Release()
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
			local created, reason = movement:HoldPosition({ position = Vector3.new(0, 25, 0), maxForce = 20000 })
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
