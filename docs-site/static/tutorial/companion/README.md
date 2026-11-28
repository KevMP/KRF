# Cultivation tutorial companion

Use these files alongside the KRF docs tutorial. The `src` and `world` directories contain
the finished game, and `tests` contains its focused
combat and cultivation tests. The chapters say which files to copy at each step.

Start with the tutorial starter download. Replace its `src` directory with this
one, copy `world` over its existing `world` directory, and add these `tests` to
inspect the completed game. Keep the generated project configuration,
tool scripts, package manifests and starter tests. This source expects KRF at
`ReplicatedStorage.Packages.KRF` and the shared game modules at
`ReplicatedStorage.Shared`, as in the Full starter.

The tutorial starter is generated with `create-krf@0.2.0`. Run `npm install`. The starter
pins `kevmp/krf@=0.3.0` in Wally and `@kevmp/krf-tools@0.2.0` in npm. Keep the
generated `Packages` mapping; Wally installs the framework there. This companion
does not contain a copy of the framework.

The game uses R15 rigs. Its cast animation ID is in `src/shared/Techniques.luau`.
The editable visual recipes in `src/client/utils/TechniqueEffects.luau` create
ordinary Roblox particle and sound Instances using built-in content paths.
`AssetPreload` fetches the chosen content without delaying startup, and the cast
recipe uses `KRF.Animations.Play` for cached animation playback. Casts predict
cosmetic hit Hints from local target views; matching server Hints skip those
visuals, while separate server-only entries show confirmed damage numbers.

Both attacks are granted on each new character. Qi starts at 0. Hold F to meditate,
Q casts Flame Palm, E casts Frost Wave, and hold R with full Qi to advance.
Gamepad bindings use the same Action routes.

The supplied world already contains enemies with 200 Humanoid health. Attacks
and Burning call `Humanoid:TakeDamage`; there is no Health Resource. Defeated
enemies are replaced after three seconds. Chilled halves the movement Property
for four seconds. Character progression resets on respawn.
