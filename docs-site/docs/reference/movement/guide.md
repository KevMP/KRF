---
title: Movement
---

# Movement

To slow a character or change how high it jumps, change its Properties. MovementController applies resolved `WalkSpeed` and `JumpPower` to the Actor's Humanoid while Roblox continues to handle ordinary walking and jumping.

## Use the built-in Controller

`Server.Init` registers MovementController automatically. The existing Actor attachment pass constructs it after PropertyController, so its first application includes any `properties` supplied to `RegisterActor`. Game Property definitions can replace the built-in defaults of 16 for WalkSpeed and 50 for JumpPower.

An Actor without a Humanoid is valid. It still receives a MovementController, which leaves the Model alone. KRF neither creates a Humanoid nor binds one added later. Respawning means registering a new Model as a new Actor.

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
