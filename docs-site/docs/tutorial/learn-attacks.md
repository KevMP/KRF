---
title: Learn two attacks
sidebar_label: 6. Learn two attacks
sidebar_position: 7
description: Use Qi to cast Flame Palm and Frost Wave, with server-owned hits, Burning and a temporary slow.
---

# Learn two attacks

Let's give your character both techniques. Pressing Q will cast Flame Palm, a focused strike that leaves one target burning. Pressing E will cast Frost Wave, a wider strike that slows the dummies it hits.

| Technique | Qi cost | Direct damage | Extra effect | Cooldown |
| --- | --- | --- | --- | --- |
| Flame Palm | 20 | 24 | Burning deals 4 damage per tick, once per second while the Tag lasts. | 1.2 seconds |
| Frost Wave | 30 | 18 | Chilled halves movement speed for 4 seconds. | 2 seconds |

The server will decide which targets were hit. The client will request an Action without supplying a target, damage amount or cost.

## Leave a target burning

Create `src/server/Tags/Burning.luau`:

```lua title="src/server/Tags/Burning.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "Burning",
	visibility = "ClientVisible",
	duplicateBehavior = "Refresh",
	defaultDuration = Techniques.BURN_DURATION,
	tickInterval = 1,
	onTick = function(actor: KRF.Actor, _deltaTime: number): ()
		local resources = actor:GetController("ResourceController") :: KRF.ResourceController
		resources:Drain("Health", Techniques.BURN_DAMAGE)
	end,
}
return definition
```

The Tag's `onTick` drains the target's Health Resource. `Refresh` renews its duration when Flame Palm hits again; repeated casts won't create separate damage stacks. `Drain` stops at the Resource's minimum.

The callback's `deltaTime` is the Controller step time, so we use a fixed amount for this once-per-second tick. The [Tags guide](/reference/tags/guide) covers duration and ticking behavior in more detail.

## Slow a Frost target

Create `src/server/Tags/Chilled.luau`:

```lua title="src/server/Tags/Chilled.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "Chilled",
	visibility = "ClientVisible",
	duplicateBehavior = "Refresh",
	defaultDuration = Techniques.CHILL_DURATION,
	properties = { MoveSpeed = { multiply = Techniques.CHILL_MULTIPLIER } },
}
return definition
```

While Chilled exists, the Mobility Controller from the last chapter will apply the resolved `MoveSpeed` to the Humanoid. When the Tag expires, KRF recomputes the Property and the Controller restores the normal value.

Copy `Attacking.luau`, `FlamePalmCooldown.luau` and `FrostWaveCooldown.luau` from the companion's `src/server/Tags` into the same folder. The cooldown Tags use the durations in `Techniques.luau`.

`Attacking` will last only while an attack is running. A cooldown is an `appliedTags` entry, so it can outlive the Action that applied it.

## Find targets on the server

Copy `src/shared/TechniqueReach.luau` and `src/server/utils/TechniqueTargets.luau` from the companion. The server helper selects registered, living Actors in the `Dummies` folder. The shared geometry checks range and facing and raycasts to reject targets behind an obstruction. Flame Palm takes the nearest qualifying target; Frost Wave can take several. Later, the client's cosmetic prediction will use that same geometry with its own ActorViews.

These are game rules written with Roblox's spatial APIs. KRF supplies the Actors, Resource state and Action lifecycle. The shared settings describe our tutorial's two attacks.

## Run a timed strike

Create `src/server/utils/TechniqueAction.luau`:

```lua title="src/server/utils/TechniqueAction.luau"
--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueTargets = require(script.Parent.TechniqueTargets)

local TechniqueAction = {}

local function strike(context: KRF.ActionExecutionContext, technique: Techniques.Technique): ()
	local model: Model? = context.actor.model
	if model == nil then
		return
	end

	for _, target: KRF.Actor in TechniqueTargets.Find(model, technique) do
		local resources = target:GetController("ResourceController") :: KRF.ResourceController
		local tags = target:GetController("TagController") :: KRF.TagController
		local previousHealth = resources:GetCurrent("Health") or 0
		resources:Drain("Health", technique.damage)
		if (resources:GetCurrent("Health") or 0) > 0 then
			tags:AddTag(technique.status)
		end

		for _, player: Player in Players:GetPlayers() do
			KRF.ServerHintRuntime.SendTo(player, technique.id .. ".Impact", target, {
				attackerId = context.actor:GetId(),
				sequenceId = context.sequenceId,
				Damage = previousHealth - (resources:GetCurrent("Health") or 0),
			})
		end
	end
end

function TechniqueAction.Define(technique: Techniques.Technique): KRF.ActionDefinition
	local elapsed = 0
	local landed = false

	return {
		id = technique.id,
		visibility = "ClientVisible",
		autoGrant = true,
		blockedTags = { technique.id .. "Cooldown" },
		appliedTags = { technique.id .. "Cooldown" },
		activeTags = { "Attacking" },
		costs = { Qi = technique.cost },
		locks = { "Stance" },
		onUpdate = function(context: KRF.ActionExecutionContext, deltaTime: number): ()
			elapsed += deltaTime
			if not landed and elapsed >= technique.windup then
				landed = true
				strike(context, technique)
			end
			if elapsed >= technique.windup + technique.recovery then
				context:End()
			end
		end,
	}
end

return TechniqueAction
```

