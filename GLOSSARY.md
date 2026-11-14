# Glossary

**Orb**: the rotating, warbling, semi-matte orange spiky sphere the app draws. It is the app's only visible element.

**Session**: one Claude Code agent run on the Mac where the orb runs. Sessions are the only thing the orb shows.

**Anchor**: the point on the orb's surface a session claims when it starts, picked with Perlin noise. All of that session's marks are made there.

**Mark**: any change a session makes to the orb's surface at its anchor. Peaks and valleys are marks.

**Peak**: a raised mark. A session adds one each time it asks the user something.

**Valley**: a sunken mark that deepens as the session does more work.

**Live state**: what a session is doing right now. It's shown by motion, never color:
- **Waiting**: the session needs the user. Its peak twitches and a **pin** stands at the anchor.
- **Working**: the valley ripples.
- **Done**: the marks go still.

**Pin**: a small Anthropic-red marker at a waiting session's anchor. It's the only non-orange element.

**Erosion**: the slow weathering that softens old marks over time, so the orb shows recent work and stays readable.

**History**: the full record of sessions and marks. It's stored in one portable file and moves between Macs by export and import.
