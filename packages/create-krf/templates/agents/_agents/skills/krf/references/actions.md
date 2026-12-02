# Actions

An Action is anything a character does: casting a Fireball, dashing, blocking, opening a door, sitting in a seat or picking up an item. Its definition declares who can do it, what it costs, what it conflicts with and which Tags it applies. Its callbacks hold the behavior. The server runs every Action, whether a player or server code requests it.

## Generate it

Pick the recipe that matches how the Action ends:

| Recipe | Ends | Example |
| --- | --- | --- |
| `instant` | Right after `onStart` | Fireball, opening a door |
| `channel` | After `--duration` seconds | A two-second cast |
| `held` | When the player releases the input | Block, carrying an object |
| `toggle` | When the player presses the input again | Sitting in a seat, a stance |

```bash
npm run createAction -- --name Fireball --recipe instant --cost Mana=20 --requestable --yes --json
```

Declare the rest with flags, too:

- `--required-tag` and `--blocked-tag` for Tag gates.
- `--requirement` and `--cost` for Resource gates and prices.
- `--active-tag` and `--applied-tag` for Tags on the caster.
- `--lock` and `--interruptible-by` for conflicts.
- `--hook` for extra callback stubs.

Pass `--requestable` when players trigger the Action. See [action-input.md](action-input.md) for the request, its payload and its input binding.

