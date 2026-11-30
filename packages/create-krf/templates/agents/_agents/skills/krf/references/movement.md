# Movement

For a slow, sprint or jump-strength buff, use the built-in `WalkSpeed` and `JumpPower` Properties. MovementController applies their resolved values to the Actor's Humanoid automatically. Roblox still handles walking and jumping.

## Change settings through Properties and Tags

Use `PropertyController:SetBaseProperty` for lasting stat changes and Tag modifiers for temporary effects. Generate a slow with:

```bash
npm run createTag -- --name Slowed --duration 3 --duplicate-behavior Refresh --property WalkSpeed:multiply=0.5 --yes --json
```

Include the generated definition in the server Tag catalog and apply it with `TagController:AddTag("Slowed")`. MovementController updates the Humanoid before public Property and Tag notifications. Removing or expiring the Tag recomputes the resolved value and applies it again. Tag names have no built-in movement meaning; gate Actions separately when a status should prevent abilities.

Don't generate or register MovementController yourself. `Server.Init` supplies it, and Actor registration attaches it after PropertyController has received initial Actor overrides. Don't add another writer or observer for the same Humanoid fields. Direct Humanoid writes bypass the supported contract and aren't monitored or policed.

## Respect the binding lifetime

WalkSpeed defaults to 16 and JumpPower to 50. Game Property definitions may override them. If `autoAssign = false` leaves a Property unassigned, its Humanoid field stays untouched until assignment. JumpPower application enables `UseJumpPower`; JumpHeight isn't supported.

Actors without Humanoids remain valid. MovementController doesn't create a Humanoid or bind a replacement during the Actor's lifetime. Register each respawn as a new Actor.

On unregister or explicit Controller destruction, KRF releases its observation and restores touched settings to their pre-attachment values if the original Humanoid remains attached to the bound Model.

## Launch, steer, push or hold an Actor

Retrieve `actor:GetController("MovementController") :: KRF.MovementController` on the server. Choose the operation by physical intent:

| Need | API | Ownership |
| --- | --- | --- |
| Instant knockback/launch | `ApplyImpulse(worldImpulse)` | One raw physical impulse, no handle |
| Maintain a velocity | `TargetVelocity({ velocity = worldVelocity, maxForce = limit })` | Independent `VelocityMotionHandle` |
| Apply continuing force | `ApplyForce({ force = worldForce })` | Independent `ForceMotionHandle` |
| Drive/hold the root at a point | `HoldPosition({ position = worldPoint, maxForce = limit })` | Independent `PositionMotionHandle` |

Creation returns `handle, nil` or `nil, reason`. Explicitly type returned handles as `KRF.VelocityMotionHandle?`, `KRF.ForceMotionHandle?` or `KRF.PositionMotionHandle?`, including in documentation examples. Check for a missing handle before using it; the check narrows away `nil`. Impulse and handle `Update(patch)` return `true, nil` or `false, reason`. Handle failure at the relevant gameplay boundary. Keep examples focused on the movement behavior; don't wrap routine calls in assertions. Updates merge only that handle's supplied fields; invalid updates preserve its existing configuration. `Release()` is idempotent and doesn't reset momentum. A released handle cannot reactivate.

All vectors are finite world-space `Vector3` values. Impulse has raw mass-times-velocity units: use `root.AssemblyMass * desiredVelocityChange` when you want a mass-independent launch. Velocity is studs/second; force uses Roblox force units. Velocity/position require a positive finite total-magnitude `maxForce`. Position optionally accepts positive finite `maxVelocity` (default 100 studs/second) and `responsiveness` in 5-200 (default 10). No automatic gravity compensation or lifetime is inferred.

At the first successful operation KRF binds the direct HumanoidRootPart for a Model with a direct Humanoid, otherwise its explicitly designated PrimaryPart. Failed or rejected operations don't commit the initial binding; repair or replace the designated root and retry. Position means that root's origin, not the Model pivot or another Actor. Only its movable assembly is affected; disconnected parts aren't implicitly included. Missing/anchored/unusable roots fail while the Actor remains valid. After binding, root/assembly loss permanently retires motion and removes active constraints by the next simulation step; changing PrimaryPart doesn't retarget it. Register a replacement Actor for a replacement assembly.

Multiple handles of every kind coexist physically, including opposing velocity/position goals. Target velocities aren't summed and KRF doesn't choose priorities or cancel another influence. Stronger holds may resist knockback even though the impulse was issued. Use separate world-position holds for an attacker and victim; the game chooses both targets and their sequencing. Don't implement a second motion Controller, anchor/weld Actors together, teleport them, or overwrite assembly velocity as a substitute.

Consumers release handles at their own gameplay boundary. In an Action factory, keep each activation's handles in its private closure and release them explicitly from `onEnd` and `onInterrupt`; see [actions.md](actions.md). Finishing an Action without release intentionally leaves motion active. KRF supplies safety cleanup on Controller/Actor/assembly teardown only. Failed setup after creating one handle must release it before returning an error.

`GetActiveMotions()` returns frozen historical value snapshots in creation order with `id`, `kind` and applicable settings. It exposes no actuators or replicated Motion view. Physical calls initially execute from the server under Roblox network ownership, including player Characters. They aren't a movement security model or automatic client prediction. Owner-client motion execution/prediction is separate planned work; don't add game remotes or another executor to imitate it.

`ApplyImpulse` currently requires a server-owned assembly. Native server impulses didn't reach client-owned Characters under either automatic or manually assigned ownership, so KRF returns `false, "MotionImpulseRequiresServerOwnership"` before issuing one. Sustained constraints still work on owner clients. Read the API's execution-boundary notes before choosing ownership in game code; KRF doesn't transfer it to work around this limitation. The planned owner-client executor removes the player impulse restriction while preserving server-authoring methods.

## Exact APIs

- [Movement guide](docs/movement/guide.md): knockback, updated velocity/force, separate attacker/victim holds and explicit Action cleanup examples.
- [Movement API](docs/movement/api.md): configuration types, signatures, physical units, exact root selection, composition, snapshots, lifetime and stable failure reasons.

## Related references

- [properties.md](properties.md) for base and resolved values.
- [tags.md](tags.md) for temporary modifiers.
- [actors-and-controllers.md](actors-and-controllers.md) for registration and respawn.
