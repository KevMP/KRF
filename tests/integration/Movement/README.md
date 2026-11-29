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

The same fixture also checks raw impulse mass dependence, continuous acceleration,
bounded target velocity and absolute root-position holds on an asymmetric welded
NPC assembly. It checks center-of-mass actuation for incidental torque, opposing
velocities, mixed influences and impulses under sustained controls, position
updates, collision with an anchored wall, momentum-preserving release and Actor
cleanup. MV1 Tag/Property updates are exercised while a hold is active.

Two actual clients each automatically own a welded player Character with fixed
topology and mass, placed well above the floor. Their Humanoids use PlatformStand
to isolate primitive physics from motor braking and avatar asset loading; the
earlier R15 checks exercise normal locomotion. Server-issued velocity, force and
position contributions must appear and take effect on that owning
client. A client-owned impulse must fail with the documented ownership reason;
an explicitly server-owned Character must gain the requested impulse velocity.
The server checks `GetNetworkOwner()` during sampling, then verifies actuator removal on the client
after unregister. The fixture's RemoteEvent only requests observations; it never
executes motion on the client or changes the production execution boundary.

Client-owned impulse delivery isn't supported by the initial server executor.
The regression check requires a clear rejection rather than reporting a known
no-op as success. The result includes per-player velocity drift after rejection
and the actual server-owned impulse delta. The fixture explicitly
changes ownership only to prove server impulse execution, then restores automatic
ownership. Production KRF preserves ownership. Client-owned impulse delivery is
deferred to the owner-client executor; this fixture doesn't claim to prove it.

Run this suite separately from `test:unit`: both runners use Studio plugins, and
simultaneous runs can attach the unit runner to the native fixture's place.
