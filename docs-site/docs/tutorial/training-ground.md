---
title: Prepare a training ground
sidebar_label: 5. Prepare a training ground
sidebar_position: 6
description: Give players training dummies with replicated health before adding their attack abilities.
---

# Prepare a training ground

You've got Qi to spend and realms to reach. Let's add targets so you can see what happens when an attack lands.

We'll use R15 training dummies with 200 Health. Health will be a KRF Resource, so clients can read the same value the server changes. A defeated dummy will recover after three seconds. Attacks in this tutorial will affect these dummies; other players can train alongside you without taking damage.

## Put the companion files beside your project

Download and extract the [tutorial companion files](../../static/tutorial/companion.zip). The folders inside `src` match the folders in your game. Copy the files named in each step as you reach them.

The companion includes the effect recipes and animation ID used by the examples. You can edit those recipes later. First, get a working attack that you can see and test.

## Keep the attack settings together

Copy `src/shared/Techniques.luau` from the companion into your project:

```lua title="src/shared/Techniques.luau"
--!strict
local Techniques = {}

export type Technique = {
	id: string,
	cost: number,
	damage: number,
	range: number,
	halfAngle: number,
	windup: number,
	recovery: number,
	cooldown: number,
	status: string,
	maxTargets: number,
	color: Color3,
}

Techniques.BURN_DAMAGE = 4
Techniques.BURN_DURATION = 4
Techniques.CHILL_DURATION = 4
Techniques.CHILL_MULTIPLIER = 0.5
Techniques.DUMMY_HEALTH = 200
Techniques.ANIMATION = "rbxassetid://522635514"

Techniques.FlamePalm = table.freeze({
	id = "FlamePalm",
	cost = 20,
	damage = 24,
	range = 10,
	halfAngle = 35,
	windup = 0.25,
	recovery = 0.45,
	cooldown = 1.2,
	status = "Burning",
	maxTargets = 1,
	color = Color3.fromRGB(255, 132, 48),
}) :: Technique

Techniques.FrostWave = table.freeze({
	id = "FrostWave",
	cost = 30,
	damage = 18,
	range = 13,
	halfAngle = 60,
	windup = 0.35,
	recovery = 0.45,
	cooldown = 2,
	status = "Chilled",
	maxTargets = 6,
	color = Color3.fromRGB(104, 218, 255),
}) :: Technique

return table.freeze(Techniques)
```

This module keeps prices, damage, ranges and timings in one place. Both attacks will read their settings here, and their client effects will use the same windup times. Changing a visual won't change the server's hit decision.

Flame Palm will strike the nearest dummy within 10 studs and a narrow forward cone. Frost Wave will reach 13 studs and cover a wider cone. We'll implement those checks in the next chapter.

## Give characters Health

Create `src/server/Resources/Health.luau`:

```lua title="src/server/Resources/Health.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local Health: KRF.ResourceDefinition = {
	id = "Health",
	max = { value = Techniques.DUMMY_HEALTH },
	initialValue = Techniques.DUMMY_HEALTH,
	visibility = "ClientVisible",
	autoAssign = true,
}
return Health
```

The existing Resource catalog loader will discover the file. `autoAssign` gives Health to registered Actors, including the dummies we'll create. Only the dummies will lose it in this tutorial.

## Connect a movement Property to the rig

Frost will slow its targets by changing a Property. Create `src/server/Properties/MoveSpeed.luau`:

```lua title="src/server/Properties/MoveSpeed.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local definition: KRF.PropertyDefinition = { id = "MoveSpeed", defaultBaseValue = 16, autoAssign = true }
return definition
```

A KRF Property doesn't change a Roblox Humanoid on its own. We'll give a Mobility Controller that responsibility. Generate its catalog entry:

```bash
npm run createController -- --name Mobility --depends-on PropertyController
```

Replace the generated `src/server/Controllers/Mobility.luau` with:

```lua title="src/server/Controllers/Mobility.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local Mobility: KRF.ControllerDefinition = {
	key = "Mobility",
	dependsOn = { "PropertyController" },
	factory = function(actor: KRF.Actor): KRF.Controller
		local properties = actor:GetController("PropertyController") :: KRF.PropertyController
		local model = actor.model
		local humanoid = if model ~= nil then model:FindFirstChildOfClass("Humanoid") else nil
		local originalSpeed = if humanoid ~= nil then humanoid.WalkSpeed else 16
		local function refresh(): ()
			if humanoid ~= nil then
				humanoid.WalkSpeed = properties:GetResolvedProperty("MoveSpeed") or originalSpeed
			end
		end
		local connection = properties.OnResolvedPropertyChanged:Connect(function(_, propertyName)
			if propertyName == "MoveSpeed" then
				refresh()
			end
		end)
		refresh()
		return {
			Destroy = function(): ()
				connection:Disconnect()
				if humanoid ~= nil and humanoid.Parent ~= nil then
					humanoid.WalkSpeed = originalSpeed
				end
			end,
		}
	end,
}

return Mobility
```

The Controller reads the resolved Property, applies it to `WalkSpeed` and observes later changes. Its `Destroy` method disconnects the observer and restores the rig's original speed. The Chilled Tag will only need to supply a multiplier.

## Spawn the dummies

Copy these two supplied files into your project:

| Companion file | Purpose |
| --- | --- |
| `src/server/Dummies.luau` | Builds R15 rigs, registers them as Actors, limits the number of dummies and restores defeated targets. |
| `src/client/utils/DummyLabels.luau` | Shows each dummy's replicated Health and active Burning or Chilled status. |

In `src/server/Startup.server.luau`, add the require beside the other requires:

```lua
local Dummies = require(script.Parent.Dummies)
```

After `PlayerActors.Start()`, add:

```lua
Dummies.Start()
```

The dummies register after `Server.Init` has loaded Health and the Controllers. Their server code restores Health only while the same Actor is still registered, so a removed dummy won't be revived by an old timer.

In `src/client/Hud.luau`, add this require at the top:

```lua
local DummyLabels = require(script.Parent.utils.DummyLabels)
```

Call it once inside `Hud.Start`:

```lua
DummyLabels.Start()
```

The label helper follows ActorViews and releases its labels when their targets disappear. It reads KRF Health rather than the Humanoid's separate health value.

## Try it

Start a fresh Play session. Three dummies should appear near the spawn, each showing `200/200 Health`. If a label is missing, check Output for startup errors and confirm that the source setup from [Create a KRF project](./create-the-project.md#use-the-presentation-enabled-source) is mounted.

In [Learn two attacks](./learn-attacks.md), you'll spend Qi to damage these targets and apply their first statuses.