For every flag, its syntax and default, and how to read the result, see [generators.md](generators.md#createaction).

## Fill in the callbacks

The generated module is a factory. KRF calls it once for each activation, so locals inside the factory belong to that one use of the Action:

```lua
function Fireball(): KRF.ActionDefinition
	return {
		id = "Fireball",
		visibility = "ClientVisible",
		requiredTags = FireballRequirements.requiredTags,
		blockedTags = FireballRequirements.blockedTags,
		resourceRequirements = FireballRequirements.resourceRequirements,
		costs = FireballRequirements.costs,
		onStart = function(context: KRF.ActionExecutionContext): ()
			launchFireball(context.actor, context.parameters)
			context:End()
		end,
	}
end
```

- The Tag gates, Resource requirements and costs come from a shared module, so the client can predict the cast from the same numbers. See [Keep start rules in one shared module](#keep-start-rules-in-one-shared-module).
- `context.actor` is the caster, and `context.parameters` is the request payload. See [action-input.md](action-input.md) for validating it.
- Returning from `onStart` doesn't end the Action. Call `context:End()` when it's done, or `context:Interrupt(reason)` to cancel it.
- `onStopRequested` runs when a Stop is requested, such as when a held input is released. It decides whether to end; a Stop doesn't end the Action by itself.
- Keep the factory free of side effects. KRF also calls it at startup to validate the definition.
- Put game-specific start rules in `onCanStart`, returning `false, reason` to reject.

## Give players access

`--auto-grant` gives the Action to every Actor. For an Action players earn, such as an unlocked spell or a door only some players can open, leave it off and grant it from a source the game names:

```lua
local actions = actor:GetController("ActionController") :: KRF.ActionController
local granted: boolean, reason: string? = actions:SetGrants("Class", { "Fireball", "Blink" })
```

Each call replaces that source's whole set. The Actor can use every Action granted by any source, so clearing the Class set doesn't remove an Action that equipment also grants. Removing a grant stops future uses but doesn't cancel one that's running.

## Gate and price the start

KRF checks everything before the Action starts: grant, Tag gates, Resource requirements, costs, `onCanStart` and locks. If any check fails, nothing is spent and no activation exists.

Put prices in `costs`, never in a `Spend` call inside a callback. KRF doesn't undo changes your callbacks make when a later check rejects the start. Costs are paid once when the Action starts and are never refunded.

Gates are checked only at the start. Declare `interruptingTags` when applying a status such as Stunned should cancel a running Action. See [Interrupt an Action](#interrupt-an-action).

## Keep start rules in one shared module

A player's client predicts their own casts, so it needs the same Tag gates, Resource requirements and costs the server checks. Write those four fields once, in a shared module named after the Action, and have both sides read it. Never type a cost or a Tag gate into the server definition and again into client code: the copies drift, and the client starts predicting casts the server rejects.

`createAction --requestable` writes that module for you, at `src/shared/ActionRequirements/<Name>.luau`, from the `--required-tag`, `--blocked-tag`, `--requirement` and `--cost` flags:

```lua
local FireballRequirements: KRF.ActionPredictionPolicy = {
	requiredTags = { "Grounded" },
	blockedTags = { "Stunned" },
	resourceRequirements = { Mana = { min = 30 } },
	costs = { Mana = 20 },
}

return FireballRequirements
```

The generated server definition requires it from `ReplicatedStorage.Shared.ActionRequirements` and reads all four fields, as the Fireball above does, and the generated client prediction policy passes the same module. To change a gate or a price later, edit only this module; a field you add here takes effect on both sides without touching either. See [presentation.md](presentation.md#predict-every-action-players-start) for the client side.

An Action only server code starts, without `--requestable`, has no client to predict for, so the generator keeps its fields inline. So does a game on a KRF version older than Action prediction.

Only the start rules belong in the module. `interruptingTags`, `activeTags`, `appliedTags`, locks and callbacks stay in the server definition.

## Put Tags on the caster

`activeTags` apply while the Action runs and are removed when it ends or is interrupted, such as Casting or Blocking. `appliedTags` outlive the Action and follow their own duration, such as a speed boost after a dash. Both apply only to the caster. To put a Tag on a target, see [tags.md](tags.md).

## Prevent conflicting Actions

Actions that share a lock name can't run at the same time:

```bash
npm run createAction -- --name Guard --recipe held --lock Stance --active-tag Blocking --interruptible-by Dodge --requestable --yes --json
```

A Dodge holding the `Stance` lock can now interrupt Guard, because Guard lists it in `--interruptible-by`. Without that, Dodge would be rejected while Guard runs.

The same Action can run several times at once unless a lock prevents it. Give an Action a lock when only one use should be active.

## Interrupt an Action

An interrupt cancels an Action before it finishes. Every interrupt carries a reason, and the Action finishes through `onInterrupt(context, reason)` instead of `onEnd`.

| Interrupted by | How | Reason |
| --- | --- | --- |
| A Tag added to its Actor | `--interrupting-tag` / `interruptingTags` on the running Action | `ActionInterruptingTagPresent:<tagId>` |
| The Action itself | `context:Interrupt(reason)` | Yours |
| Other server code | `actions:InterruptAction(sequenceId, reason)` | Yours |
| An incoming Action that takes its lock | `--interruptible-by` on the running Action | `ActionLockPreempted` |
| The player | `--allow-input-interrupt`, or leaving the game with `--on-disconnect Interrupt` | The input's reason |
| A failing callback | An error in `onStart`, or an error or yield in `onUpdate` | `ActionStartFailed`, `ActionUpdateFailed` |
| The Actor ending | Death, respawn or unregistering | `ActionControllerDestroyed` |

Declare `interruptingTags` to cancel an Action when a listed Tag is added to its Actor. Generate a channel with both start blocking and running interruption:

```bash
npm run createAction -- --name ChannelHeal --recipe held --blocked-tag Stunned --interrupting-tag Stunned --requestable --yes --json
```

The server definition keeps the interruption rule next to its lifecycle:

```lua
function ChannelHeal(): KRF.ActionDefinition
	return {
		id = "ChannelHeal",
		visibility = "ClientVisible",
		blockedTags = ChannelHealRequirements.blockedTags,
		interruptingTags = { "Stunned" },
		onStopRequested = function(context: KRF.ActionExecutionContext): ()
			context:End()
		end,
	}
end
```

From server gameplay, apply `tags:AddTag("Stunned")` to the target Actor's TagController. KRF interrupts every matching active instance on that Actor through the normal terminal lifecycle, including lock release, owned active Tag cleanup and replication. It disconnects the listener when the ActionController is destroyed.

`blockedTags` rejects a start while Stunned is already present. `interruptingTags` reacts only to additions while an instance is active: a pre-existing Tag or a refresh does not interrupt. Omitted and empty lists preserve existing behavior. `interruptibleBy` and `canBeInterruptedBy` govern lock preemption and cannot veto this explicit interruption. Activations started by an interruption callback are not included in the same addition's target snapshot.

For a custom rule beyond listed Tag additions, server code can call `InterruptAction` for each target sequence ID. Record those IDs from `OnActionStarted` and forget them on `OnActionEnded` and `OnActionInterrupted`.

Use `onInterrupt` for anything that should differ from a normal finish:

- Costs are never refunded. If an interrupted cast should give Mana back, `Restore` it in `onInterrupt`.
- Branch on `reason` when a stun and a player cancel should behave differently.
- Use `canBeInterruptedBy` to refuse a lock preemption at runtime, such as a cast that can't be interrupted in its last half second.

## Run work over time

`onUpdate(context, deltaTime)` runs up to 20 times a second while the Action is active. `deltaTime` is the real time since this activation's last update, so multiply rates by it. Use it for channels, drains and anything that scales with time.

Never yield in `onUpdate`, `onCanStart`, `onEnd` or `onInterrupt`. A yield or error in `onUpdate` interrupts the Action. Only `onStart` may wait, and KRF cancels it when the Action ends.

## Clean up what you start

KRF releases the Action's locks, active Tags and updates by itself. Anything else the Action starts, such as a spawned task, a connection or a projectile, is the game's to clean up. Do it in both `onEnd` and `onInterrupt`, since an activation finishes through exactly one of them. After any call that can run other gameplay, check `context:IsActive()` before continuing.

## Start Actions from server code

NPC behavior and other server code start Actions directly, through the same checks a player's request goes through:

```lua
local result: KRF.ActionRequestResult = actions:RequestAction("Fireball", { Direction = direction })

if not result.accepted then
	warn(`Fireball rejected: {result.reason}`)
end
```

`result.sequenceId` identifies that one activation for `RequestStop`, `EndAction` or `InterruptAction`. Each of those returns `(boolean, string?)`: success, or `false` and a reason such as `ActionInstanceNotActive`. In a spec, wrap the call in parentheses to assert on the first value alone: `expect((actions:RequestStop(sequenceId))).toBe(true)`.

## React to Actions

ActionController fires `OnActionStarted`, `OnActionEnded` and `OnActionInterrupted` with the Actor, Action ID and sequence ID, plus the reason for an interrupt. `OnActionGrantChanged` fires when access changes. Clients see running `ClientVisible` Actions through the Actor's ActionsView; see [client-views.md](client-views.md).

## Exact APIs

- [Actions guide](docs/actions/guide.md) and [Actions API](docs/actions/api.md): definition fields, callback contracts, cost formulas and rejection reasons.

## Related references

- [action-input.md](action-input.md) for player requests, payloads and keybinds.
- [resources.md](resources.md) for costs, cooldowns and charges.
- [tags.md](tags.md) for Tag gates and putting Tags on targets.
- [client-views.md](client-views.md) for showing running Actions in the client UI.
- [presentation.md](presentation.md) for cast visuals and predicting them.
