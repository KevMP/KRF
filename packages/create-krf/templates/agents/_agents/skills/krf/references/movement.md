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

On unregister or explicit Controller destruction, KRF releases its observation and restores touched settings to their pre-attachment values if the original Humanoid remains attached to the bound Model. There are no public motion operations, movement events or client prediction APIs in this binding.

## Exact APIs

- [Movement guide](docs/movement/guide.md) and [Movement API](docs/movement/api.md): automatic attachment, field mapping and lifecycle.

## Related references

- [properties.md](properties.md) for base and resolved values.
- [tags.md](tags.md) for temporary modifiers.
- [actors-and-controllers.md](actors-and-controllers.md) for registration and respawn.
