# Which rendering stack draws the orb?

Research for the decision ticket "Which rendering stack draws the orb?". Gathered 2026-11-14 from developer.apple.com documentation, WWDC session pages, Apple release notes and Apple staff answers on the Developer Forums.

**Recommendation: raw Metal in an `MTKView`.** RealityKit comes second. SceneKit is ruled out. The reasons are at the end.

## What the orb asks of a renderer

From [GLOSSARY.md](../../GLOSSARY.md):

- one sphere, rotating, with spikes, **peaks** and **valleys** at each session's **anchor**, plus a continuous **warble**. All of this is per-vertex displacement, best done on the GPU.
- motion that encodes live state: a twitching peak (waiting), a rippling valley (working), still marks (done). **Erosion** is a slow change to mark heights.
- one semi-matte orange material, and one small Anthropic-red **pin** mesh.
- a borderless, transparent window, so everything outside the orb shows the desktop.
- the app runs all day on laptops, so its idle and battery cost matters more than visual richness.

## SceneKit's status today

- At WWDC25 (session 288, "Bring your SceneKit project to RealityKit"), Apple said: "this year Apple is officially deprecating SceneKit across all platforms. … This is a soft deprecation, meaning that existing applications that use SceneKit will continue to work. However, if you're planning a new app or a significant update, SceneKit is not recommended." Also: "SceneKit is now entering maintenance mode. Apple will only fix critical bugs, so don't expect new features or optimizations", and "there's no plan to hard deprecate SceneKit, and Apple will give developers ample notice if this ever were to change." ([WWDC25 288](https://developer.apple.com/videos/play/wwdc2025/288/))
- Apple's migration article repeats this. SceneKit is "unlikely to gain new capabilities", and "general bug fixes or performance optimizations are unlikely". For "any project with a long-term vision", Apple says to migrate to RealityKit. ([Bringing your SceneKit projects to RealityKit](https://developer.apple.com/documentation/realitykit/bringing-your-scenekit-projects-to-realitykit))
- An Apple DTS engineer confirmed on the forums (August 2025, with a follow-up in April 2026) that there is still **no date for hard deprecation**, and that removal "will be announced with ample warning". ([forum thread 795520](https://developer.apple.com/forums/thread/795520))
- In the documentation as it stands now, SceneKit symbols carry an end version: `SCNView` is listed as "macOS 10.8 – 26.0", and so are `SCNShadable.shaderModifiers` and `SCNView.backgroundColor` ([SCNView](https://developer.apple.com/tutorials/data/documentation/scenekit/scnview.md), [shaderModifiers](https://developer.apple.com/documentation/scenekit/scnshadable/shadermodifiers.md), [backgroundColor](https://developer.apple.com/documentation/scenekit/scnview/backgroundcolor.md)). Apple's docs show deprecated APIs this way, so **SceneKit APIs are marked deprecated as of the 26 SDKs** and a new project would compile with deprecation warnings. This is my reading of the docs; I did not build against the SDK to confirm the warnings.
- WWDC26's RealityKit session ("Explore advances in RealityKit", [WWDC26 279](https://developer.apple.com/videos/play/wwdc2026/279/)) doesn't mention SceneKit. I found nothing from 2026 that changes its status.

**Meaning today:** SceneKit still works and ships, but it is frozen, its APIs are marked deprecated, and Apple explicitly advises against it for new apps. For a new app it is a dead end.

## Comparison

### GPU per-vertex displacement (spikes, peaks, valleys, warble)

| Stack | Mechanism | Notes |
|---|---|---|
| RealityKit | `CustomMaterial` geometry modifier: a Metal function that "can offset the position of an entity's vertices", available on macOS 12+ ([CustomMaterial](https://developer.apple.com/documentation/realitykit/custommaterial)). Shader Graph's Geometry Modifier node has a `Model Position Offset` input, available on macOS 14+ ([Geometry Modifier node](https://developer.apple.com/documentation/shadergraph/realitykit/geometry-modifier-(realitykit))). `LowLevelMesh` (macOS 15+) lets "Metal Compute Shaders" rewrite vertex buffers on the GPU ([LowLevelMesh](https://developer.apple.com/documentation/realitykit/lowlevelmesh)). | All three can do it. Per-mark data (anchor positions, heights, twitch and ripple phases) goes in through custom uniforms (`withMutableUniforms`) or a `LowLevelMesh` compute pass. The shader language is RealityKit's own Metal API surface (see the [Metal-RealityKit APIs PDF](https://developer.apple.com/metal/Metal-RealityKit-APIs.pdf), linked from the CustomMaterial page). |
| SceneKit | `SCNShaderModifierEntryPoint.geometry` shader modifiers, or a full `SCNProgram` ([shaderModifiers](https://developer.apple.com/documentation/scenekit/scnshadable/shadermodifiers.md), [SCNProgram](https://developer.apple.com/documentation/scenekit/scnprogram)). | Works, but every symbol involved is deprecated (see above). |
| Metal | A vertex shader you write. | The most direct option: one buffer of marks, and displacement is a few lines of math per vertex. You also recompute the normals yourself, which you need with every stack for lighting to follow the displaced surface. |

### Semi-matte orange material

- **RealityKit:** `PhysicallyBasedMaterial` or `CustomMaterial` gives you `baseColor`, `roughness`, `metallic`, `clearcoat` and so on out of the box ([CustomMaterial](https://developer.apple.com/documentation/realitykit/custommaterial)). Semi-matte is just roughness around 0.5–0.7 with metallic at 0. Image-based lighting comes built in. On macOS, `RealityViewCameraContent.environment` ties the background and the lighting together. A forum user had to split them with `ImageBasedLightComponent` ([forum 761982](https://developer.apple.com/forums/thread/761982), not an Apple answer).
- **SceneKit:** `SCNMaterial` with `lightingModel = .physicallyBased` and roughness. Easy, but deprecated.
- **Metal:** you write the lighting. For a single matte, single-color object that is small: Lambert diffuse, a GGX specular lobe at fixed roughness, and a hemispherical or fixed-direction light (about 30–60 lines of MSL). There's no IBL unless you add it, and the orb doesn't need it.

### Small red pin mesh

- **RealityKit:** a second `ModelEntity` (for example `MeshResource.generateCylinder`/`generateSphere`) with its own material, parented to an entity placed at the anchor. Trivial.
- **SceneKit:** an `SCNNode` with `SCNCylinder`/`SCNSphere`. Trivial.
- **Metal:** a second small vertex buffer, a second draw call, and a model matrix computed from the anchor's displaced position. The pin has to sit on the *displaced* surface, so the CPU needs the same displacement function as the vertex shader, or a tiny compute pass to read it back. The same is true in RealityKit if displacement happens in a geometry modifier.

### Implementation effort (small Swift app)

- **RealityKit:** the least code for a lit, shaded sphere. Effort shows up as friction instead: the custom material shader API, uniform plumbing, and the macOS hosting and frame-pacing questions below, which aren't documented.
- **SceneKit:** low effort, but it builds on an API Apple has told new apps not to use.
- **Metal:** the most upfront code: device and queue, a pipeline, depth buffer, MSAA, sphere generation, matrices and lighting. That's roughly 400–700 lines of Swift plus MSL for the whole orb. Every behaviour is explicit, so there are no framework surprises to debug. Apple's `MTKView` handles drawables, depth and MSAA textures for you ([MTKView](https://developer.apple.com/documentation/metalkit/mtkview)).

### Idle and battery cost

- **Metal (`MTKView`):** full control. `MTKView` has three documented draw modes: timed (`isPaused = false`), draw on `setNeedsDisplay` (`isPaused = true`, `enableSetNeedsDisplay = true`), and explicit `draw()` calls (`isPaused = true`, `enableSetNeedsDisplay = false`), plus `preferredFramesPerSecond` ([MTKView](https://developer.apple.com/documentation/metalkit/mtkview)). For finer pacing, macOS 14+ offers `NSView.displayLink(target:selector:)`, which "will automatically track the display the view is on, and will be automatically suspended if it isn't on a display" ([AppKit release notes for macOS 14](https://developer.apple.com/documentation/macos-release-notes/appkit-release-notes-for-macos-14)). `CADisplayLink` adds `preferredFrameRateRange` and `isPaused`, and its actual rates are factors of the display's maximum, which matters on 120 Hz ProMotion panels ([CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink)). The orb can run the warble at a low rate (for example 30 fps), go up only while a mark is twitching or rippling, and drop to near zero when every session is done.
- **SceneKit:** `SCNView.preferredFramesPerSecond` and `rendersContinuously` ("always renders at its preferred frame rate or only when its visible content changes") ([SCNView](https://developer.apple.com/tutorials/data/documentation/scenekit/scnview.md)). Good controls, on a deprecated view.
- **RealityKit:** this is the weak spot. In a forum thread from the macOS 13 beta period (2022), an Apple engineer wrote that ARView's frame-rate property "is ignored on macOS and the frame rate of your app is set to the frame rate of the display" (up to 120 Hz), and said render options "should be disabled on macOS" ([forum 712594](https://developer.apple.com/forums/thread/712594)). I found **no documented public API** to set a preferred frame rate or to pause rendering for `RealityView`/`ARView` on macOS ([RealityView](https://developer.apple.com/documentation/realitykit/realityview), [ARView](https://developer.apple.com/documentation/realitykit/arview)). WWDC26's RealityKit performance section covers LOD and thermal state, not frame rate ([WWDC26 279](https://developer.apple.com/videos/play/wwdc2026/279/)). `RealityRenderer` (macOS 15+) renders offscreen into your own textures, which would give back control, but then you're writing the Metal presentation layer anyway ([RealityRenderer ColorBackground](https://developer.apple.com/documentation/realitykit/realityrenderer/camerasettings-swift.struct/colorbackground-swift.struct/outputtexture())).
- **App Nap:** not covered by any page I found specific to these frameworks. A visible, unoccluded window generally doesn't nap, so the app should rely on its own pacing rather than on App Nap. *Not verified against an Apple source in this pass.*

### Transparent window background

The window side is the same for every stack: a borderless `NSWindow` with `isOpaque = false` and `backgroundColor = .clear` (the AppKit pattern discussed in [forum 694837](https://developer.apple.com/forums/thread/694837), which has no Apple answer).

- **Metal:** set `MTKView.clearColor` to alpha 0 ([MTKView.clearColor](https://developer.apple.com/documentation/metalkit/mtkview)), make sure the backing `CAMetalLayer` has `isOpaque = false` (the `CALayer` default is `false`, and setting it to `true` makes Core Animation drop the alpha channel; see [CALayer.isOpaque](https://developer.apple.com/documentation/quartzcore/calayer/isopaque)), and write premultiplied alpha from the fragment shader. Everything happens in your code, so it's predictable.
- **SceneKit:** `SCNView.backgroundColor = .clear` (the docs say the color shows behind the scene unless `scene.background` is set; [backgroundColor](https://developer.apple.com/documentation/scenekit/scnview/backgroundcolor.md)). Known to work, but deprecated.
- **RealityKit:** **unverified.** I found no Apple documentation or Apple staff answer saying that `RealityView` or `ARView` on macOS can render with a transparent background. The one forum thread about RealityView transparency is about visionOS/UIKit hosting and was solved with a UIKit-only API ([forum 781945](https://developer.apple.com/forums/thread/781945)). `ARView.environment` covers "background, lighting, and acoustic properties" ([ARView](https://developer.apple.com/documentation/realitykit/arview)), but I couldn't confirm that a clear color background actually composites over the desktop on macOS. A prototype would have to prove this before RealityKit could be chosen.

## What I couldn't verify

- Whether SceneKit compiles with deprecation warnings under the macOS 26/27 SDK. I inferred it from the documentation's availability ranges and didn't build anything.
- RealityKit transparent background on macOS (`RealityView` or `ARView`): no primary source either way.
- Whether RealityKit's macOS frame-rate behaviour has changed since the 2022 Apple forum answer. I found nothing newer in the docs or in the WWDC26 sessions.
- App Nap behaviour for an always-visible borderless window.
- Two pages were blocked by the fetch tool's permission prompt and weren't read directly: the tutorials-data copy of the CustomMaterial page (the main CustomMaterial doc page was read instead) and the SceneKit framework landing page (individual SceneKit symbol pages were read instead).
- macOS 27 release notes: I read the macOS 26 release notes ([macOS 26 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-26-release-notes)), which list nothing about SceneKit. I didn't check whether macOS 27 notes change anything.

## Recommendation: raw Metal (`MTKView`)

1. **Battery and frame pacing decide it.** The orb sits on screen all day, mostly still, and moves only to show live state. Metal gives documented control: pause, on-demand draws, `preferredFramesPerSecond`, and display links that suspend themselves off-screen. RealityKit on macOS has no documented way to cap or pause rendering, and Apple's only statement says it runs at the display's rate.
2. **Transparency is certain with Metal and unproven with RealityKit.** A clear color with alpha 0 on a non-opaque `CAMetalLayer` is plain Core Animation behaviour. RealityKit's macOS transparency is undocumented.
3. **The scene is tiny.** One displaced sphere, one lighting model, one color, and a few pins. RealityKit's strengths (ECS, USD assets, IBL, physics, spatial audio) don't apply here, and its geometry-modifier path still means writing Metal shader code.
4. **The marks map naturally onto a vertex shader.** Anchors, peak heights, valley depths, twitch and ripple phases, and erosion all fit in one uniform or storage buffer that the vertex shader reads, with no framework layer in between.
5. **SceneKit is out.** Apple soft-deprecated it, put it in maintenance mode and recommends against it for new apps, and its APIs are marked deprecated in the 26 SDKs.

**Cost accepted:** more upfront code (sphere mesh, matrices, a small PBR-ish shader, MSAA, pin placement). That's a bounded, one-time cost for a small app.

**Fallback:** if a prototype shows that RealityKit on macOS *does* render with a clear background *and* can be throttled or paused, it becomes a reasonable alternative with less code. Shader-wise, the geometry-modifier approach would carry over almost unchanged.

**Suggested follow-up:** a short prototype ticket to stand up a borderless transparent window with an `MTKView`, a displaced sphere and on-demand drawing, then measure idle energy in Xcode's energy gauge or Activity Monitor at 0, 30 and 120 fps.
