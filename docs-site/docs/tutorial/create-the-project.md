---
title: Create a KRF project
sidebar_label: 0. Create a KRF project
sidebar_position: 1
description: Open the supplied KRF starter world and run it in Studio.
---

# Create a KRF project

You'll need Node.js 22.12 or later and Roblox Studio.

## Download the starter

Download and extract the [tutorial starter](../../static/tutorial/starter.zip). Its `my-game` folder is a Full project generated with `create-krf@0.2.0`, with an arena and enemies already placed in the world. The supplied world setup registers those enemies as Actors and replaces defeated rigs. You can focus on your character and abilities throughout the tutorial.

Install the tools and packages from the project folder:

```bash
cd my-game
npm install
```

## Run the game

```bash
npm run dev
```

The command will open `my-game.rbxl` in Studio and start Rojo. Open the Rojo plugin and click Connect. Keep the terminal running so Rojo can sync your code changes to Studio.

If the Rojo plugin is missing, run `rojo plugin install` from the project folder and restart Studio.

Press Play. The world should already contain three R15 enemies near the spawn, with normal Humanoid health bars. You should see `Energy 0/100` in the bottom-left corner. Hold F to increase Energy, then release F to stop.

## Use the companion files

The starter pins KRF `0.3.0` from Wally and `@kevmp/krf-tools@0.2.0` from npm. These releases include Presentation, Action prediction, `KRF.Animations` and `KRF.Assets`. Keep the generated package manifests and Rojo mappings.

The [companion download](../../static/tutorial/companion.zip) contains the tutorial's game code and effect recipes, without a second copy of KRF. Keep it beside your project and copy the files called out by each chapter. Its `src` and `world` directories are a complete reference snapshot of the finished game.

## Next

In [Gather Qi](./gather-qi.md), you'll replace the starter's Energy meter with Qi.
