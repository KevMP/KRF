# Native movement checks

Run `npm run test:integration:movement` from the repository root with Roblox Studio
installed. The fixture uses the shared Studio launcher and reports a structured
pass/fail marker. Run logs stay under `build/movement-native/`.

The server creates a native R15 rig with `UseJumpPower = false`, registers it
through normal `Server.Init` and ActorRuntime startup, and measures physical
walking and jumping. A Tag halves WalkSpeed and reduces JumpPower; removing it
restores the resolved settings. Destroying MovementController restores the rig's
original settings, after which native walking and JumpHeight jumping must still
work. No Humanoid consumer installer or Property observer is replaced.

The unit suite covers assignment, modifier stacks and expiry, committed event
ordering, reentrant changes, non-Humanoid Actors and Actor cleanup/rollback. This
fixture adds physics checks that field assertions alone can't prove.
