# Glossary

**Orb**: the rotating ball of fluid the app draws. With no sessions running it's smooth, apart from the occasional raindrop. It is the app's only visible element.

**Theme**: one complete look for the orb: its body colour, shading, and the physics its fluid follows. Each theme has exactly one body colour, with no exception: everything on the orb is that colour.

**Session**: one Claude Code agent run on the Mac where the orb runs. Sessions are the only thing the orb shows. A session is ongoing from its start until it ends: either it closes, or its `claude` process goes away, or it stays silent for a very long time. A session that went away or quiet without closing comes back as soon as it's heard from again; a closed one comes back only when resumed.

**Magnet**: the imagined pull above each ongoing session's anchor that draws its tower up out of the fluid. A magnet appears when the session starts, pulls a little harder or eases off as the session works, yanks on each question, and vanishes when the session ends. While it's there it also flutters, pulling a little harder or softer at random moments, so its tower never stands perfectly still.

**Warble**: the motion that runs through the fluid after something happens: a magnet appearing, vanishing or changing its pull, a raindrop, or a click. Depending on the fluid chosen in the menu, it's waves rolling across the surface or the whole droplet wobbling and jittering. Nothing moves the surface on its own, so with nothing happening the warble settles and the fluid goes still. It isn't a live state.

**Raindrop**: a small, semi-random impact every few seconds on the surface that sets the fluid warbling: rings rippling across it, or a small wobble of the droplet. It isn't a live state and means nothing about any session.

**Anchor**: the point on the orb's surface a session claims when it starts, picked with Perlin noise. All of that session's marks are made there.

**Mark**: any change a session makes to the orb's surface at its anchor. Towers and valleys are marks.

**Tower**: the spike an ongoing session pulls up out of the fluid at its anchor, as if a magnet above it were pulling. There is one tower per ongoing session. It grows taller as the session does more work, and each question it asks kicks it into a springy bounce.

**Snap-back**: what happens to a tower when its session ends. The tower drops back to the surface like released elastic, overshoots, rings down, and sends a ripple across the fluid.

**Valley**: the deformation a finished session leaves at its anchor after its snap-back. The pull has stretched the surface past where it fully recovers, so it settles slightly deformed instead of back to smooth. Valleys erode over time.

**Live state**: what a session is doing right now. It's shown by motion, never color:
- **Waiting**: the session needs the user. Its tower stretches up to about 1.6 times as tall as it would otherwise stand, easing back down when the wait ends, and shakes side to side, its tip rattling quickly and restlessly like a shaken antenna while its base stays put.
- **Working**: rings ripple outward from the tower's foot.
- **Done**: the session has finished its turn but is still open. Its tower keeps standing, quietly, with only a gentle flutter.
- **Ended**: the session is closed, or its process has gone away. Its tower snaps back, and its valley lies still.

**Anticipation**: the fluid bristling while any session is waiting on the user, as if it can't wait for an answer. Tons of tiny, sharp spikes pop up out of the surface all over the orb and swarm, rushing round it in swirling streams, each twitching up and down on its own restless rhythm. A slowly shifting pattern over the surface sets how tall they stand, so they shade from little stubs to full points across the orb rather than being all one size. They ride the orb as it turns and cover the whole surface, towers and valleys included, the tip of a waiting tower too. They are far smaller than any tower. More waiting sessions and longer waits make them taller and denser, up to a limit. They pop up within a moment of a session starting to wait and sink back into smooth fluid once nobody is waiting. The orb itself never shakes. Each theme bristles in its own way, always in its own body colour: Cel's spikes snap between poses and are inked, Jelly's are soft, round-tipped spikes that wobble, Sea Urchin's are fine needles printed in solid ink, and Ferrofluid's and J2 Navy's are sharp and metallic.

**Chunk**: one of the few solid pieces of firmer gelatin hanging inside the Jelly theme's see-through body. Chunks ride along as the orb turns, drift slowly and lag its moves like masses on springs, swaying after a click or a drag and then settling. They are the body's own colour, only denser, and never poke out of the surface. They mean nothing about any session.

**Click ripple**: the orb's surface responding to a click on the bare fluid, like a raindrop you make yourself. The fluid warbles from the click point (rings spreading out, or the droplet jolted into a wobble), sized by how hard you press. It moves only the bare surface, never marks, so it can't be mistaken for a working tower's ripple. It isn't a live state. A click on a tower wiggles it instead, and a click off the orb passes through to whatever is behind. Hovering does nothing.

**Wiggle**: what a tower does when you click it: a springy sideways jiggle, its tip swinging across the screen and back a few times before it rings down, while its base stays put. Any tower wiggles, whatever its session's live state; it means nothing about the session and isn't a live state.

**Erosion**: the slow weathering that softens valleys over time, so the orb shows recent work and stays readable.

**History**: the full record of sessions and marks. It's stored in one portable file and moves between Macs by export and import.
