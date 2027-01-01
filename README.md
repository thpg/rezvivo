# REZVIVO

<img src="rezvivo-osm-bckl/data/branding/rezvivo.png" alt="REZVIVO logo" width="104">

**Train, or simply explore the world in 3D.**

REZVIVO is an open-source app for indoor cycling and exploring OpenStreetMap in
3D. Train on your smart trainer, or choose a place on the map and walk, cycle or
fly using your keyboard. You can explore without a trainer or a prepared route.

**[▶ Watch on YouTube · 2:00](https://www.youtube.com/watch?v=B3DfuqVWruA)**

<a href="https://www.youtube.com/watch?v=B3DfuqVWruA"><img src="docs/screenshots/0.8.0-alpha.1/lighthouse-preview.webp" alt="Play the two-minute REZVIVO showcase on YouTube. A rider approaches the lighthouse on a coastal road." width="800"></a>

Terrain, roads, buildings, water and vegetation are generated from OSM and
elevation data, with map tiles loaded as you move. Handcrafted Dream Worlds and
interval workouts offer more ways to ride.
You can also train together on one screen with separate local rider profiles, devices
and ride records.

[Website](https://rezvivo.com) · [Features](#features) · [Videos](#videos) · [Screenshots](#screenshots) · [Download for Windows](https://rezvivo.com/download) · [Download for Android (experimental)](https://rezvivo.com/download#android) ·
[Report an issue on the website](https://rezvivo.com/feedback) or
[GitHub Issues](https://github.com/thpg/rezvivo/issues) · [License](LICENSE)

**Android 0.8.6-beta.2** improves close-up views on phones and tablets. It fixes dark stripes on riders’ skin and clothing that appeared on some mobile GPUs. [Android update](https://github.com/thpg/rezvivo/releases/tag/android-v0.8.6-beta.2)

## What's new in 0.8.6-beta.1

- **From the road to the water.** Ride a few metres into open water and your bike turns into a pedal catamaran. Keep pedalling to leave a wake. On shore, you’re back on the bike. Puddles and narrow streams won’t trigger the switch.
- **Smoother traffic.** Cars can pass a cyclist in a free lane going the same way. A rider at a junction no longer has to wait for a turning car stuck in the queue behind.
- **Ride stability.** Fixed a crash when the energy indicator beside the rear wheel first appeared after automatic braking.
- **Scenery.** Look for breaking waves in the shallows, distant coastal ridges, more varied birch trees and finer details in windows and on the road.

### Highlights from 0.8.5

When the game slows your rider on a tight bend or behind traffic, look just to the right of the rear wheel. A **battery** shows how much of your effort is stored. Blue arrows point up as you charge it. Green arrows point down as the stored energy helps you accelerate. The battery disappears when empty. On Windows, hover over your power reading to see the reserve in joules.

- **Ride preparation** now shows the current step, progress as a percentage and elapsed time on a larger panel.
- **City riding** looks steadier as you move the camera. The game prepares textures for distant windows and balconies as each tile loads. Nearby buildings retain their 3D details.
- **Moscow’s Garden Ring** has less flicker on the glass towers near the Yauza, the railings by the start and the walls of pedestrian underpasses. Your existing map tiles work with this update.

### Highlights from 0.8.4

Open **Routes → Real roads** and choose **Moscow — Garden Ring** for a 15.45 km loop through central Moscow. Ride past the street façades, through five tunnels and across two bridges over the Moskva River.

- **Android** starts with a lighter road surface shader and renders the 3D view at 50% of the screen width and height. The dashboard and menus stay at native resolution. Upgrades keep custom graphics settings. If your profile matches the old defaults exactly, it switches to the new scale once. You can change it under **Graphics**.
- **City riding** has smoother approaches to bridges, steadier shadows on façades and a camera that stays inside tunnels. Riders plan their path around traffic earlier at junctions.
- **Workouts** show the next gate 20 seconds before an interval change. The game uses your current effort, upcoming targets and the road gradient to predict where to place it.

### Highlights from 0.8.3

Open **History**, choose a ride and select **Ride charts**. Drag across a climb or an interval to zoom in. Move the cursor to compare power, heart rate, cadence and speed at the same instant. If you recorded a second power meter, you can see both readings and the difference between them. Charts are also available on your [ride page](https://rezvivo.com/me/rides).

- **Workouts.** Descents no longer override the trainer’s power target. A sensor dropout during a workout won’t switch you to keyboard power.
- **Riding in a group.** Riders anticipate crossing paths earlier, giving each other room before they reach a junction.
- **Roads.** The map generator handles roundabouts, traffic islands and railway crossings more accurately. Dirt roads blend into the verge, including at forks and in patchy snow.
- **Along the route.** Spectators turn and move more naturally. Nearby dogs stop at fences and give each other space.

### Highlights from 0.8.2

- Cars and cyclists now check for collisions along the curve of each lane. Riders can resume sooner when the way clears, and pedestrians with dogs make room earlier.
- On a steady stretch, riders can take a drink. Watch the right hand reach down, bring the bottle to the lips and return it to the cage. The pedals pause on both reaches while the wheels keep rolling. Trainer readings and recorded power stay unchanged.
- The cage sits lower and closer to the down tube. The rear stays curve around the tyre and meet the seat tube individually. The heel of each cycling shoe has a slimmer, rounder profile. The cleat and pedal positions are unchanged.
- Rider expressions, shoulders, elbows and knees move more naturally. Dogs have more defined muzzles and ears.
- In Anime mode, the translucent bottle stays visible against the sky.
- Android uses less memory when preparing crowds. This patch also fixes ground shading on affected devices and keeps the touch controls above the replay bar.

### Highlights from 0.8.1

- Spectators who stop on a slope to cheer no longer jerk between poses.
- The coastal pines and shrubs on Lighthouse Island have more natural outlines. Watch the branches against the evening sky as you approach the lighthouse.

[Watch Lighthouse Island from day to night](https://rezvivo.com/static/videos/0.8.1-alpha.1/lighthouse.mp4) · 0:34

### Highlights from 0.8.0

- **Start a ride from one screen.** Pick your route, workout, companions and time of day. The new route cards show a map or an illustration of the world you’re about to ride.
- **See the ride in Anime.** Try illustrated skies, stylized riders and cheering crowds. Switch between Anime, Fantasy and the natural look from Graphics.
- **Ride to the lighthouse.** Follow the stone wall around the headland, pass the coastal pines and watch the tower light up after sunset.
- **Meet dogs along the way.** Some walk beside their owners. Others wait at the roadside and run alongside the group.
- **Choose a camera shot.** Open Graphics and select Camera shots. Follow the wheels, ride alongside the group or watch the camera rise behind you. Automatic cuts can pick up spectators and dogs close to the riders.

<a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/start.png"><img src="docs/screenshots/0.8.0-alpha.1/start-preview.webp" alt="New start menu and ride setup" width="900"></a>

[More screenshots](#screenshots) · [Watch the rides](#videos) · [Release notes](https://github.com/thpg/rezvivo/releases/tag/v0.8.6-beta.1)

## Features

Train on a smart trainer or explore the world in 3D. This guide covers the current project, including map-making tools. REZVIVO is in beta. Platform-specific and experimental features are identified below.

Read the guide below or [browse all features on the website](https://rezvivo.com/#features).

<details>
<summary>Explore real and imagined worlds</summary>

1. **Free exploration.** Choose a point on the map and cycle, walk, run or fly freely. You do
    not need a prepared route, a trainer or an account to explore. Switch between travel modes
    within the scene.

2. **The real world in 3D.** Terrain, roads, buildings, bridges, tunnels, water and vegetation
    are generated from OpenStreetMap and elevation data. Nearby areas load as you move. A vector
    map, globe, place search, start-point selection and an in-ride mini-map help you find your
    way.

3. **Routes.** Import FIT and GPX files, create routes on the map, keep a personal library or
    choose from a server catalogue that checks for updates. Prepare routes in advance and check
    their cached data. A fresh installation offers Krylatskoye Island and the Moscow Garden Ring.
    REZVIVO remembers your last choice.

4. **Dream Worlds.** Ride and explore a castle island, Lighthouse Island with its coastal pines and stone sea wall, a forested mountain,
    a futuristic district, a red canyon or Demo-world, an environment showcase. You can also
    create your own Dream Worlds with an AI agent.

</details>

<details>
<summary>Train and track your progress</summary>

5. **Trainers and sensors.** Connect smart trainers and power, cadence, speed and heart-rate
    sensors through Bluetooth LE, or ANT+ on a PC with a compatible adapter. Choose separate
    sources for each metric and trainer control, with automatic discovery and connection.
    Compatibility depends on the device protocol.

6. **Bicycle controls.** Real power drives the bicycle when using a trainer. Without one,
    keyboard controls set effort and braking. Elite STERZO Smart steering and gamepad input
    support direction changes in free exploration and lane changes on routes. Android also has
    on-screen controls.

7. **Virtual shifting.** Shift virtual gears using Zwift Click, Play or Ride controllers,
    [OpenBikeControl BLE controllers and bridges](docs/openbikecontrol.md),
    on-screen buttons, or Page Up / Page Down. The ride panel shows the current gear or ERG mode.
    Enabled by default, with an option to turn it off in device settings. Requires a compatible
    controllable trainer; the calculated-resistance mode also needs live cadence. Experimental
    support: not every controller, trainer and firmware combination has been tested.

8. **Cycling physics and resistance.** Speed responds to power, mass, gradient and resistance,
    with coasting and braking. A smart trainer reproduces the gradient or holds a workout power
    target. Adjustable gradient sensitivity changes trainer resistance without altering measured
    power in the motion calculation. FIT routes can use a prepared load profile from the
    recording.

9. **Interval workouts.** Choose original built-in workouts or start intervals during an
    ordinary ride. The workout panel shows the profile, target, remaining time and progress.
    Pause, resume, skip an interval, restart or adjust the reference power by ±5 W while
    training. Keyboard power is disabled while a workout is active.

10. **Automatic workout cues.** Start and resume by pedalling. Workouts pause after 5 seconds
    without pedalling, or 15 seconds in recovery and free-ride sections. Coloured gates appear
    20 seconds before interval changes, with audio cues and a countdown.

11. **Workout editor.** Create and edit workouts, import and save ZWO files. Combine warm-ups,
    cool-downs, steady efforts, power ramps, repeated intervals and free-ride sections. Set
    durations, power targets, cadence guidance and text prompts.

12. **Workout-only mode.** Run intervals without loading a 3D map. A small vertical window lets
    you train while watching a film, using a browser or working in another application. Its
    always-on-top setting is optional.

13. **Schedule and Intervals.icu.** Sync your training calendar, get a prompt for today's
    workout, retrieve routes and automatically upload completed smart-trainer sessions. Uploads
    run in the background and retry when needed. Simulations are excluded from real workout
    uploads.

14. **Metrics and ride recording.** Track power, heart rate, cadence, speed, gradient, time,
    distance, elevation gain, work and TSS. Configure FTP and training zones. Keep ride history
    and FIT recordings, with saved state for recovery after interruptions. Manual controls and
    simulation are kept separate from real training measurements. Open **Ride charts** in a
    saved activity to inspect an interval and compare both power meters when available.

</details>

<details>
<summary>Ride together and make it yours</summary>

15. **Several local riders.** Train together with up to eight riders on one screen. Each has
    their own avatar, bicycle, name, devices, account or guest profile and separate ride records,
    including when several participants are guests. Device assignments are remembered and
    exclusive to one rider; several power meters can be compared for that rider. Adaptive
    panels use bicycle colours. The camera shares the view when riders are close and alternates
    between individual views as they spread out. Simultaneous use of multiple physical trainers
    still needs field testing; device routing has been checked with simulated devices.

16. **Group rides.** Create a room, invite a friend or join with a code and see other
    participants in the same scene. Ready-made real-world routes have shared rooms that eligible
    smart-trainer rides join automatically.

17. **Bot companions.** Ride with cyclists of different strengths from a fixed character
    catalogue, with up to three local bots visible at once. They catch up, overtake, attack,
    tire, follow wheels and take turns at the front. Companions can wait for you; oncoming and
    crossing cyclists, glances and a helping-hand gesture add activity.

18. **Body and appearance.** Adjust a shared parametric body: height, weight, fat and muscle
    balance, leg and arm lengths, pelvis and shoulder widths, waist, thighs and calves. Choose
    skin, hair and equipment colours, preview hairstyles including ponytails, braids and
    dreadlocks, and add facial hair. Wear a helmet, bandana, cycling cap or no headwear.

19. **Clothing.** Choose cycling jerseys and bib shorts, T-shirts, sweatshirts, trousers, jeans,
    jackets, coats and raincoats, with footwear, everyday headwear and colours. Fabric
    materials, seams, folds and animated loose clothing are supported. The in-game wardrobe
    works across travel modes.

20. **Bicycles and bike fitting.** Parametric bicycles include road, mountain and fixed-gear
    options. Choose a model and frame size, then adjust the saddle, stem and spacers, or use
    automatic bike fit for your avatar's measurements. Hand and foot positions follow bicycle
    geometry. Bots also receive individual fitting.

21. **Character animation.** Seated and standing pedalling, sustained high-power attacking
    poses, starts, stops and waiting. Pelvis, back, shoulders, arms and head take part, with
    breathing, effort expressions and small posture and grip changes. Walking, running,
    soft-tissue, hair and clothing motion, drift and stationary bicycle-turn animations are included.
    Look out for dogs on walks or running beside the riders.

</details>

<details>
<summary>Cameras, simulation and AI</summary>

22. **Cameras and capture.** Choose **Graphics → Camera shots** for side views, portraits,
    the wheels, nearby spectators and dogs, or a rising rear view. You can let the
    camera switch automatically or move it freely. Save screenshots or record a 30 fps
    MP4. A virtual clock keeps the recorded motion evenly timed even when a frame
    takes longer to render.

23. **FIT ride simulation.** Explore without sensors by replaying recorded power and cadence.
    Speed up, slow down, pause or rewind. Rewinding restores participant positions and recorded
    camera states. Simulation is also available to local profiles.

24. **In-app AI assistant.** Chat with a separately connected external agent through MCP. It can
    navigate the interface, start rides and workouts, change workout settings and follow live
    sensor and interval data. English and Russian voice input and spoken replies are available;
    speech recognition can run locally.

25. **Map refinement from photos and video.** An agent can match imagery to OSM objects and
    refine buildings, roofs, façades, windows, entrances, archways and decoration, as well as
    roads, pavements, vegetation and street objects. Observations persist as tile knowledge for
    later generation. This prepares specific areas; it does not automatically reconstruct the
    entire map on every ride.

</details>

<details>
<summary>Scenery, graphics and sound</summary>

26. **Detailed environments.** Procedural asphalt, concrete, dirt, grass and rock materials,
    with tree, shrub and grass species from different regions. Architectural components add
    variety to buildings, alongside streetlights, fences, steps, signs, water and puddles.

27. **Graphics and performance settings.** Choose the natural look, Anime or Fantasy.
    In Fantasy, light responds to your power and cadence. Adjust the renderer, frame
    limit, anti-aliasing, shadows and scene detail. Auto suggests settings based on
    trial rendering and GPU information. RTX shadows, RTX Screen and reflections
    require compatible hardware.

28. **Sound.** Environmental ambience, wind, bicycle and road-impact sounds, workout cues and
    interface clicks, with separate volume controls for each group.

29. **Caching and connectivity.** Compressed binary tile caches, reuse of downloaded source data
    and photos, advance route preparation, cache-size reporting and clearing. Loading shows
    actual work stages and server request status. Prepared data lets you revisit places without
    downloading and generating everything again. Vegetation preparation speed and adaptation to
    frame rate are configurable.

</details>

<details>
<summary>Platforms, tools and open source</summary>

30. **Profiles, platforms and maintenance.** Use a local profile without an account, save
    preferences and personal settings, and choose a UI language. The light menu and device
    tiles adapt to screen size.
    Development is on PC (Windows x86-64), and an Android build has been successfully tested.
    Castle Game Engine supports Windows, Linux, macOS, FreeBSD, Android, iOS, web browsers
    (WebAssembly/WebGL), Raspberry Pi and Pine64 (Linux on ARM), and Nintendo Switch. For
    REZVIVO, the other platforms are possible in theory and still require porting and
    validation. Nintendo Switch also requires approved Nintendo developer access and the
    engine's separate console integration. Update checks, installer downloads, diagnostic crash
    reports and feedback tools are included. See [CGE platform
    support](https://castle-engine.io/features).

31. **Tools for creators and developers.** OSM3D Studio and tree, avatar, anatomy and bicycle
    editors support scene preparation. Compare source photos with matching 3D views, build and
    rebuild tiles, automate through MCP and inspect CPU/GPU timings and render statistics.
    Development experiments include mesh shaders for part of the conifer rendering; they are not
    the required default renderer.

32. **Open source.** REZVIVO is published on GitHub under GPL-3.0-or-later. Explore the code,
    build and modify the application, contribute improvements or help test it.

</details>

Built with Free Pascal and Castle Game Engine, REZVIVO is in **beta**.
Development is on **PC (Windows x86-64)**, and an **Android build has been
successfully tested**. The other CGE platforms listed above remain theoretical
porting targets for REZVIVO and still need adaptation and validation. Graphics
performance and device compatibility are still being refined.
For the ready-to-use application, visit the [download page](https://rezvivo.com/download).
The [experimental Android APK](https://rezvivo.com/download#android) supports
portrait and landscape layouts and is still being refined across devices.

## Looking for a Zwift alternative?

REZVIVO combines indoor cycling workouts with free exploration of OpenStreetMap
in 3D. It may suit you if you want to choose a starting point, follow a route or
explore on foot, by bike or in free flight. It is an **open-source beta**.
Graphics, device compatibility and features are still being refined.

These apps share parts of the indoor cycling space, with different approaches:

| App | What its official site describes |
| --- | --- |
| [Zwift](https://www.zwift.com/eu/about/app) | Virtual worlds, structured workouts, social rides and racing. |
| [MyWhoosh](https://www.mywhoosh.com/) | Virtual cycling routes, training plans, group rides and racing events. |
| [TrainingPeaks Virtual](https://www.trainingpeaks.com/virtual/) | Cycling within the TrainingPeaks ecosystem, workout sync, group rides and GPXplore for imported real-world routes. |
| [ROUVY](https://rouvy.com/) | Cycling on filmed real-world routes, training and group rides. |
| [TrainerRoad](https://www.trainerroad.com/) | Personalized cycling plans and workouts that adapt to training history and progress. |

REZVIVO's focus is a navigable 3D world generated from map and elevation data,
alongside smart-trainer intervals and Dream Worlds. Compare the features and
hardware support you need; an alternative is not a promise of feature parity.
The links above are official sources, checked on **2026-10-13**.

**Will my equipment work?** Support in another app does not guarantee support in
REZVIVO. Compatibility depends on the device, protocol, firmware and platform.
Check the [current download information](https://rezvivo.com/download) and try
your setup before relying on it for a workout. You can also explore with your
keyboard, without an account or a smart trainer.

**Are the apps connected?** REZVIVO is an independent project, not affiliated
with or endorsed by the products listed above. Names belong to their respective
owners. This comparison does not imply shared accounts, workout synchronization
or route transfers between apps.

[Compare indoor cycling apps on the website](https://rezvivo.com/#indoor-cycling-alternatives).
Related topics: [zwift-alternative](https://github.com/topics/zwift-alternative),
[indoor-cycling](https://github.com/topics/indoor-cycling),
[openstreetmap](https://github.com/topics/openstreetmap).

## Videos

**Lighthouse Island from day to night** was recorded in **0.8.1-alpha.1**. The other clips show earlier versions.
Select a preview to watch in your browser or use the GitHub link below it to download the MP4.

<table>
  <tr>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.8.0-alpha.1/anime.mp4"><img src="docs/videos/0.8.0-alpha.1/anime-poster.webp" alt="A ride in Anime style" width="440"></a><br>
      A ride in Anime style · 0:31<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.8.0-alpha.1/rezvivo-anime.mp4">Download on GitHub</a>
    </td>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.8.0-alpha.1/dogs.mp4"><img src="docs/videos/0.8.0-alpha.1/dogs-poster.webp" alt="Dogs on walks and in pursuit" width="440"></a><br>
      Dogs on walks and in pursuit · 0:22<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.8.0-alpha.1/rezvivo-dogs.mp4">Download on GitHub</a>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.8.1-alpha.1/lighthouse.mp4"><img src="docs/videos/0.8.1-alpha.1/lighthouse-poster.webp" alt="Lighthouse Island from day to night" width="440"></a><br>
      Lighthouse Island from day to night · 0:34<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.8.1-alpha.1/rezvivo-lighthouse.mp4">Download on GitHub</a>
    </td>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.8.0-alpha.1/city-ride.mp4"><img src="docs/videos/0.8.0-alpha.1/city-ride-poster.webp" alt="New camera angles in Krylatskoye" width="440"></a><br>
      New camera angles in Krylatskoye · 0:35<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.8.0-alpha.1/rezvivo-city-ride.mp4">Download on GitHub</a>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.8.0-alpha.1/winter-camera.mp4"><img src="docs/videos/0.8.0-alpha.1/winter-camera-poster.webp" alt="A rising view of the snowy Fontanka" width="440"></a><br>
      A rising view of the snowy Fontanka · 0:20<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.8.0-alpha.1/rezvivo-winter-camera.mp4">Download on GitHub</a>
    </td>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.7.3-alpha.1/fantasy.mp4"><img src="docs/videos/0.7.3-alpha.1/fantasy-poster.webp" alt="Fantasy in Krylatskoye, Moscow" width="440"></a><br>
      Fantasy in Krylatskoye, Moscow · 1:00<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.7.3-alpha.1/rezvivo-fantasy.mp4">Download on GitHub</a>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.7.1-alpha.1/evening-lights.mp4?v=91f4cd2a44b0"><img src="docs/videos/0.7.1-alpha.1/evening-lights-poster.webp" alt="Evening lights on the Fontanka, Saint Petersburg" width="440"></a><br>
      Evening lights on the Fontanka, Saint Petersburg · 1:53<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.7.1-alpha.1/rezvivo-evening-lights.mp4">Download on GitHub</a>
    </td>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.7.1-alpha.1/winter-ride.mp4?v=7de0224d5893"><img src="docs/videos/0.7.1-alpha.1/winter-ride-poster.webp" alt="A winter morning in the Engadin, Switzerland" width="440"></a><br>
      A winter morning in the Engadin, Switzerland · 1:53<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.7.1-alpha.1/rezvivo-winter-ride.mp4">Download on GitHub</a>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.7.1-alpha.1/pine-forest.mp4"><img src="docs/videos/0.7.1-alpha.1/pine-forest-poster.webp" alt="Play: riding through a pine forest" width="440"></a><br>
      Riding through a pine forest · 1:01<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.7.1-alpha.1/rezvivo-pine-forest.mp4">Download on GitHub</a>
    </td>
    <td align="center" width="50%">
      <a href="https://rezvivo.com/static/videos/0.7.1-alpha.1/birch-road.mp4"><img src="docs/videos/0.7.1-alpha.1/birch-road-poster.webp" alt="Play: a road among birch trees" width="440"></a><br>
      A road among birch trees · 0:50<br>
      <a href="https://github.com/thpg/rezvivo/releases/download/v0.7.1-alpha.1/rezvivo-birch-road.mp4">Download on GitHub</a>
    </td>
  </tr>
</table>

## Screenshots

The first two shots show the new start menu and route selector. Select a preview to open
the full-size screenshot from **0.8.0-alpha.1**.

<table>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/start.png"><img src="docs/screenshots/0.8.0-alpha.1/start-preview.webp" alt="New start menu and ride setup" width="440"></a><br>
      New start menu and ride setup
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/routes.png"><img src="docs/screenshots/0.8.0-alpha.1/routes-preview.webp" alt="Choosing a route or a game world" width="440"></a><br>
      Choosing a route or a game world
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/anime.png"><img src="docs/screenshots/0.8.0-alpha.1/anime-preview.webp" alt="A cyclist in Anime style" width="440"></a><br>
      A cyclist in Anime style
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/lighthouse.png"><img src="docs/screenshots/0.8.0-alpha.1/lighthouse-preview.webp" alt="The coast road to the lighthouse" width="440"></a><br>
      The coast road to the lighthouse
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/dogs.png"><img src="docs/screenshots/0.8.0-alpha.1/dogs-preview.webp" alt="A dog beside the road" width="440"></a><br>
      A dog beside the road
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/group.png"><img src="docs/screenshots/0.8.0-alpha.1/group-preview.webp" alt="A group ride in Krylatskoye" width="440"></a><br>
      A group ride in Krylatskoye
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/cameras.png"><img src="docs/screenshots/0.8.0-alpha.1/cameras-preview.webp" alt="Camera controls during a ride" width="440"></a><br>
      Camera controls during a ride
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/coast.png"><img src="docs/screenshots/0.8.0-alpha.1/coast-preview.webp" alt="Evening on the coast" width="440"></a><br>
      Evening on the coast
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/fantasy.png"><img src="docs/screenshots/0.8.0-alpha.1/fantasy-preview.webp" alt="Fantasy on Lighthouse Island" width="440"></a><br>
      Fantasy on Lighthouse Island
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/snow.png"><img src="docs/screenshots/0.8.0-alpha.1/snow-preview.webp" alt="The Fontanka embankment in winter" width="440"></a><br>
      The Fontanka embankment in winter
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/workouts.png"><img src="docs/screenshots/0.8.0-alpha.1/workouts-preview.webp" alt="Interval workout library" width="440"></a><br>
      Interval workout library
    </td>
    <td align="center" width="50%">
      <a href="https://media.githubusercontent.com/media/thpg/rezvivo/main/docs/screenshots/0.8.0-alpha.1/bikefit.png"><img src="docs/screenshots/0.8.0-alpha.1/bikefit-preview.webp" alt="Rider and bicycle fitting" width="440"></a><br>
      Rider and bicycle fitting
    </td>
  </tr>
</table>

## Build from source

Requirements: **Free Pascal 3.2.2 for Windows x86-64** (including `windres.exe`
and `cpp.exe`), PowerShell 5.1 or later, and Git with [Git LFS](https://git-lfs.com/).
A suitable FPC installation is included with Lazarus.

After the one-time source and engine setup below, compile the Pascal application
from the repository root:

```powershell
powershell -File rezvivo-osm-bckl/build-performance-release.ps1 `
  -EngineRoot "$PWD/../rezvivo-dependencies/cge" `
  -Compiler "C:/tools/fpc/3.2.2/bin/x86_64-win64/fpc.exe"
```

Replace the compiler path with your installation. The script invokes `fpc.exe`
to compile the game and CGE, and `windres.exe` to embed the version and icon.

<details>
<summary>First-time source and CGE setup</summary>

Run these commands once in PowerShell. Use a new directory for CGE:

```powershell
git lfs install
git clone https://github.com/thpg/rezvivo.git
cd rezvivo
git lfs pull

$engine = "$PWD/../rezvivo-dependencies/cge"
$lock = Get-Content dependencies/engine.json -Raw | ConvertFrom-Json
git init $engine
git -C $engine config core.autocrlf false
git -C $engine remote add origin $lock.repository
git -C $engine sparse-checkout init --cone
git -C $engine sparse-checkout set src doc/licenses tools packages
git -C $engine fetch --depth=1 --filter=blob:none origin $lock.commit
git -C $engine checkout --detach FETCH_HEAD
```

This checks out the pinned revision of the [`rezvivo` branch in our CGE fork](https://github.com/thpg/castle-engine/tree/rezvivo),
as recorded in [the dependency lock](dependencies/engine.json). Our engine changes
are already committed; there is no separate patch to apply. The engine stays in the sibling
`rezvivo-dependencies/cge` directory, outside this repository.

</details>

To edit `.castle-user-interface` designs, use Lazarus and the CGE editor from
this pinned engine. Open `rezvivo-osm-bckl/CastleEngineManifest.xml` and choose
**Project → Restart Editor (With Custom Components)**. The manifest declares
`GameMenuTheme`, `GameEnemy` and `Osm3dImpostorCache` as `editor_units`, including
the `TMenuButton` and `TOsmImpostorViewport` classes used by the UI designs.
Configure the Lazarus path in the editor's
preferences if it cannot find `lazbuild`.

The executable is written to `rezvivo-osm-bckl/third_person_navigation.exe`.
Keep `data` beside it. Runtime DLLs are supplied separately;
[dependencies/runtime.json](dependencies/runtime.json) lists the expected files,
observed versions, hashes and upstream sources. Compilation does not require
those DLLs, but running and packaging the client does.

Offline voice input uses the optional Vosk runtime and small English/Russian models.
Restore them with `powershell -File rezvivo-osm-bckl/tools/prepare-speech-assets.ps1`.
The Windows installer includes them; Git contains the upstream URLs, checksums
and license notices in [data/speech/assets.json](rezvivo-osm-bckl/data/speech/assets.json).

Offline 30 fps MP4 recording uses a separate FFmpeg process. Restore the pinned
desktop encoder with `powershell -File rezvivo-osm-bckl/tools/prepare-video-encoder.ps1`.
The Windows installer includes it; source and license references are in
[tools/video/NOTICE.txt](rezvivo-osm-bckl/tools/video/NOTICE.txt).

The optional RTX backend has its source in [Osm3d/rtx](Osm3d/rtx). To build it,
install the Visual C++ x64 build tools and a Vulkan SDK shader compiler, then add
`-BuildRtx -Glslang "C:/VulkanSDK/<version>/Bin/glslangValidator.exe"` to the build
command above. Its script fetches the pinned Khronos headers and copies the DLL
and compiled shaders beside the game. The regular Pascal build uses raster
rendering when the RTX backend is unavailable.

Review the [distribution notes](PUBLICATION.md) before redistributing a binary package.

Android has independent release metadata in `rezvivo-osm-bckl/release-android.json`.
Desktop metadata remains in `release.json`; the generated `GameBuildInfo` unit
selects the matching version for the target platform.
For the experimental Android package, pass `--public-trial` to
`rezvivo-osm-bckl/tools/build-android.py` to disable app and native debugging
while keeping the configured trial signing key.

## Repository layout

| Directory | Contents |
| --- | --- |
| `rezvivo-osm-bckl/code` | Game, menus, rides, workouts, devices and client services |
| `rezvivo-osm-bckl/data` | Runtime assets selected by the installer |
| `Bikeparametric` | Shared bicycle, rider, pose and animation code |
| `Osm3d` | World generation, rendering, terrain, roads, vegetation and tile caching |
| `tree-editor/core`, `tree-editor/render` | Vegetation modules used by the game |
| `Mcp` | Diagnostic interface modules |
| `dependencies` | Pinned CGE fork, dependency versions and asset provenance |
| `tools`, `.github` | Source checks and continuous integration |

This repository contains the game and the shared modules needed to build it.
Standalone editor applications and server deployment code are separate.
The seven included workouts are original REZVIVO workouts.

## Contributing

Report bugs and suggest improvements through the
[website feedback form](https://rezvivo.com/feedback) or
[GitHub Issues](https://github.com/thpg/rezvivo/issues).
For rendering issues, include the game version, GPU, graphics settings and the
route or Dream World involved. Review attached logs for personal information.

Automated publication checks validate the file allowlist and runtime asset hashes,
inspect model metadata and run Gitleaks. Update `dependencies/files.json` when adding
reviewed source files and `dependencies/assets.json` when changing packaged assets.
CI also checks Git history for secrets. No automatic deployment jobs are included.

## License and third-party content

REZVIVO-owned source code and original assets are licensed under
**GPL-3.0-or-later**: GNU General Public License version 3, or, at your option,
any later version. See [LICENSE](LICENSE).

Third-party components retain their own licenses and attribution.
See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md),
[the asset inventory](dependencies/assets.json) and
[the open provenance and binary-distribution review](PUBLICATION.md).
An entry marked `REVIEW` is not a declaration that its rights have been cleared.
Downloaded OpenStreetMap data remains subject to its own attribution and license.