Each call to `Define` creates a fresh timer for one activation. KRF spends Qi and applies the cooldown when the Action starts. The first update past the windup lands one strike; the recovery period keeps the `Stance` lock until the Action ends.

An interrupted Action stops receiving updates. It won't land a delayed hit after being cancelled, and its already-paid cost stays spent. The `landed` flag also prevents a long frame from applying the strike twice.

The hit code drains Health and applies a status to each valid target. It then sends a cosmetic impact Hint, which we'll display in [Animate the attacks](./animate-attacks.md). Gameplay still works if that disposable Hint is lost.

## Register the two Actions

Create the Flame Palm factory:

```lua title="src/server/Actions/FlamePalm.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueAction = require(script.Parent.Parent.utils.TechniqueAction)

local function FlamePalm(): KRF.ActionDefinition
	return TechniqueAction.Define(Techniques.FlamePalm)
end

return FlamePalm
```

Then create Frost Wave:

```lua title="src/server/Actions/FrostWave.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueAction = require(script.Parent.Parent.utils.TechniqueAction)

local function FrostWave(): KRF.ActionDefinition
	return TechniqueAction.Define(Techniques.FrostWave)
end

return FrostWave
```

Both definitions use `autoGrant = true`, so each new character can use both techniques, including after a respawn. There's no sect choice or separate unlock step.

Copy `FlamePalm.luau` and `FrostWave.luau` from the companion's `src/shared/ActionRequests` into your project's `src/shared/ActionRequests`. Each module declares an empty Start request. Leave out a Stop entry: a tap starts the strike, and the server runs its windup and recovery.

Copy `FlamePalmImpact.luau`, `FrostWaveImpact.luau` and `init.luau` from the companion's `src/server/Hints`. Add this require to server startup:

```lua
local Hints = require(script.Parent.Hints)
```

Pass the catalog to `Server.Init`:

```lua
hints = Hints,
```

These Hint definitions accept server-to-client pulses targeted at an Actor. The direct damage in their payload is cosmetic information; sending a Hint doesn't apply that damage.

## Let attacks interrupt meditation

Meditate and the attacks share `Stance`. In the Meditate definition, replace `interruptibleBy` with:

```lua
interruptibleBy = { "Breakthrough", "FlamePalm", "FrostWave" },
```

With enough Qi, an attack can now take that lock from Meditate. Neither attack permits another Action to interrupt its own recovery, and Breakthrough still prevents attacks while an attempt is running.

## Bind Q and E

In `src/client/Controls/Keybinds.luau`, rename the existing Breakthrough input from `AbilitySlot2` to `AbilitySlot4`. Keep its R and gamepad bindings. Add these entries beside it:

```lua
AbilitySlot2 = {
    context = "Gameplay",
    type = Enum.InputActionType.Bool,
    bindings = { Keyboard = { keyCode = Enum.KeyCode.Q } },
},
AbilitySlot3 = {
    context = "Gameplay",
    type = Enum.InputActionType.Bool,
    bindings = { Keyboard = { keyCode = Enum.KeyCode.E } },
},
```

Update the two tables in `src/client/Controls/Loadout.luau`:

```lua
local SLOTS: { string } = { "AbilitySlot1", "AbilitySlot2", "AbilitySlot3", "AbilitySlot4" }

local equipped: { [string]: string } = {
    AbilitySlot1 = "Meditate",
    AbilitySlot2 = "FlamePalm",
    AbilitySlot3 = "FrostWave",
    AbilitySlot4 = "Breakthrough",
}
```

Keep the rest of the module. Its routes read the Action currently equipped in each slot. We haven't supplied an input policy for the attacks, so they use the default OneShot activation.

## Try it

Gather at least 20 Qi, face a nearby dummy and press Q. After the short windup, its Health should fall by 24, and Burning should begin taking more Health. Press Q again immediately: the cooldown should reject the cast without spending more Qi.

Gather 30 Qi and stand close enough to face two dummies. Press E. Both should lose 18 Health and show Chilled. The server applies their reduced movement speed; these stationary training rigs make the status easiest to see in their labels.

Try a cast with too little Qi, a target behind you and a target outside the attack's range. None should damage a dummy. A defeated target should recover after three seconds.

You can now test the gameplay without an animation. Next, we'll [give the attacks their cast and impact effects](./animate-attacks.md).
